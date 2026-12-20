#!/bin/bash

# Ask whether to use Headscale (or another custom control server) instead of Tailscale's servers.
LOGIN_SERVER=""
echo "If you use Headscale, enter its domain or URL (e.g. headscale.example.com)."
echo "Press Enter to use the default Tailscale servers."
if (exec </dev/tty) 2>/dev/null; then
    read -r -p "Headscale domain/URL [default: Tailscale]: " LOGIN_SERVER < /dev/tty
fi
LOGIN_SERVER="$(printf '%s' "$LOGIN_SERVER" | tr -d '[:space:]')"
if [[ -n "$LOGIN_SERVER" && "$LOGIN_SERVER" != http://* && "$LOGIN_SERVER" != https://* ]]; then
    LOGIN_SERVER="https://$LOGIN_SERVER"
fi
LOGIN_SERVER="${LOGIN_SERVER%/}"
URL_REGEX='^https?://(\[[0-9A-Fa-f:]+\]|[A-Za-z0-9._-]+)(:[0-9]+)?(/[A-Za-z0-9._~/%-]*)?$'
if [[ -n "$LOGIN_SERVER" && ! "$LOGIN_SERVER" =~ $URL_REGEX ]]; then
    echo "Error: Invalid Headscale/login server URL: $LOGIN_SERVER" >&2
    exit 1
fi
if [[ -n "$LOGIN_SERVER" ]]; then
    echo "Using Headscale/login server: $LOGIN_SERVER"
else
    echo "Using default Tailscale servers."
fi

echo "......"
sleep 1
echo "............."
sleep 1
arch=""
echo "Running Tailscale install script for subnet route and exit node..........."
sleep 5

# Finding Architecture.
case "$(uname -m)" in
  x86_64|amd64)
    arch="amd64"
    ;;
  x86|i386|i686)
    arch="386"
    ;;
  aarch64|arm64)
    arch="arm64"
    ;;
  armv7l|armv6l|aarch32|arm)
    arch="arm"
    ;;
  riscv64)
    arch="riscv64"
    ;;
  *)
    echo "Error: Unsupported architecture: $(uname -m)" >&2
    exit 1
    ;;
esac
echo "supported tailscale zip $arch"

sleep 5
batocera-services stop tailscale || true
pkill -x tailscaled 2>/dev/null || true
echo "Stopping existing tailscale......."
sleep 5
batocera-services disable tailscale
echo "Disabling existing tailscale......"
sleep 5


# Creating temp files
echo "Creating temp files......."
TMP_DIR="/userdata/temp-tailscale-install"
rm -rf "$TMP_DIR"
mkdir -p "$TMP_DIR"
trap 'rm -rf "$TMP_DIR"' EXIT
cd "$TMP_DIR" || exit 1
sleep 5
# Download latest tailscale zip as per architecture
echo "Downloading latest tailscale for your system........"
if ! wget -q https://pkgs.tailscale.com/stable/tailscale_latest_$arch.tgz; then
    echo "Error: Failed to download Tailscale for $arch." >&2
    exit 1
fi
sleep 8
# Extracting Zip Files
echo "Extracting Files and Creating Tailscale Folders......."
if ! tar -tzf tailscale_latest_$arch.tgz > /dev/null 2>&1; then
    echo "Error: Downloaded Tailscale archive is invalid." >&2
    exit 1
fi
TAILSCALE_DIR=$(tar -tzf "tailscale_latest_${arch}.tgz" | head -n1 | cut -d/ -f1)
if [[ -z "$TAILSCALE_DIR" || "$TAILSCALE_DIR" == "." || "$TAILSCALE_DIR" == ".." || "$TAILSCALE_DIR" == -* ]]; then
    echo "Error: Unexpected archive layout in Tailscale download." >&2
    exit 1
fi
if ! tar -xf "tailscale_latest_${arch}.tgz"; then
    echo "Error: Failed to extract the Tailscale archive." >&2
    exit 1
fi
if [[ ! -f "$TAILSCALE_DIR/tailscale" || ! -f "$TAILSCALE_DIR/tailscaled" || ! -d "$TAILSCALE_DIR/systemd" ]]; then
    echo "Error: Tailscale binaries not found in the downloaded archive." >&2
    exit 1
fi
cd "$TAILSCALE_DIR" || exit 1
echo "Installing $TAILSCALE_DIR"
if [[ -e /userdata/tailscale/state || -e /userdata/tailscale/login_server ]]; then
    echo "Note: Replacing existing /userdata/tailscale (including saved state/login_server). Use update.sh to upgrade without losing state."
fi
rm -rf /userdata/tailscale
mkdir /userdata/tailscale
if [[ -n "$LOGIN_SERVER" ]]; then
    printf '%s\n' "$LOGIN_SERVER" > /userdata/tailscale/login_server
