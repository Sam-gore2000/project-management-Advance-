# Deploying ProjectFlow to a VPS (Docker + Nginx + Let's Encrypt)

Assumes a fresh Ubuntu 22.04/24.04 VPS and a domain whose DNS **A record**
already points at the VPS's public IP (you said your domain is ready —
confirm `dig yourdomain.com +short` returns your VPS IP before continuing).

---

## 0. What you're building

```
Internet (443/80)
      │
      ▼
Host Nginx + Certbot  ← runs directly on the VPS, owns the domain + SSL cert
      │  proxies to 127.0.0.1:8080
      ▼
┌─────────────────────────────────────────┐
│ Docker (internal network, not exposed)  │
│                                          │
│  frontend (nginx + built React app)     │
│        │ proxies /api, /uploads         │
│        ▼                                │
│  backend (Node/Express on :5000)        │
│        │                                │
│        ▼                                │
│  mysql (MySQL 8, persisted volume)      │
└─────────────────────────────────────────┘
```

Only the host Nginx touches the public internet. Docker never binds to
`0.0.0.0` for backend/mysql, and frontend only binds to `127.0.0.1:8080` —
none of it is reachable except through host Nginx.

---

## 1. Install Docker

```bash
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker $USER
newgrp docker   # or log out/in
docker --version
docker compose version
```

## 2. Install host Nginx + Certbot

```bash
sudo apt update
sudo apt install -y nginx certbot python3-certbot-nginx
```

## 3. Get the code onto the VPS

```bash
# from your local machine, or git clone if you push this to a repo
scp -r projectflow your-user@your-vps-ip:/home/your-user/
ssh your-user@your-vps-ip
cd projectflow
```

## 4. Configure secrets

```bash
cp .env.example .env
nano .env
```

Fill in real values for **every** field — especially:
- `APP_URL` → `https://yourdomain.com`
- `DB_ROOT_PASSWORD`, `DB_PASSWORD` → long random strings
- `JWT_SECRET` → generate with `openssl rand -base64 48`
- `ANTHROPIC_API_KEY` / `EMAILJS_*` → optional, leave blank to disable those features

**Never commit this file.** It's already in `.gitignore`.

## 5. Build & start the app

```bash
./deploy.sh
```

This builds the images, starts MySQL/backend/frontend, waits for MySQL to
be healthy, and runs the database migration. Check it came up clean:

```bash
docker compose ps
docker compose logs -f backend   # Ctrl+C to stop following
curl http://127.0.0.1:8080/api/health
```

You should see `{"success":true,"message":"ProjectFlow API",...}`.

## 6. Point host Nginx at it

```bash
sudo cp deploy/nginx.conf.example /etc/nginx/sites-available/projectflow
sudo nano /etc/nginx/sites-available/projectflow   # replace yourdomain.com with your real domain
sudo ln -s /etc/nginx/sites-available/projectflow /etc/nginx/sites-enabled/
sudo rm -f /etc/nginx/sites-enabled/default          # avoid the default site clashing
sudo nginx -t
sudo systemctl reload nginx
```

At this point `http://yourdomain.com` should load the app (no HTTPS yet).

## 7. Turn on HTTPS

```bash
sudo certbot --nginx -d yourdomain.com -d www.yourdomain.com
```

Certbot edits the Nginx config in place to add the SSL server block and
sets up auto-renewal (`systemctl status certbot.timer` to confirm). Pick
"redirect HTTP to HTTPS" when prompted.

Visit `https://yourdomain.com` — you should see the app with a valid cert.

## 8. Open the firewall (if `ufw` is active)

```bash
sudo ufw allow 'Nginx Full'   # opens 80 + 443
sudo ufw status
```

Note there's nothing to open for ports 5000/3306/8080 — they're either
internal-only to Docker or bound to localhost, so `ufw` doesn't need to
know about them.

---

## Day-2 operations

**Redeploy after pulling new code:**
```bash
git pull   # or scp the updated folder again
./deploy.sh
```

**View logs:**
```bash
docker compose logs -f backend
docker compose logs -f frontend
```

**Back up the database:**
```bash
docker compose exec mysql mysqldump -u root -p"$(grep DB_ROOT_PASSWORD .env | cut -d= -f2)" projectflow > backup-$(date +%F).sql
```

**Back up uploaded files** (avatars/chat-files/documents live in the
`backend_uploads` named Docker volume):
```bash
docker run --rm -v projectflow_backend_uploads:/data -v "$PWD":/backup alpine \
  tar czf /backup/uploads-backup-$(date +%F).tar.gz -C /data .
```

**Run a one-off migration manually** (deploy.sh already does this, but if
you ever need to re-run it after a schema change):
```bash
docker compose exec backend npm run migrate
```

**SSL renewal** is automatic via the `certbot.timer` systemd job — nothing
to do. Test it works with:
```bash
sudo certbot renew --dry-run
```

---

## If you'd rather use your VPS's existing MySQL instead of the Dockerized one

Remove the `mysql` service block from `docker-compose.yml`, remove
`mysql_data` from `volumes:`, and in `.env` set `DB_HOST` to the real host
(you'll need to add `DB_HOST` to the `environment:` block under `backend:`
in `docker-compose.yml` since it's currently hardcoded to `mysql`).
