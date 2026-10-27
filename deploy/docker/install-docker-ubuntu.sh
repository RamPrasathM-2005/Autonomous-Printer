#!/usr/bin/env bash
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo 'Run with sudo bash deploy/docker/install-docker-ubuntu.sh'; exit 1; }
. /etc/os-release
[[ "$ID" == ubuntu ]] || { echo 'This installer is for Ubuntu only.'; exit 1; }
case "$VERSION_ID" in 22.04|24.04|26.04|26.10) ;; *) echo 'Check Docker support for this Ubuntu release first.'; exit 1;; esac
if command -v docker >/dev/null; then
    docker version
    docker compose version
    echo 'Docker already exists; no packages changed.'
    exit 0
fi
for package in docker.io docker-compose docker-compose-v2 podman-docker containerd runc; do
    if dpkg-query -W -f='${Status}' "$package" 2>/dev/null | grep -q 'install ok installed'; then
        echo "Review existing package before installing Docker: $package"
        exit 1
    fi
done
apt-get update
apt-get install -y ca-certificates curl
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
[[ ! -e /etc/apt/sources.list.d/docker.sources ]] || { echo 'Review existing docker.sources first.'; exit 1; }
cat > /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: ${UBUNTU_CODENAME:-$VERSION_CODENAME}
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF
apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
systemctl enable --now docker
docker run --rm hello-world
docker compose version
