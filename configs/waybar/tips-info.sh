#!/usr/bin/env bash
set -euo pipefail

read -r -d '' tooltip <<'EOF' || true
<tt><b>Quick Tips &amp; Workarounds</b>

<b>OpenVPN in Incus Container (Arch kernel 7.x DCO)</b>
sudo openvpn --disable-dco --config vpn.ovpn
  <i>or add 'disable-dco' inside the .ovpn file</i>

<b>Split-Tunnel VPN Proxy (Host)</b>
sudo vpn-proxy up &lt;cfg&gt; [--port 1080] [--service]
vpn-proxy service start|stop|restart|status [port]
vpn-proxy shell [port]    <i>Win+Shift+p / bottom bar</i>
sudo vpn-proxy expose &lt;fwd_port&gt; [proxy_port]
vpn-proxy test [port]     sudo vpn-proxy down [port|all] [--disable]

<b>Incus Containers (Kali)</b>
container new &lt;name&gt; [--vm] [--bridge]
container sync-ssh &lt;name&gt;     <i>Refresh host ~/.ssh keys/config</i>
container gui &lt;name&gt; [cmd] | --permanent | --off
container bridge &lt;name&gt; on|off
container snap &lt;name&gt; [snap] | restore &lt;name&gt; [snap]

<b>Clipboard, Touchpad &amp; Wallpapers</b>
xclipc                    Copy stdin to host Sway clipboard
./helpers/touchpad-scroll.sh reverse|natural
./helpers/setup-wallpapers.sh [--next|--pull|--restore]</tt>
EOF

jq -nc --arg text "" --arg tooltip "$tooltip" \
    '{text: $text, tooltip: $tooltip}'
