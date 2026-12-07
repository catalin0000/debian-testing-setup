#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ "${EUID}" -ne 0 && -z "${SUDO_USER:-}" ]]; then
    :
fi

as_root() {
    if [[ $EUID -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

log() { printf '\033[1;34m[setup-firefox-vpn]\033[0m %s\n' "$*"; }

log "Installing Firefox ESR, VPN tools, and lightweight SOCKS5 proxy packages..."
as_root apt-get update -o Acquire::http::Pipeline-Depth=0 -o Acquire::Retries=3
as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    -o Acquire::http::Pipeline-Depth=0 -o Acquire::Retries=3 \
    firefox-esr microsocks socat openvpn wireguard-tools nftables iproute2 curl jq

log "Deploying host Firefox policy (Dark theme + pinned FoxyProxy & Multi-Account Containers)..."
as_root mkdir -p /usr/share/firefox-esr/distribution /etc/firefox
as_root install -m 0644 "$SCRIPT_DIR/configs/firefox/host-vpn-policies.json" \
    /usr/share/firefox-esr/distribution/policies.json
as_root install -m 0644 "$SCRIPT_DIR/configs/firefox/foxyproxy-vpn-proxies.json" \
    /etc/firefox/foxyproxy-vpn-proxies.json

log "Installing 'vpn-proxy' CLI to /usr/local/bin/vpn-proxy..."
as_root install -m 0755 "$SCRIPT_DIR/configs/bin/vpn-proxy" /usr/local/bin/vpn-proxy

log "Done!"
cat <<'EOF'
Next steps:
  1. Start a split-tunnel VPN proxy (does not alter host routes):
       sudo vpn-proxy up /path/to/vpn.ovpn
       # WireGuard or persistent across reboots:
       # sudo vpn-proxy up /path/to/wg0.conf --port 1080 --service
  2. Test exit IP through the proxy:
       vpn-proxy test 1080
  3. Open a shell confined to that VPN namespace (all traffic + DNS routed via VPN):
       vpn-proxy shell 1080   # or press Win+Shift+p / click 'vpn-proxy' on bottom Waybar
  4. Open Firefox -> FoxyProxy -> Options -> Import:
       /etc/firefox/foxyproxy-vpn-proxies.json
     (pre-loads editable SOCKS5 presets for ports 1080-1085 with Proxy DNS enabled)
  5. Stop when finished:
       sudo vpn-proxy down 1080
EOF
