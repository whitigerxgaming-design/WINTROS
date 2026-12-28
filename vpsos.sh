#!/usr/bin/env bash
# vpsos — launch disposable browser desktops on a VPS.
set -euo pipefail

BASE="${VPSOS_BASE:-/opt/vpsos}"
STATE="$BASE/instances"
PORT_BASE="${VPSOS_PORT_BASE:-6900}"
mkdir -p "$STATE"

die() { echo "! $*" >&2; exit 1; }
rand() { head -c 32 /dev/urandom | base64 | tr -dc 'a-zA-Z0-9' | head -c "${1:-10}"; }

spec_image() {
  case "$1" in
    ubuntu)  echo lscr.io/linuxserver/webtop:ubuntu-xfce ;;
    debian)  echo lscr.io/linuxserver/webtop:debian-xfce ;;
    kali)    echo lscr.io/linuxserver/kali-linux:latest ;;
    alpine)  echo lscr.io/linuxserver/webtop:alpine-xfce ;;
    fedora)  echo lscr.io/linuxserver/webtop:fedora-xfce ;;
    arch)    echo lscr.io/linuxserver/webtop:arch-xfce ;;
    windows) echo dockurr/windows:latest ;;
    *) return 1 ;;
  esac
}
spec_webport() { [[ "$1" == windows ]] && echo 8006 || echo 3000; }

free_port() {
  local p=$PORT_BASE
  while ss -ltnH "sport = :$p" | grep -q .; do p=$((p+1)); done
  echo "$p"
}

