# vpsos

Turn a fresh Ubuntu/Debian VPS into a browser-accessible desktop farm.
Real Linux rootfs images (Ubuntu, Debian, Kali, Alpine, Fedora, Arch) and real
Windows via QEMU/KVM. noVNC in the browser, optional Cloudflare tunnel for a
public HTTPS link.

## Install

    git clone https://github.com/whitigerxgaming-design/WINTROS.git
    cd WINTROS && sudo ./install.sh

## Use

    sudo WINTROS start --os ubuntu --public
    sudo WINTROS start --os kali            # LAN/port only
    sudo WINTROS list
    sudo WINTROS stop ubuntu-ab12
    sudo WINTROS rm   ubuntu-ab12
    sudo WINTROS panel                      # web UI :8080

## Requirements

- Ubuntu 22.04/24.04 or Debian 12, root, x86_64 or arm64
- 2 GB RAM + 8 GB disk per Linux desktop; 4 GB RAM + 32 GB disk for Windows
- Windows additionally needs `/dev/kvm` (bare metal or nested virt)

## Timing

Linux desktops: image pull + boot is ~40-120 s on a decent VPS.
Windows: 10-20 min on first install (real OS install), then seconds on restart.

## Security notes

- Every instance has its own random password; set `--user/--pass` to override.
- `trycloudflare.com` links are ephemeral and public — fine for demos, not secrets.
- Restrict the panel port or put it behind the tunnel only.
- For persistent access use a named Cloudflare tunnel or a Caddy + domain setup.
