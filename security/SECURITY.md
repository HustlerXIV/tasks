# ความปลอดภัยของเครื่องที่ deploy Plane

## สรุปสั้น: จะโดนเจาะไหม?

ทุกเครื่องที่ต่ออินเทอร์เน็ตถูกสแกน/ยิงทดสอบตลอดเวลา — เป็นเรื่องปกติ สิ่งที่ทำได้คือ
**ลดพื้นที่โจมตี (attack surface)** ให้เหลือน้อยที่สุดและอุดช่องที่คนมักโดน ถ้าทำตามคู่มือนี้
ครบ ความเสี่ยงจะต่ำมากเมื่อเทียบกับ setup ทั่วไป

รันสคริปต์เดียวจบ: `sudo bash security/harden-server.sh` (อ่านหัวข้อ 3 ก่อน)

---

## 1. Port ที่เปิดออกอินเทอร์เน็ต (attack surface)

| Port | บริการ | เปิด public? |
|------|--------|--------------|
| 443  | HTTPS (Caddy) | ✅ ต้องเปิด |
| 80   | HTTP → redirect + Let's Encrypt | ✅ ต้องเปิด |
| 22   | SSH | ✅ เปิด (แต่ต้อง harden) |
| 8080 | Plane proxy | ❌ ผูก 127.0.0.1 เท่านั้น |
| 5432 / 6379 / 5672 | Postgres / Redis / RabbitMQ | ❌ อยู่ใน docker network เท่านั้น |
| 9000 / 9090 | MinIO (ไฟล์แนบ) | ❌ ไม่เปิด |

**ที่ต้องเปิด public จริง ๆ มีแค่ 80, 443, 22** — ฐานข้อมูลทั้งหมดไม่โผล่ออกเน็ต
เพราะเราผูก Plane proxy กับ `127.0.0.1` (ผ่าน `docker-compose.override.yaml`) และ DB
ต่าง ๆ ไม่ได้ publish port ออกมา

> Plane บางเวอร์ชันอาจเปิด port เสริม เช่น SMTP intake (20025/20465/20587),
> RabbitMQ UI (15672), MinIO console (9090). **ต้องตรวจเอง** — ดูข้อ 2

---

## 2. กับดักใหญ่: Docker แอบทะลุ UFW (สำคัญที่สุด!)

โดยปกติ Docker เขียนกฎ iptables เอง ทำให้ **published port ของ container เข้าถึงได้จาก
อินเทอร์เน็ต แม้คุณตั้ง `ufw deny` ไว้ก็ตาม** — นี่คือช่องโหว่ที่คนพลาดกันบ่อยที่สุด

**วิธีป้องกัน (สคริปต์ทำให้แล้ว):**

1. ติดตั้ง `ufw-docker` เพื่อให้ UFW คุม published port ของ Docker ได้จริง
   (สคริปต์ `harden-server.sh` ติดตั้งให้อัตโนมัติ)
2. ผูก port ที่ไม่ต้องการให้ public กับ `127.0.0.1` เสมอ (เราทำกับ proxy แล้ว;
   ถ้ามี service อื่น publish ให้ปลด comment ใน `docker-compose.override.yaml`)

**ตรวจว่ามีอะไรโผล่บ้าง** — รันแล้วต้องเห็นเฉพาะ 22/80/443 บน `0.0.0.0`:

```bash
sudo ss -tlnp | grep -E '0.0.0.0|:::'
docker ps --format 'table {{.Names}}\t{{.Ports}}'
```

ถ้าเจอ container ที่ขึ้น `0.0.0.0:PORT->...` ที่ไม่ใช่ Caddy → แก้ให้เป็น
`127.0.0.1:PORT->...` ใน override แล้ว `docker compose up -d` ใหม่

---

## 3. ก่อนรัน harden-server.sh (อ่านให้จบ)

1. **ต้องตั้ง SSH key ให้ login ได้ก่อน** ถ้าจะปิด password login
   ```bash
   # จากเครื่องคุณ (ไม่ใช่บนเซิร์ฟเวอร์):
   ssh-copy-id user@server-ip
   # ทดสอบว่า login ด้วย key ได้จริงก่อน
   ```
   เมื่อ login ด้วย key ได้แล้ว ค่อยตั้ง `DISABLE_SSH_PASSWORD="true"` ในสคริปต์
   (ถ้ายังไม่พร้อม ปล่อย `"false"` ไว้ก่อน — password ยังใช้ได้)

