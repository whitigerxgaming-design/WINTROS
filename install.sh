#!/usr/bin/env bash
# VPSOS bootstrap — run once, as root, from the cloned repo.
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "run as root"; exit 1; }
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST=/opt/vpsos

echo "[*] checking host"
. /etc/os-release
case "$ID" in ubuntu|debian) ;; *) echo "! untested distro: $ID (continuing)";; esac
ARCH="$(dpkg --print-architecture 2>/dev/null || echo amd64)"
[[ "$ARCH" =~ ^(amd64|arm64)$ ]] || { echo "unsupported arch $ARCH"; exit 1; }
grep -qE 'vmx|svm' /proc/cpuinfo && echo "[+] KVM available (Windows supported)" \
  || echo "[!] no KVM — Linux only"

echo "[*] installing dependencies"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq ca-certificates curl jq openssl python3 ss >/dev/null

if ! command -v docker >/dev/null 2>&1; then
  echo "[*] installing docker"
  curl -fsSL https://get.docker.com | sh
fi
systemctl enable --now docker >/dev/null 2>&1 || true

if ! command -v cloudflared >/dev/null 2>&1; then
  echo "[*] installing cloudflared"
  curl -fsSL -o /tmp/cf.deb \
    "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${ARCH}.deb"
  dpkg -i /tmp/cf.deb >/dev/null
fi

echo "[*] installing vpsos to $DEST"
mkdir -p "$DEST"
cp -a "$SRC"/. "$DEST"/
rm -rf "$DEST/.git"
chmod +x "$DEST/vpsos.sh" "$DEST/install.sh"
ln -sf "$DEST/vpsos.sh" /usr/local/bin/vpsos

echo "[*] pre-pulling base images (speeds up first launch)"
docker pull lscr.io/linuxserver/webtop:ubuntu-xfce >/dev/null 2>&1 &
docker pull lscr.io/linuxserver/kali-linux:latest   >/dev/null 2>&1 &
wait

cat <<'EOF'

  done. quick start:

    vpsos list
    sudo vpsos start --os ubuntu --public
    sudo vpsos start --os kali  --public
    sudo vpsos panel            # web UI on :8080

EOF