cmd_list() {
  printf '%-14s %-10s %-7s %-6s %s\n' NAME OS PORT STATE URL
  for d in "$STATE"/*/; do
    [[ -d "$d" ]] || continue
    local n; n=$(basename "$d")
    local os port state url
    os=$(jq -r .os "$d/meta.json" 2>/dev/null || echo '?')
    port=$(jq -r .port "$d/meta.json" 2>/dev/null || echo '-')
    state=$(docker inspect -f '{{.State.Status}}' "vpsos-$n" 2>/dev/null || echo gone)
    url=$(jq -r '.public // ""' "$d/meta.json" 2>/dev/null || echo '')
    printf '%-14s %-10s %-7s %-6s %s\n' "$n" "$os" "$port" "$state" "${url:-http://$(curl -s4 ifconfig.me):$port}"
  done
}

cmd_start() {
  local os= name= port= public=0 user= pass= json=0 wait=1
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -o|--os) os=$2; shift 2 ;;
      -n|--name) name=$2; shift 2 ;;
      -p|--port) port=$2; shift 2 ;;
      -u|--user) user=$2; shift 2 ;;
      -P|--pass) pass=$2; shift 2 ;;
      --public) public=1; shift ;;
      --json) json=1; shift ;;
      --no-wait) wait=0; shift ;;
      *) die "unknown flag $1" ;;
    esac
  done
  [[ -n $os ]] || die "usage: vpsos start --os ubuntu|debian|kali|alpine|fedora|arch|windows"
  local img; img=$(spec_image "$os") || die "unknown OS '$os'"

  if [[ $os == windows ]]; then
    [[ -e /dev/kvm ]] || die "Windows needs KVM (/dev/kvm missing — enable nested virt)"
  fi

  name=${name:-"$os-$(rand 4)"}
  local dir="$STATE/$name"
  [[ -e $dir ]] && die "instance '$name' exists"
  mkdir -p "$dir/data" "$dir/config"

  port=${port:-$(free_port)}
  local rdp=$((port+1))
  user=${user:-admin}
  pass=${pass:-$(rand 14)}

  cat >"$dir/compose.yml" <<EOF
services:
  desktop:
    image: $img
    container_name: vpsos-$name
    restart: unless-stopped
    shm_size: "1gb"
    security_opt: ["seccomp:unconfined"]
    ports: ["$port:$(spec_webport "$os")"]$( [[ $os == windows ]] && printf '\n      - "%s:3389/tcp"' "$rdp" )
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=${TZ:-UTC}
      - CUSTOM_USER=$user
      - PASSWORD=$pass
      - TITLE=vpsos:$name
      - VERSION=win11
    volumes:
      - "$dir/data:/data"
      - "$dir/config:/config"
EOF
  if [[ $os == windows ]]; then
    sed -i 's|^    shm_size.*||; s|^    security_opt.*||' "$dir/compose.yml"
    sed -i "/environment:/i\\    devices: [\"/dev/kvm\", \"/dev/net/tun\"]\n    cap_add: [\"NET_ADMIN\"]\n    stop_grace_period: 2m" "$dir/compose.yml"
    sed -i 's|- "/data:/data"||; s|"$dir/config:/config"|"$dir/data:/storage"|' "$dir/compose.yml"
  fi

  jq -n --arg os "$os" --arg n "$name" --argjson p "$port" \
        '{os:$os,name:$n,port:$p,public:null}' >"$dir/meta.json"

  echo "[*] pulling $img"
  docker compose -p "vpsos-$name" -f "$dir/compose.yml" up -d

  if [[ $wait == 1 ]]; then
    echo -n "[*] waiting for desktop"
    local i
    for i in $(seq 1 120); do
      curl -fsS -o /dev/null "http://127.0.0.1:$port/" && break
      echo -n "."; sleep 2
      [[ $i == 120 ]] && { echo; die "timeout — check: docker logs vpsos-$name"; }
    done
    echo " ok"
  fi

  local url="http://$(curl -s4 --max-time 4 ifconfig.me || echo 127.0.0.1):$port"
  if [[ $public == 1 ]]; then
    echo "[*] opening tunnel"
    pkill -f "cloudflared.*127.0.0.1:$port" 2>/dev/null || true
    nohup cloudflared tunnel --no-autoupdate --url "http://127.0.0.1:$port" \
      >"$dir/tunnel.log" 2>&1 &
    for _ in $(seq 1 30); do
      url=$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' "$dir/tunnel.log" | head -1 || true)
      [[ -n $url ]] && break; sleep 1
    done
    [[ -n $url ]] || echo "! tunnel failed, see $dir/tunnel.log"
    jq --arg u "$url" '.public=$u' "$dir/meta.json" >"$dir/m.json" && mv "$dir/m.json" "$dir/meta.json"
  fi

  { echo "instance : $name"; echo "os       : $os"; echo "url      : $url"
    echo "user     : $user"; echo "pass     : $pass"; } >"$dir/access.txt"

  if [[ $json == 1 ]]; then
    jq -n --arg n "$name" --arg os "$os" --arg u "$url" --arg us "$user" --arg p "$pass" \
      '{name:$n,os:$os,url:$u,user:$us,pass:$p}'
  else
    echo; cat "$dir/access.txt"; echo
    echo "open the url in your browser. stop with: vpsos stop $name"
  fi
}

cmd_stop() {
  local n=${1:?instance name}
  pkill -f "cloudflared.*:$n" 2>/dev/null || true
  docker compose -p "vpsos-$n" -f "$STATE/$n/compose.yml" down 2>/dev/null || true
  echo "stopped $n"
}
cmd_rm() {
  local n=${1:?instance name}
  cmd_stop "$n"
  docker rmi -f "$(jq -r .image "$STATE/$n/meta.json" 2>/dev/null || true)" >/dev/null 2>&1 || true
  rm -rf "${STATE:?}/$n"
  echo "removed $n"
}
cmd_url() { jq -r '.public // empty' "$STATE/${1:?instance}/meta.json"; }
cmd_logs() { docker logs -f "vpsos-${1:?instance}"; }
cmd_panel() {
  local t; t=${VPSOS_TOKEN:-$(rand 20)}
  VPSOS_TOKEN="$t" python3 "$BASE/panel.py" &
  sleep 1
  echo "panel: http://$(curl -s4 --max-time 4 ifconfig.me || echo 127.0.0.1):8080/?token=$t"
}

cmd_help() { sed -n '2,40p' "$0"; }

case "${1:-help}" in
  start) shift; cmd_start "$@" ;;
  stop) shift; cmd_stop "$@" ;;
  rm) shift; cmd_rm "$@" ;;
  list|ls) cmd_list ;;
  url) shift; cmd_url "$@" ;;
  logs) shift; cmd_logs "$@" ;;
  panel) cmd_panel ;;
  *) cmd_help ;;
esac