2. ถ้าย้าย SSH ไป port อื่น ให้แก้ `SSH_PORT` ในสคริปต์ให้ตรง **ก่อน** รัน
   ไม่งั้น UFW จะบล็อกจนล็อกตัวเองออก

3. รัน:
   ```bash
   sudo bash /opt/plane-selfhost/security/harden-server.sh
   ```

สคริปต์จะตั้ง: UFW (22/80/443), ufw-docker, fail2ban (กัน brute-force SSH),
unattended-upgrades (patch อัตโนมัติ) และ SSH hardening

---

## 4. ล็อกดาวน์ตัว Plane เอง

- **ปิดการสมัครสมาชิกเปิด (open signup)** หลังสร้าง admin คนแรกเสร็จ ไม่งั้นใครก็สมัครเข้ามาได้
  ไปที่ `https://<โดเมน>/god-mode` → ปิด "Allow anyone to sign up" / ตั้งค่าให้เชิญเท่านั้น
  (หรือเซ็ต `ENABLE_SIGNUP=0` ใน `plane.env` แล้ว restart)
- เปลี่ยนค่าลับทั้งหมดจาก default ก่อนขึ้นจริง: `SECRET_KEY`, `POSTGRES_PASSWORD`,
  รหัส MinIO (`AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`), รหัส RabbitMQ
- เปิด **2FA/SSO** ถ้าเป็นไปได้ (Google/GitHub/OIDC) — Plane รองรับใน god-mode
- อัปเดต Plane สม่ำเสมอ: `./setup.sh` → 5) Upgrade

---

## 5. เสริมความแข็งแกร่ง (แนะนำมาก)

- **วาง Cloudflare ไว้หน้าโดเมน (orange cloud)**: เปิด proxy บน DNS record ของ Plane
  จะได้ DDoS protection + ซ่อน IP จริง + WAF ฟรี และจำกัด rate ได้
- **หรือใช้ Cloudflare Tunnel**: ไม่ต้องเปิด port 80/443 ออกเน็ตเลย (attack surface เหลือแค่ SSH)
  เหมาะถ้าอยากปลอดภัยสูงสุด — บอกผมได้ถ้าอยากได้ config แบบนี้แทน Caddy
- **จำกัด SSH ให้เข้าได้เฉพาะ IP ที่รู้จัก** (ถ้า IP คุณคงที่):
  `sudo ufw allow from <your-ip> to any port 22 proto tcp` แล้วลบ rule allow 22 ทั่วไป
- **สำรอง offsite แล้ว** — backup ขึ้น R2 ช่วยกู้จาก ransomware/เครื่องพังได้ (ทดสอบ restore จริงด้วย)
- ตั้ง log monitoring / แจ้งเตือน (เช่น ดู `sudo fail2ban-client status sshd`, `/var/log/auth.log`)

---

## 6. Checklist ก่อนขึ้น production

- [ ] ตั้ง SSH key และทดสอบ login ด้วย key ได้
- [ ] รัน `harden-server.sh` (UFW + ufw-docker + fail2ban + auto-update)
- [ ] `ss -tlnp` เห็นเฉพาะ 22/80/443 บน public
- [ ] เปลี่ยน SECRET_KEY / รหัส Postgres / MinIO / RabbitMQ จาก default
- [ ] ปิด open signup หลังสร้าง admin
- [ ] HTTPS ทำงาน (ใบ Let's Encrypt ออกสำเร็จ)
- [ ] backup ขึ้น R2 ทำงาน + ทดสอบ restore แล้ว
- [ ] (แนะนำ) เปิด Cloudflare proxy หรือ Tunnel

---

**แหล่งอ้างอิง:** [Docker bypasses UFW (docker/for-linux #690)](https://github.com/docker/for-linux/issues/690) ·
[chaifeng/ufw-docker](https://github.com/chaifeng/ufw-docker) ·
[Plane self-hosting docs](https://developers.plane.so/self-hosting/methods/docker-compose)