fi
mv systemd /userdata/tailscale/systemd
mv tailscale /userdata/tailscale/tailscale
mv tailscaled /userdata/tailscale/tailscaled
cd /userdata || exit 1
rm -rf "$TMP_DIR"
sleep 5
echo "Configuring Tailscale service......"
mkdir -p /userdata/system/services
sleep 5
rm -rf /userdata/system/services/tailscale
cat << 'EOF' > /userdata/system/services/tailscale
#!/bin/bash

stop_tailscale() {
    pkill -x tailscaled 2>/dev/null || true
    i=0
    while [[ $i -lt 5 ]] && pgrep -x tailscaled > /dev/null 2>&1; do
        sleep 1
        i=$((i+1))
    done
    if pgrep -x tailscaled > /dev/null 2>&1; then
        pkill -9 -x tailscaled 2>/dev/null || true
    fi
}

start_tailscale() {
    if pgrep -x tailscaled > /dev/null 2>&1; then
        echo "Tailscale is already running."
        exit 0
    fi

    INTERFACE=""
    CIDDR=""
    i=0
    while [[ $i -lt 60 ]]; do
        INTERFACE=$(ip -o -4 route show to default | awk 'NR==1 {print $5}')
        if [[ -n "$INTERFACE" ]] && ip link show "$INTERFACE" > /dev/null 2>&1; then
            CIDDR=$(ip -o -f inet addr show "$INTERFACE" | awk 'NR==1 {print $4}')
            if [[ -n "$CIDDR" ]]; then
                break
            fi
        fi
        sleep 1
        i=$((i+1))
    done

    if [[ -z "$INTERFACE" ]] || ! ip link show "$INTERFACE" > /dev/null 2>&1; then
        echo "Error: Interface $INTERFACE does not exist." >&2
        exit 1
    fi

    if [[ -z "$CIDDR" ]]; then
        echo "Error: No IP address found for interface $INTERFACE." >&2
        exit 1
    fi

    IP=$(echo "$CIDDR" | cut -d'/' -f1)
    PREFIX=$(echo "$CIDDR" | cut -d'/' -f2)

    MASK=$(( 0xFFFFFFFF << (32 - PREFIX) & 0xFFFFFFFF ))
    MASK_OCTETS=$(printf "%d.%d.%d.%d" $(( (MASK >> 24) & 0xFF )) \
                                      $(( (MASK >> 16) & 0xFF )) \
                                      $(( (MASK >> 8) & 0xFF )) \
                                      $(( MASK & 0xFF )))

    IFS=. read -r o1 o2 o3 o4 <<< "$IP"
    IFS=. read -r m1 m2 m3 m4 <<< "$MASK_OCTETS"
    NETWORK=$(printf "%d.%d.%d.%d" $(( o1 & m1 )) \
                                  $(( o2 & m2 )) \
                                  $(( o3 & m3 )) \
                                  $(( o4 & m4 )))

    CIDR=$(printf '%s/%s' "$NETWORK" "$PREFIX")

    mkdir -p /dev/net
    if [[ ! -c /dev/net/tun ]]; then
        rm -f /dev/net/tun
        mknod /dev/net/tun c 10 200
        chmod 600 /dev/net/tun
    fi

    if [[ -f /etc/sysctl.d/99-tailscale.conf ]]; then
        sysctl -p /etc/sysctl.d/99-tailscale.conf > /dev/null 2>&1 || true
    fi

    ethtool -K "$INTERFACE" rx-udp-gro-forwarding on rx-gro-list off 2>/dev/null || true
    ethtool -K "$INTERFACE" gro off 2>/dev/null || true
    iptables -t nat -C POSTROUTING -o "$INTERFACE" -j MASQUERADE 2>/dev/null || iptables -t nat -A POSTROUTING -o "$INTERFACE" -j MASQUERADE
    ip6tables -t nat -C POSTROUTING -o "$INTERFACE" -j MASQUERADE 2>/dev/null || ip6tables -t nat -A POSTROUTING -o "$INTERFACE" -j MASQUERADE

    /userdata/tailscale/tailscaled -state /userdata/tailscale/state > /userdata/tailscale/tailscaled.log 2>&1 &
    # Wait for tailscaled to become ready before configuring it.
    i=0
    while [[ $i -lt 30 ]]; do
        if /userdata/tailscale/tailscale debug prefs > /dev/null 2>&1; then
            break
        fi
        sleep 1
        i=$((i+1))
    done
    if ! /userdata/tailscale/tailscale debug prefs > /dev/null 2>&1; then
        echo "Error: tailscaled did not become ready. Check /userdata/tailscale/tailscaled.log." >&2
        exit 1
    fi

    TAILSCALE_UP_ARGS=(
        "--advertise-routes=$CIDR"
        "--snat-subnet-routes=false"
        "--accept-routes=false"
        "--advertise-exit-node"
        "--accept-dns=true"
    )
    if [[ -s /userdata/tailscale/login_server ]]; then
        LOGIN_SERVER=$(tr -d '[:space:]' < /userdata/tailscale/login_server)
        if [[ -n "$LOGIN_SERVER" ]]; then
            TAILSCALE_UP_ARGS+=("--login-server=$LOGIN_SERVER")
        fi
    fi

    /userdata/tailscale/tailscale up "${TAILSCALE_UP_ARGS[@]}"
}

