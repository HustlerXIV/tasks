#!/usr/bin/env bash
# =====================================================================
#  install-cron.sh
#  ติดตั้ง cron ให้ backup วันละ 2 ครั้ง: 08:00 และ 23:00 เวลาไทย
#  (ใช้ CRON_TZ=Asia/Bangkok เพื่อให้เวลาตรงไม่ว่าเครื่องตั้ง timezone อะไร)
#  ต้องรันด้วย sudo
# =====================================================================
set -euo pipefail

BACKUP_SCRIPT="/opt/plane-selfhost/backup/backup-plane.sh"
CRON_FILE="/etc/cron.d/plane-backup"
LOG_FILE="/var/log/plane-backup.log"

if [[ ! -f "${BACKUP_SCRIPT}" ]]; then
  echo "ไม่พบ ${BACKUP_SCRIPT} — ตรวจ path ก่อน"; exit 1
fi
chmod +x "${BACKUP_SCRIPT}"

cat > "${CRON_FILE}" <<EOF
# Plane DB backup -> Cloudflare R2
# เวลาไทย (Asia/Bangkok = UTC+7) วันละ 2 ครั้ง: 08:00 และ 23:00
CRON_TZ=Asia/Bangkok
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

0 8  * * * root ${BACKUP_SCRIPT} >> ${LOG_FILE} 2>&1
0 23 * * * root ${BACKUP_SCRIPT} >> ${LOG_FILE} 2>&1
EOF

chmod 0644 "${CRON_FILE}"
touch "${LOG_FILE}"

# reload cron
systemctl restart cron 2>/dev/null || service cron restart 2>/dev/null || true

echo "ติดตั้ง cron เรียบร้อย -> ${CRON_FILE}"
echo "ตารางเวลา: 08:00 และ 23:00 น. (เวลาไทย) ทุกวัน"
echo "ดู log ได้ที่: ${LOG_FILE}"
echo
echo "หมายเหตุ: ถ้าระบบคุณใช้ cron ที่ไม่รองรับ CRON_TZ ให้ใช้เวลาแบบ UTC แทน:"
echo "  01:00 UTC = 08:00 ไทย   |   16:00 UTC = 23:00 ไทย"
