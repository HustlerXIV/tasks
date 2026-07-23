# คู่มือติดตั้ง Plane (แทน Jira) แบบ Docker บน Ubuntu + Backup ขึ้น Cloudflare R2

ทุกอย่างรันเป็น Docker หมด (PostgreSQL, Redis/Valkey, RabbitMQ, MinIO) ใช้ Plane
**Community Edition** (ฟรี, AGPL-3.0), มี Caddy ทำ HTTPS อัตโนมัติด้วย Let's Encrypt
และมีสคริปต์สำรองฐานข้อมูลขึ้น Cloudflare R2 อัตโนมัติวันละ 2 ครั้ง (08:00 และ 23:00 เวลาไทย)

---

## 1. ภาพรวมสถาปัตยกรรม

```
   Internet
      │  (HTTPS 443 / HTTP 80)
      ▼
 ┌─────────────┐   Let's Encrypt SSL อัตโนมัติ
 │    Caddy    │   (network_mode: host)
 └──────┬──────┘
        │ reverse_proxy -> 127.0.0.1:8080
        ▼
 ┌─────────────────── Plane (docker compose, ทุก service เป็น Docker) ───────────────────┐
 │  proxy → web · space · admin · api · worker · beat-worker · live · migrator          │
 │  ─────────── ฐานข้อมูล/บริการพื้นฐาน (Docker ทั้งหมด) ───────────                     │
 │  plane-db (PostgreSQL) · plane-redis (Valkey) · plane-mq (RabbitMQ) · plane-minio    │
 └──────────────────────────────────────────────────────────────────────────────────────┘
        │
        ▼  (cron 08:00 & 23:00 เวลาไทย)
 ┌─────────────┐  pg_dump + tar uploads  ┌──────────────────┐
 │ backup .sh  │ ──────rclone copy─────▶ │ Cloudflare R2     │
 └─────────────┘                          └──────────────────┘
```

**ข้อมูล Plane เก็บ 3 ที่:** PostgreSQL (ข้อมูลทั้งหมด — workspace, project, issue, user),
MinIO (ไฟล์แนบ/รูปที่อัปโหลด), Redis (cache — ไม่ต้อง backup)

---

## 2. สิ่งที่ต้องเตรียม