case "$1" in
    start)
        start_tailscale
        ;;
    stop)
        stop_tailscale
        ;;
    restart)
        stop_tailscale
        start_tailscale
        ;;
    *)
        exit 0
        ;;
esac

EOF
chmod +x /userdata/system/services/tailscale
echo "Creating tun, forwarding ip and saving batocera-overlay....."
mkdir -p /dev/net
if [[ ! -c /dev/net/tun ]]; then
    rm -f /dev/net/tun
    mknod /dev/net/tun c 10 200
    chmod 600 /dev/net/tun
fi
mkdir -p /etc/sysctl.d
cat <<EOL > "/etc/sysctl.d/99-tailscale.conf"
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
EOL
sleep 4
sysctl -p /etc/sysctl.d/99-tailscale.conf
echo "IP Forwarded......."
sleep 4
batocera-save-overlay
echo "Batocera Overlay Saved......"
sleep 4

echo "Working on it........DONE"
sleep 2
batocera-services enable tailscale
echo "Batocera services of tailscale enabled."
sleep 5
# Start Tailscale daemon through the service
echo "Starting Tailscale......"
sleep 5
echo "Login to tailscale using given link and approve the machine"
sleep 5
batocera-services start tailscale
start_status=$?
if [[ $start_status -ne 0 ]]; then
    echo "Warning: Tailscale was installed, but the Tailscale service failed to start (exit $start_status)." >&2
    echo "Check /userdata/tailscale/tailscaled.log and /userdata/system/services/tailscale." >&2
    exit "$start_status"
fi

INTERFACE=$(ip -o -4 route show to default | awk 'NR==1 {print $5}')

if [[ -z "$INTERFACE" ]] || ! ip link show "$INTERFACE" > /dev/null 2>&1; then
    echo "Error: Interface $INTERFACE does not exist." >&2
    exit 1
fi

CIDDR=$(ip -o -f inet addr show "$INTERFACE" | awk 'NR==1 {print $4}')

if [ -z "$CIDDR" ]; then
    echo "Error: No IP address found for interface $INTERFACE." >&2
    exit 1
fi

IP=$(echo "$CIDDR" | cut -d'/' -f1)
PREFIX=$(echo "$CIDDR" | cut -d'/' -f2)

MASK=$(( 0xFFFFFFFF << (32 - PREFIX) & 0xFFFFFFFF ))
MASK_OCTETS=$(printf "%d.%d.%d.%d" $(( (MASK >> 24) & 0xFF )) \
                                  $(( (MASK >> 16) & 0xFF )) \
                                  $(( (MASK >> 8) & 0xFF )) \
                                  $(( MASK & 0xFF )))

IFS=. read -r o1 o2 o3 o4 <<< "$IP"
IFS=. read -r m1 m2 m3 m4 <<< "$MASK_OCTETS"
NETWORK=$(printf "%d.%d.%d.%d" $(( o1 & m1 )) \
                              $(( o2 & m2 )) \
                              $(( o3 & m3 )) \
                              $(( o4 & m4 )))

CIDR=$(printf '%s/%s' "$NETWORK" "$PREFIX")
echo "Your Interface is $INTERFACE"
sleep 3
echo "Your CIDR is $CIDR"
sleep 3
echo "starting tailscale with 'CIDR: $CIDR' and 'Exit Node'"
echo "Batocera Started Successfully."
sleep 5
echo "Check Tailscale interface and connected ip using command 'ip a'."
sleep 5
echo "Running 'ip a' command for you...."
sleep 5
ip a
echo "....."
echo ".........."
sleep 2
echo "Above you will see tailscale interface (example: 'tailscale0' below '$INTERFACE') and 'tailscale ip'"
sleep 10
echo "if 'Yes' then you have successfully configured tailscale in your batocera machine."
sleep 5
echo "if 'No' then reboot your machine and run the script again."
sleep 5
echo "Go back to tailscale admin console page and click on your newly added batocera machine and you'll find 'subnets' and 'exit node' options waiting to be approved."
sleep 5
echo "Approve them, Disable Key Expiry' and you are done."
sleep 3
echo "Your Welcome....."
sleep 3
