#!/usr/bin/env bash
# =====================================================================
#  restore-db.sh  —  กู้คืนฐานข้อมูล PostgreSQL จากไฟล์ .dump.gz
#
#  การใช้งาน:
#    1) ดึงไฟล์ backup จาก R2 มาก่อน เช่น:
#       rclone --config /opt/plane-selfhost/backup/rclone.conf \
#         copy r2:plane-backups/plane/20260723-2300 ./restore-tmp
#    2) ./restore-db.sh ./restore-tmp/plane-db-20260723-2300.dump.gz
#
#  คำเตือน: จะเขียนทับข้อมูลปัจจุบันทั้งหมด! หยุด service api/worker ก่อน
# =====================================================================
set -euo pipefail

PLANE_DIR="/opt/plane-selfhost/plane-app"
COMPOSE_FILE="${PLANE_DIR}/docker-compose.yaml"
ENV_FILE="${PLANE_DIR}/plane.env"

DUMP_GZ="${1:-}"
if [[ -z "${DUMP_GZ}" || ! -f "${DUMP_GZ}" ]]; then
  echo "ใช้: $0 <path/to/plane-db-XXXX.dump.gz>"; exit 1
fi

get_env() { grep -E "^$1=" "${ENV_FILE}" 2>/dev/null | tail -n1 | cut -d= -f2- || true; }
PG_USER="$(get_env POSTGRES_USER)"; PG_USER="${PG_USER:-plane}"
PG_DB="$(get_env POSTGRES_DB)";     PG_DB="${PG_DB:-plane}"
PG_PASS="$(get_env POSTGRES_PASSWORD)"; PG_PASS="${PG_PASS:-plane}"

dc() { docker compose -f "${COMPOSE_FILE}" --env-file "${ENV_FILE}" "$@"; }
DB_CID="$(dc ps -q plane-db)"
[[ -z "${DB_CID}" ]] && { echo "หา plane-db ไม่เจอ"; exit 1; }

read -rp "จะเขียนทับฐานข้อมูล '${PG_DB}' ทั้งหมด ยืนยัน? (yes/no) " ans
[[ "${ans}" == "yes" ]] || { echo "ยกเลิก"; exit 0; }

echo ">> หยุด service ที่ใช้ DB..."
dc stop api worker beat-worker live web space admin || true

echo ">> กู้คืนด้วย pg_restore (--clean --if-exists)..."
gunzip -c "${DUMP_GZ}" | docker exec -i -e PGPASSWORD="${PG_PASS}" "${DB_CID}" \
  pg_restore -U "${PG_USER}" -d "${PG_DB}" --clean --if-exists --no-owner

echo ">> เริ่ม service กลับ..."
dc start api worker beat-worker live web space admin

echo ">> กู้คืนสำเร็จ"
