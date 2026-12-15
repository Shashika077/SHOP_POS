#!/usr/bin/env bash
# Cools Spot admin dashboard — install on a Ubuntu/Debian VPS (no domain needed).
# Usage (as root):
#   curl -fsSL https://raw.githubusercontent.com/Shashika077/SHOP_POS/main/scripts/deploy_vps.sh | bash
# Or after clone:
#   cd /home/shop/SHOP_POS && bash scripts/deploy_vps.sh

set -euo pipefail

REPO_URL="${REPO_URL:-https://github.com/Shashika077/SHOP_POS.git}"
APP_ROOT="${APP_ROOT:-/home/shop/SHOP_POS}"
APP_USER="${APP_USER:-shop}"
# Default 8080 so an existing site on :80/:443 is left alone.
HTTP_PORT="${HTTP_PORT:-8080}"
GUNICORN_PORT="${GUNICORN_PORT:-5000}"
PUBLIC_IP="${PUBLIC_IP:-173.249.50.120}"
# Set STOP_PORT_CONFLICTS=1 only if you want this script to stop other :80/:443 containers.
STOP_PORT_CONFLICTS="${STOP_PORT_CONFLICTS:-0}"

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run this script as root (sudo -i)."
  exit 1
fi

echo "==> Installing packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y \
  git curl ca-certificates nginx python3 python3-venv python3-pip \
  build-essential libpq-dev ufw

if ! command -v docker >/dev/null 2>&1; then
  echo "==> Installing Docker"
  curl -fsSL https://get.docker.com | sh
  systemctl enable --now docker
fi

if ! docker compose version >/dev/null 2>&1; then
  apt-get install -y docker-compose-plugin || true
fi

id -u "$APP_USER" >/dev/null 2>&1 || useradd -m -s /bin/bash "$APP_USER"
usermod -aG docker "$APP_USER" || true
mkdir -p /home/shop
chown -R "$APP_USER:$APP_USER" /home/shop

# Docker socket needs root (or docker group). Use root for compose/pull.
systemctl enable --now docker
sleep 1

echo "==> Cloning / updating repo at $APP_ROOT"
# Root may manage a repo owned by $APP_USER — mark it safe.
git config --global --add safe.directory "$APP_ROOT" || true
sudo -u "$APP_USER" git config --global --add safe.directory "$APP_ROOT" || true

if [[ -d "$APP_ROOT/.git" ]]; then
  sudo -u "$APP_USER" git -C "$APP_ROOT" fetch --all
  sudo -u "$APP_USER" git -C "$APP_ROOT" reset --hard origin/main
else
  rm -rf "$APP_ROOT"
  sudo -u "$APP_USER" git clone "$REPO_URL" "$APP_ROOT"
fi

cd "$APP_ROOT"

echo "==> Starting Postgres (Docker as root)"
docker compose -f "$APP_ROOT/docker-compose.yml" up -d

echo "==> Waiting for Postgres"
for i in $(seq 1 30); do
  if docker exec cools_spot_db pg_isready -U cools -d cools_spot >/dev/null 2>&1; then
    break
  fi
  sleep 2
done

ENV_FILE="$APP_ROOT/backend/.env"
if [[ ! -f "$ENV_FILE" ]]; then
  SECRET="$(openssl rand -hex 24)"
  OWNER_PASS="$(openssl rand -base64 12 | tr -d '=+/')"
  DEVICE_TOKEN="$(openssl rand -hex 16)"
  cat > "$ENV_FILE" <<EOF
FLASK_SECRET_KEY=$SECRET
DATABASE_URL=postgresql://cools:cools@127.0.0.1:5433/cools_spot
OWNER_USER=owner
OWNER_PASSWORD=$OWNER_PASS
DEVICE_TOKEN=$DEVICE_TOKEN
EOF
  chown "$APP_USER:$APP_USER" "$ENV_FILE"
  chmod 600 "$ENV_FILE"
  echo "$OWNER_PASS" > /root/shop_owner_password.txt
  chmod 600 /root/shop_owner_password.txt
else
  OWNER_PASS="$(grep '^OWNER_PASSWORD=' "$ENV_FILE" | cut -d= -f2-)"
fi

echo "==> Python virtualenv + dependencies"
sudo -u "$APP_USER" bash -lc "
  cd '$APP_ROOT/backend'
  python3 -m venv .venv
  . .venv/bin/activate
  pip install --upgrade pip
  pip install -r requirements.txt
"

echo "==> Creating systemd service"
cat > /etc/systemd/system/cools-spot.service <<EOF
[Unit]
Description=Cools Spot admin dashboard
After=network.target docker.service
Requires=docker.service

[Service]
User=$APP_USER
Group=$APP_USER
WorkingDirectory=$APP_ROOT/backend
EnvironmentFile=$ENV_FILE
ExecStart=$APP_ROOT/backend/.venv/bin/gunicorn -w 2 -b 127.0.0.1:$GUNICORN_PORT wsgi:app
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now cools-spot.service

echo "==> Nginx reverse proxy on port $HTTP_PORT (leaves existing :80/:443 sites alone)"
if [[ "$STOP_PORT_CONFLICTS" == "1" ]] && command -v docker >/dev/null 2>&1; then
  docker ps --format '{{.ID}} {{.Ports}}' | while read -r id ports; do
    if echo "$ports" | grep -Eq '(:80->|:443->)'; then
      echo "STOP_PORT_CONFLICTS=1 — stopping container $id ($ports)"
      docker stop "$id" || true
    fi
  done
fi

# Do not steal default_server on 80/443 — only bind the shop port.
cat > /etc/nginx/sites-available/cools-spot <<EOF
server {
    listen $HTTP_PORT;
    listen [::]:$HTTP_PORT;
    server_name _;

    client_max_body_size 20m;

    location / {
        proxy_pass http://127.0.0.1:$GUNICORN_PORT;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
EOF

ln -sfn /etc/nginx/sites-available/cools-spot /etc/nginx/sites-enabled/cools-spot
# Restore stock default site if present (so :80 is not broken when we are on 8080).
if [[ -f /etc/nginx/sites-available/default ]]; then
  ln -sfn /etc/nginx/sites-available/default /etc/nginx/sites-enabled/default || true
fi
nginx -t
systemctl enable --now nginx
systemctl reload nginx

echo "==> Firewall"
ufw allow OpenSSH || true
ufw allow "$HTTP_PORT"/tcp || true
ufw --force enable || true

sleep 2
systemctl --no-pager --full status cools-spot.service | sed -n '1,15p' || true

cat <<MSG

========================================
Cools Spot dashboard is live
========================================
Open shop dashboard:
  http://$PUBLIC_IP:$HTTP_PORT/

Existing sites on :80 / :443 were not modified (unless STOP_PORT_CONFLICTS=1).

Login:
  user: owner
  password: $OWNER_PASS
  (also saved in /root/shop_owner_password.txt)

Useful commands:
  systemctl status cools-spot
  systemctl restart cools-spot
  journalctl -u cools-spot -f
  cd $APP_ROOT && sudo -u $APP_USER git pull && systemctl restart cools-spot

Notes:
  - No domain required — use the VPS IP.
  - Postgres is on Docker port 5433 (localhost only from host).
  - Change OWNER_PASSWORD in $ENV_FILE then: systemctl restart cools-spot
========================================
MSG
