#!/usr/bin/env bash
# =====================================================================
#  harden-server.sh  —  ตั้งค่าความปลอดภัยพื้นฐานให้เครื่อง Ubuntu ที่รัน Plane
#
#  ทำอะไรบ้าง:
#   1) UFW firewall: อนุญาตเฉพาะ SSH(22) + HTTP(80) + HTTPS(443)
#   2) ufw-docker: แก้ช่องโหว่ที่ Docker แอบเปิด port ทะลุ UFW
#   3) fail2ban: กัน brute-force SSH
#   4) unattended-upgrades: อัปเดต security patch อัตโนมัติ
#   5) (ทางเลือก) ปิด SSH password login ให้ใช้ key เท่านั้น
#
#  ***ต้องรันด้วย sudo/root***
#  ***อ่านหัวข้อ "ก่อนรัน" ด้านล่างก่อนเสมอ***
# =====================================================================
set -euo pipefail

# ---------------------------------------------------------------------
#  ตั้งค่า — แก้ก่อนรัน
# ---------------------------------------------------------------------
SSH_PORT="22"                    # ถ้าย้าย SSH ไป port อื่น ให้แก้ตรงนี้
DISABLE_SSH_PASSWORD="false"     # <<< ตั้งเป็น "true" ต่อเมื่อคุณ login ด้วย SSH key ได้แล้วเท่านั้น!
INSTALL_UFW_DOCKER="true"        # แก้ช่องโหว่ Docker ทะลุ UFW (แนะนำเปิดไว้)

# ---------------------------------------------------------------------
[[ $EUID -eq 0 ]] || { echo "กรุณารันด้วย sudo/root"; exit 1; }
log() { echo -e "\n\033[1;32m>> $*\033[0m"; }

# ---------------------------------------------------------------------
#  1) ติดตั้งแพ็กเกจที่จำเป็น
# ---------------------------------------------------------------------
log "ติดตั้ง ufw, fail2ban, unattended-upgrades"
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y ufw fail2ban unattended-upgrades apt-listchanges curl

# ---------------------------------------------------------------------
#  2) UFW firewall
# ---------------------------------------------------------------------
log "ตั้งค่า UFW: default deny incoming / allow outgoing"
ufw --force reset >/dev/null
ufw default deny incoming
ufw default allow outgoing
ufw allow "${SSH_PORT}"/tcp comment 'SSH'
ufw allow 80/tcp   comment 'HTTP (Caddy / Lets Encrypt)'
ufw allow 443/tcp  comment 'HTTPS (Caddy)'
ufw --force enable
ufw status verbose

# ---------------------------------------------------------------------
#  3) ufw-docker — ปิดช่องโหว่ Docker ทะลุ UFW
#     (สำคัญ! ถ้ามี container เผลอ publish port แบบ 0.0.0.0
#      โดยปกติ UFW จะบล็อกไม่ได้ ต้องใช้ตัวนี้)
# ---------------------------------------------------------------------
if [[ "${INSTALL_UFW_DOCKER}" == "true" ]]; then
  log "ติดตั้ง ufw-docker (chaifeng/ufw-docker)"
  curl -fsSL -o /usr/local/bin/ufw-docker \
    https://github.com/chaifeng/ufw-docker/raw/master/ufw-docker
  chmod +x /usr/local/bin/ufw-docker
  /usr/local/bin/ufw-docker install
  systemctl restart ufw
  echo "ufw-docker ติดตั้งแล้ว — ค่าเริ่มต้นคือบล็อกทุก published port ของ container"
  echo "ถ้าต้องการเปิด service ใด public ต้องสั่ง: ufw-docker allow <container> <port>"
fi

# ---------------------------------------------------------------------
#  4) fail2ban — กัน brute-force SSH
# ---------------------------------------------------------------------
log "ตั้งค่า fail2ban สำหรับ SSH"
cat > /etc/fail2ban/jail.d/sshd.local <<EOF
[sshd]
enabled = true
port = ${SSH_PORT}
maxretry = 5
findtime = 10m
bantime = 1h
EOF
systemctl enable fail2ban
systemctl restart fail2ban

# ---------------------------------------------------------------------
#  5) อัปเดต security patch อัตโนมัติ
# ---------------------------------------------------------------------
log "เปิด unattended-upgrades (security update อัตโนมัติ)"
cat > /etc/apt/apt.conf.d/20auto-upgrades <<EOF
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
systemctl enable unattended-upgrades 2>/dev/null || true
systemctl restart unattended-upgrades 2>/dev/null || true

# ---------------------------------------------------------------------
#  6) SSH hardening
# ---------------------------------------------------------------------
log "ตั้งค่า SSH hardening"
mkdir -p /etc/ssh/sshd_config.d
HARDEN="/etc/ssh/sshd_config.d/99-plane-hardening.conf"
{
  echo "# เพิ่มโดย harden-server.sh"
  echo "Port ${SSH_PORT}"
  echo "PermitRootLogin prohibit-password"
  echo "MaxAuthTries 4"
  echo "LoginGraceTime 30"
  echo "X11Forwarding no"
} > "${HARDEN}"

if [[ "${DISABLE_SSH_PASSWORD}" == "true" ]]; then
  echo "PasswordAuthentication no"     >> "${HARDEN}"
  echo "PubkeyAuthentication yes"      >> "${HARDEN}"
  echo ">> ปิด password login แล้ว (ใช้ SSH key เท่านั้น)"
else
  echo ">> ยังเปิด password login อยู่ — แนะนำตั้ง SSH key แล้วตั้ง DISABLE_SSH_PASSWORD=true"
fi

# ตรวจ config ก่อน reload กัน SSH พัง
if sshd -t; then
  systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null || true
  echo ">> reload sshd สำเร็จ"
else
  echo "!! sshd config ผิดพลาด — ยกเลิกไฟล์ hardening"; rm -f "${HARDEN}"
fi

# ---------------------------------------------------------------------
#  7) ตรวจ port ที่เปิด listen อยู่ (ควรเห็นเฉพาะ 22/80/443 บน 0.0.0.0)
# ---------------------------------------------------------------------
log "port ที่กำลัง listen (ตรวจว่าไม่มีอะไรเกินคาดบน 0.0.0.0 / :::)"
ss -tlnp | awk 'NR==1 || /0.0.0.0|:::/'

log "เสร็จสิ้น! ทบทวน checklist ใน SECURITY.md อีกครั้ง"
echo "ถ้ามี container เปิด port บน 0.0.0.0 ที่ไม่ต้องการ ให้แก้ให้ bind 127.0.0.1"
echo "(ดูตัวอย่างใน docker-compose.override.yaml) แล้ว docker compose up -d ใหม่"
