#!/usr/bin/env bash
# =====================================================================
#  backup-plane.sh
#  สำรอง PostgreSQL (+ ไฟล์อัปโหลด MinIO ถ้าเปิดใช้) ของ Plane
#  แล้วอัปโหลดขึ้น Cloudflare R2 ผ่าน rclone
#
#  รันมือ:   ./backup-plane.sh
#  รันผ่าน cron: ตั้งค่าใน install-cron.sh (8:00 และ 23:00 เวลาไทย)
# =====================================================================
set -euo pipefail

# ---------------------------------------------------------------------
#  1) ตั้งค่า — แก้ตรงนี้ให้ตรงกับเครื่องคุณ
# ---------------------------------------------------------------------
PLANE_DIR="/opt/plane-selfhost/plane-app"      # โฟลเดอร์ที่มี docker-compose.yaml + plane.env
COMPOSE_FILE="${PLANE_DIR}/docker-compose.yaml"
ENV_FILE="${PLANE_DIR}/plane.env"

BACKUP_ROOT="/opt/plane-selfhost/backups"      # ที่เก็บ backup ชั่วคราวบนเครื่อง
RCLONE_REMOTE="r2"                             # ชื่อ remote ใน rclone.conf
R2_BUCKET="plane-backups"                      # ชื่อ bucket ใน Cloudflare R2
R2_PREFIX="plane"                              # โฟลเดอร์ย่อยใน bucket

BACKUP_UPLOADS="true"                          # true = สำรองไฟล์แนบ MinIO ด้วย, false = เฉพาะ DB
LOCAL_RETENTION_DAYS="7"                        # เก็บ backup บนเครื่องกี่วัน
R2_RETENTION_DAYS="30"                          # เก็บบน R2 กี่วัน (0 = เก็บตลอด ไม่ลบ)

RCLONE_CONFIG="/opt/plane-selfhost/backup/rclone.conf"   # path ไฟล์ config ของ rclone

# ---------------------------------------------------------------------
#  2) เตรียมตัวแปร
# ---------------------------------------------------------------------
export TZ="Asia/Bangkok"
STAMP="$(date +%Y%m%d-%H%M)"
WORK_DIR="${BACKUP_ROOT}/${STAMP}"
mkdir -p "${WORK_DIR}"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S %Z')] $*"; }

# อ่านค่า DB จาก plane.env (ถ้ามี)
get_env() { grep -E "^$1=" "${ENV_FILE}" 2>/dev/null | tail -n1 | cut -d= -f2- || true; }
PG_USER="$(get_env POSTGRES_USER)"; PG_USER="${PG_USER:-plane}"
PG_DB="$(get_env POSTGRES_DB)";     PG_DB="${PG_DB:-plane}"
PG_PASS="$(get_env POSTGRES_PASSWORD)"; PG_PASS="${PG_PASS:-plane}"

# หา container id ของ service ต่าง ๆ ผ่าน docker compose
dc() { docker compose -f "${COMPOSE_FILE}" --env-file "${ENV_FILE}" "$@"; }
DB_CID="$(dc ps -q plane-db)"
MINIO_CID="$(dc ps -q plane-minio || true)"

if [[ -z "${DB_CID}" ]]; then
  log "ERROR: หา container plane-db ไม่เจอ — Plane รันอยู่หรือเปล่า?"
  exit 1
fi

# ---------------------------------------------------------------------
#  3) สำรอง PostgreSQL (pg_dump รูปแบบ custom -Fc)
# ---------------------------------------------------------------------
DUMP_FILE="${WORK_DIR}/plane-db-${STAMP}.dump"
log "เริ่ม pg_dump ฐานข้อมูล '${PG_DB}' ..."
docker exec -e PGPASSWORD="${PG_PASS}" "${DB_CID}" \
  pg_dump -U "${PG_USER}" -d "${PG_DB}" -Fc > "${DUMP_FILE}"
gzip -f "${DUMP_FILE}"
DUMP_FILE="${DUMP_FILE}.gz"
log "เสร็จ: $(du -h "${DUMP_FILE}" | cut -f1)  ${DUMP_FILE}"

# ---------------------------------------------------------------------
#  4) สำรองไฟล์อัปโหลด MinIO (optional)
# ---------------------------------------------------------------------
if [[ "${BACKUP_UPLOADS}" == "true" && -n "${MINIO_CID}" ]]; then
  UPLOADS_FILE="${WORK_DIR}/plane-uploads-${STAMP}.tar.gz"
  log "เริ่มสำรองไฟล์แนบจาก MinIO ..."
  # ข้อมูล MinIO เก็บที่ /export ในคอนเทนเนอร์ plane-minio
  docker run --rm --volumes-from "${MINIO_CID}" \
    -v "${WORK_DIR}:/backup" alpine \
    tar czf "/backup/$(basename "${UPLOADS_FILE}")" -C / export
  log "เสร็จ: $(du -h "${UPLOADS_FILE}" | cut -f1)  ${UPLOADS_FILE}"
fi

# ---------------------------------------------------------------------
#  5) สำรองไฟล์ตั้งค่า plane.env ด้วย (เผื่อกู้คืน)
# ---------------------------------------------------------------------
cp "${ENV_FILE}" "${WORK_DIR}/plane.env.bak" 2>/dev/null || true

# ---------------------------------------------------------------------
#  6) อัปโหลดขึ้น Cloudflare R2 ผ่าน rclone
# ---------------------------------------------------------------------
DEST="${RCLONE_REMOTE}:${R2_BUCKET}/${R2_PREFIX}/${STAMP}"
log "อัปโหลดขึ้น R2: ${DEST}"
rclone --config "${RCLONE_CONFIG}" copy "${WORK_DIR}" "${DEST}" \
  --transfers 4 --checkers 8 --s3-no-check-bucket
log "อัปโหลดสำเร็จ"

# ---------------------------------------------------------------------
#  7) ลบ backup เก่า (local + R2)
# ---------------------------------------------------------------------
log "ลบ backup บนเครื่องที่เก่ากว่า ${LOCAL_RETENTION_DAYS} วัน"
find "${BACKUP_ROOT}" -mindepth 1 -maxdepth 1 -type d -mtime +"${LOCAL_RETENTION_DAYS}" \
  -exec rm -rf {} + 2>/dev/null || true

if [[ "${R2_RETENTION_DAYS}" -gt 0 ]]; then
  log "ลบ backup บน R2 ที่เก่ากว่า ${R2_RETENTION_DAYS} วัน"
  rclone --config "${RCLONE_CONFIG}" delete \
    "${RCLONE_REMOTE}:${R2_BUCKET}/${R2_PREFIX}" \
    --min-age "${R2_RETENTION_DAYS}d" || true
  rclone --config "${RCLONE_CONFIG}" rmdirs \
    "${RCLONE_REMOTE}:${R2_BUCKET}/${R2_PREFIX}" --leave-root || true
fi

log "===== Backup เสร็จสมบูรณ์: ${STAMP} ====="
