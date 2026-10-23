#!/usr/bin/env bash
# First-time provisioning only. Does not change Apache, MySQL or active releases.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo 'Run with sudo bash deploy/docker/prepare-server.sh'; exit 1; }
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ ! -e /etc/achuppori/backend.env ]] || { echo 'Existing backend.env preserved; first-time preparation refused.'; exit 1; }
[[ ! -e /etc/achuppori/create-database.sql ]] || { echo 'Existing database provisioning file preserved; review it first.'; exit 1; }
if getent passwd 10001 >/dev/null || getent group 10001 >/dev/null; then
    echo 'UID/GID 10001 already belongs to a host account. Review the container UID/storage policy first.'
    exit 1
fi
command -v openssl >/dev/null || { echo 'Install openssl first.'; exit 1; }
umask 077
install -d -m 700 /etc/achuppori
install -d -m 755 /opt/achuppori/releases /var/www/html/nec.edu.in/achuppori/releases
install -d -o 10001 -g 10001 -m 750 /var/lib/achuppori/storage
DB_PASSWORD="$(openssl rand -hex 32)"
JWT_SECRET="$(openssl rand -hex 48)"
ADMIN_PASSWORD="$(openssl rand -hex 24)"
sed -e "s/REPLACE_DB_PASSWORD/$DB_PASSWORD/" \
    -e "s/REPLACE_JWT_SECRET/$JWT_SECRET/" \
    -e "s/REPLACE_ADMIN_PASSWORD/$ADMIN_PASSWORD/" \
    "$SCRIPT_DIR/backend.env.example" > /etc/achuppori/backend.env
cat > /etc/achuppori/create-database.sql <<EOF
CREATE DATABASE achuppori CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER 'achuppori_app'@'127.0.0.1' IDENTIFIED BY '$DB_PASSWORD';
GRANT ALL PRIVILEGES ON achuppori.* TO 'achuppori_app'@'127.0.0.1';
EOF
chmod 600 /etc/achuppori/backend.env /etc/achuppori/create-database.sql
echo 'Created private configuration and first-time database SQL in /etc/achuppori.'
echo 'Edit backend.env, review create-database.sql, then follow DOCKER_APACHE_DEPLOYMENT.md.'