- เครื่อง Ubuntu (แนะนำ 22.04/24.04) อย่างน้อย **2 vCPU + 4GB RAM** (production แนะนำ 8GB)
- โดเมนจริง เช่น `plane.example.com` ที่ชี้ **DNS A record → IP ของเครื่อง**
- เปิดพอร์ต **80** และ **443** บน firewall / security group (จำเป็นสำหรับ Let's Encrypt)
- บัญชี **Cloudflare** ที่เปิดใช้ **R2** แล้ว (มีบัตรผูกไว้ — R2 มี free tier 10GB)

---

## 3. โครงไฟล์ในชุดนี้

```
plane-selfhost/
├── README.md                          ← ไฟล์นี้
├── plane.env.example                  ← ค่าที่ต้องแก้ใน plane.env
├── plane-app/
│   └── docker-compose.override.yaml   ← bind proxy เฉพาะ 127.0.0.1 (วางในโฟลเดอร์ plane-app)
├── caddy/
│   ├── Caddyfile                      ← reverse proxy + HTTPS
│   └── docker-compose.yaml            ← รัน Caddy
└── backup/
    ├── backup-plane.sh                ← สคริปต์สำรอง DB + uploads ขึ้น R2
    ├── restore-db.sh                  ← สคริปต์กู้คืน DB
    ├── install-cron.sh                ← ติดตั้ง cron 08:00 / 23:00 เวลาไทย
    └── rclone.conf.example            ← config เชื่อม R2
```

แนะนำวางทั้งหมดไว้ที่ `/opt/plane-selfhost/` บนเครื่อง (path ในสคริปต์อ้างอิง path นี้)

---

## 4. ขั้นตอนติดตั้ง

### 4.1 ติดตั้ง Docker

```bash
sudo su                         # หรือใช้ sudo นำหน้าทุกคำสั่ง
curl -fsSL https://get.docker.com | sh -
docker --version
docker compose version
```

### 4.2 วางไฟล์ชุดนี้ + ติดตั้ง rclone

```bash
mkdir -p /opt/plane-selfhost
# คัดลอกโฟลเดอร์ในชุดนี้ไปที่ /opt/plane-selfhost/ ให้ครบ
cd /opt/plane-selfhost

# ติดตั้ง rclone (สำหรับอัปโหลดขึ้น R2)
curl -fsSL https://rclone.org/install.sh | sudo bash
rclone version
```

### 4.3 ดาวน์โหลด Plane Community Edition

Plane มีสคริปต์ `setup.sh` ที่จะดึง `docker-compose.yaml` + `plane.env` เวอร์ชันล่าสุดให้
(วิธีนี้ปลอดภัยกว่าเขียน compose เองเพราะ service/เวอร์ชันจะตรงกับ release เสมอ)

```bash
cd /opt/plane-selfhost
curl -fsSL -o setup.sh https://github.com/makeplane/plane/releases/latest/download/setup.sh
chmod +x setup.sh
./setup.sh
# เลือก 1) Install  แล้วเลือกสถาปัตยกรรม (x86_64 หรือ arm64)
# เสร็จแล้วเลือก 8) Exit
```

จะได้โฟลเดอร์ `plane-app/` ที่มี `docker-compose.yaml` และ `plane.env`

### 4.4 ตั้งค่า plane.env

```bash
cd /opt/plane-selfhost/plane-app
# สร้าง SECRET_KEY ใหม่
openssl rand -hex 32

nano plane.env
```

แก้ค่าตามนี้ (ดูรายละเอียดใน `plane.env.example`):

```ini
WEB_URL=https://plane.example.com
CORS_ALLOWED_ORIGINS=https://plane.example.com
LISTEN_HTTP_PORT=8080
SECRET_KEY=<ค่าที่ได้จาก openssl rand -hex 32>
```

> ค่า PostgreSQL / Redis / RabbitMQ / MinIO ปล่อยเป็น default ได้ (ทั้งหมดรันเป็น Docker
> ภายในอยู่แล้ว). ถ้าจะใช้ production จริงจัง ควรเปลี่ยน `POSTGRES_PASSWORD` และรหัส MinIO
> ให้เป็นค่าที่คาดเดายาก

### 4.5 วาง override ให้ proxy เปิดเฉพาะ localhost

คัดลอก `plane-app/docker-compose.override.yaml` จากชุดนี้ ไปวางในโฟลเดอร์
`/opt/plane-selfhost/plane-app/` (โฟลเดอร์เดียวกับ `docker-compose.yaml`)
Docker Compose จะรวมให้อัตโนมัติ ทำให้ Plane เปิดพอร์ตแค่ `127.0.0.1:8080`
(ให้ Caddy เป็นด่านหน้ารับ 80/443 เท่านั้น)

### 4.6 สตาร์ท Plane

```bash
cd /opt/plane-selfhost
./setup.sh          # เลือก 2) Start
# หรือรันตรง ๆ:
# cd plane-app && docker compose --env-file plane.env up -d
docker compose -f plane-app/docker-compose.yaml --env-file plane-app/plane.env ps
```

รอสักครู่ให้ `migrator` รัน migration เสร็จ (จะ exit เอง) และ service อื่นขึ้นครบ

### 4.7 ตั้งค่า Caddy (HTTPS)

```bash
cd /opt/plane-selfhost/caddy
nano Caddyfile      # แก้ plane.example.com และ you@example.com เป็นค่าจริง
docker compose up -d
docker compose logs -f caddy   # ดูว่าออกใบ SSL สำเร็จ (Ctrl+C ออก)
```

เปิดเบราว์เซอร์ไปที่ `https://plane.example.com` — จะเจอหน้าสมัคร admin คนแรก

> **บัญชีแรกที่สมัคร = instance admin**. God-mode / หน้าตั้งค่าระบบอยู่ที่
> `https://plane.example.com/god-mode`

---

## 5. ตั้งค่า Backup ขึ้น Cloudflare R2

### 5.1 สร้าง R2 bucket + API token

1. Cloudflare Dashboard → **R2** → **Create bucket** ตั้งชื่อ เช่น `plane-backups`
2. **R2** → **Manage R2 API Tokens** → **Create API Token**
   - Permission: **Object Read & Write**
   - จดค่า **Access Key ID**, **Secret Access Key**
3. จด **Account ID** (อยู่หน้า R2 overview) — เอาไปใส่ใน endpoint

### 5.2 ตั้งค่า rclone

```bash
cd /opt/plane-selfhost/backup
cp rclone.conf.example rclone.conf
nano rclone.conf    # ใส่ access_key_id / secret_access_key / endpoint (Account ID)

# ทดสอบเชื่อมต่อ
rclone --config /opt/plane-selfhost/backup/rclone.conf lsd r2:
```

### 5.3 ทดสอบ backup ด้วยมือ

```bash
cd /opt/plane-selfhost/backup
chmod +x backup-plane.sh
# ตรวจว่าตัวแปรด้านบนสคริปต์ (PLANE_DIR, R2_BUCKET ฯลฯ) ถูกต้อง
./backup-plane.sh
```

ถ้าสำเร็จจะเห็นไฟล์ใน R2 ที่ `plane-backups/plane/<วันเวลา>/`
ประกอบด้วย `plane-db-*.dump.gz`, `plane-uploads-*.tar.gz`, `plane.env.bak`

### 5.4 ติดตั้ง cron (8 โมงเช้า + 5 ทุ่ม เวลาไทย)

```bash
sudo bash /opt/plane-selfhost/backup/install-cron.sh
```

จะสร้าง `/etc/cron.d/plane-backup` รันวันละ 2 ครั้ง เวลา **08:00** และ **23:00**
ตาม `Asia/Bangkok` (ไม่ว่าเครื่องจะตั้ง timezone อะไร). ดู log ได้ที่
`/var/log/plane-backup.log`

> ถ้า cron ของระบบไม่รองรับ `CRON_TZ` ให้ใช้เวลาแบบ UTC แทน:
> `01:00 UTC = 08:00 ไทย` และ `16:00 UTC = 23:00 ไทย`

---

## 6. การกู้คืน (Restore)

```bash
# 1) ดึง backup ที่ต้องการจาก R2
mkdir -p /opt/plane-selfhost/restore-tmp
rclone --config /opt/plane-selfhost/backup/rclone.conf \
  copy r2:plane-backups/plane/20260723-2300 /opt/plane-selfhost/restore-tmp

# 2) กู้ฐานข้อมูล (จะถามยืนยันก่อนเขียนทับ)
cd /opt/plane-selfhost/backup
chmod +x restore-db.sh
./restore-db.sh /opt/plane-selfhost/restore-tmp/plane-db-20260723-2300.dump.gz
```

การกู้ไฟล์แนบ MinIO: แตก `plane-uploads-*.tar.gz` แล้วนำ mirror กลับเข้า MinIO
(หรือ copy เข้า volume ของ `plane-minio`) — ทำเฉพาะกรณีข้อมูลไฟล์เสียหาย

---

## 7. คำสั่งที่ใช้บ่อย

```bash
# สถานะ service ทั้งหมด
docker compose -f /opt/plane-selfhost/plane-app/docker-compose.yaml \
  --env-file /opt/plane-selfhost/plane-app/plane.env ps

# ดู log (เช่น api)
docker compose -f /opt/plane-selfhost/plane-app/docker-compose.yaml \
  --env-file /opt/plane-selfhost/plane-app/plane.env logs -f api

# อัปเกรด Plane เป็นเวอร์ชันล่าสุด
cd /opt/plane-selfhost && ./setup.sh   # เลือก 5) Upgrade

# ดู backup ล่าสุดบน R2
rclone --config /opt/plane-selfhost/backup/rclone.conf \
  lsl r2:plane-backups/plane | tail
```

---

## 8. ความปลอดภัย / ข้อควรระวัง

- เปลี่ยน `SECRET_KEY`, `POSTGRES_PASSWORD`, รหัส MinIO และ RabbitMQ ก่อนขึ้น production
- เปิด firewall ให้เข้าได้เฉพาะพอร์ต **22, 80, 443** (Plane proxy ผูกกับ 127.0.0.1 อยู่แล้ว)
- เก็บไฟล์ `rclone.conf` และ `plane.env` ให้ปลอดภัย (`chmod 600`) เพราะมีความลับ
- ทดสอบ **restore** จริงเป็นระยะ — backup ที่กู้ไม่ได้ = ไม่มี backup
- R2 มี free tier 10GB; ตั้ง `R2_RETENTION_DAYS` ในสคริปต์ให้เหมาะกับพื้นที่

---

## หมายเหตุเรื่องเวอร์ชัน

Plane อัปเดตบ่อย และ service/ตัวแปรอาจเปลี่ยนตามเวอร์ชัน คู่มือนี้จึงใช้ `setup.sh`
อย่างเป็นทางการในการดึง `docker-compose.yaml` + `plane.env` เวอร์ชันล่าสุด แทนการเขียน
compose เอง เพื่อให้ service ตรงกับ release เสมอ ส่วน Caddy + สคริปต์ backup เป็นชั้นที่
เราเพิ่มเข้าไปเองและทำงานร่วมกับ compose ของ Plane ได้

**แหล่งอ้างอิง:** [Plane Docker Compose docs](https://developers.plane.so/self-hosting/methods/docker-compose) ·
[Plane Backup & Restore](https://developers.plane.so/self-hosting/manage/backup-restore) ·
[Cloudflare R2 + rclone](https://rclone.org/s3/#cloudflare-r2)
