#!/bin/bash

echo "......"
sleep 2
echo "............."
sleep 2
arch=""
echo "Running Tailscale install script for subnet route..........."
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
batocera-services stop tailscale
echo "Stopping existing tailscale......."
sleep 5 
batocera-services disable tailscale
echo "Disabling existing tailscale......."
sleep 5 
# Creating temp files
echo "Creating temp files........"
sleep 5
TMP_DIR="/userdata/temp-tailscale-install"
rm -rf "$TMP_DIR"
mkdir -p "$TMP_DIR"
trap 'rm -rf "$TMP_DIR"' EXIT
cd "$TMP_DIR" || exit 1

# Download latest tailscale zip as per architecture
echo "Downloading latest tailscale for your system........"
if ! wget -q https://pkgs.tailscale.com/stable/tailscale_latest_$arch.tgz; then
    echo "Error: Failed to download Tailscale for $arch." >&2
    exit 1
fi
sleep 5
# Extracting Zip Files
echo "Extracting Files and Creating Tailscale Folders........"
sleep 5
if ! tar -tzf tailscale_latest_$arch.tgz > /dev/null 2>&1; then
    echo "Error: Downloaded Tailscale archive is invalid." >&2
    exit 1
fi
TAILSCALE_DIR=$(tar -tzf tailscale_latest_$arch.tgz | head -n1 | cut -d/ -f1)
if ! gunzip tailscale_latest_$arch.tgz || ! tar -xf tailscale_latest_$arch.tar; then
    echo "Error: Failed to extract the Tailscale archive." >&2
    exit 1
fi
cd "$TAILSCALE_DIR" || exit 1
echo "Installing $TAILSCALE_DIR"
rm -rf /userdata/tailscale
mkdir /userdata/tailscale
mv systemd /userdata/tailscale/systemd
mv tailscale /userdata/tailscale/tailscale
mv tailscaled /userdata/tailscale/tailscaled
cd /userdata || exit 1
rm -rf "$TMP_DIR"

echo "Configuring Tailscale service......."
sleep 5
mkdir -p /userdata/system/services
rm -rf /userdata/system/services/tailscale
cat << 'EOF' > /userdata/system/services/tailscale
#!/bin/bash

if [[ "$1" != "start" ]]; then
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

/userdata/tailscale/tailscaled -state /userdata/tailscale/state > /userdata/tailscale/tailscaled.log 2>&1 &
/userdata/tailscale/tailscale up --advertise-routes=$CIDR --snat-subnet-routes=false --accept-routes

EOF
echo "Creating tun, forwarding ip and saving batocera-overlay....."
sleep 5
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

batocera-save-overlay
echo "Saving Batocera Overlay"
sleep 5
sysctl -p /etc/sysctl.d/99-tailscale.conf
echo "IP Forwarded Successfully"
sleep 5
NETDEV=$(ip -o route get 8.8.8.8 2>/dev/null | awk 'NR==1 {print $5}')
NETDEV=${NETDEV:-$(ip -o -4 route show to default | awk 'NR==1 {print $5}')}
if [[ -n "$NETDEV" ]] && dmesg 2>/dev/null | grep -q "UDP GRO forwarding is suboptimally configured"; then
    # Disable Generic Receive Offload (GRO) on the network interface
    ethtool -K "$NETDEV" rx-udp-gro-forwarding on rx-gro-list off 2>/dev/null || true
    ethtool -K "$NETDEV" gro off 2>/dev/null || true
    batocera-save-overlay
    echo "Fixed UDP GRO forwarding issue on $NETDEV....."
    sleep 5
fi

echo "Working on it........DONE"
sleep 2
batocera-services enable tailscale
echo "Batocera services of tailscale enabled."
sleep 5
# Start Tailscale daemon through the service
echo "Starting Tailscale"
batocera-services start tailscale
batocera-save-overlay
echo "Batocera Started Successfully."
sleep 5
echo "Check Tailscale interface and connected ip using command 'ip a'."
sleep 5
echo "Running 'ip a' command for you......."
sleep 5
ip a
echo "....."
echo ".........."
sleep 2
echo "Above you will see tailscale interface (example: 'tailscale0') below '$NETDEV' and 'tailscale ip'"
sleep 10
echo "if 'Yes' then you have successfully configured tailscale in your batocera machine."
sleep 5
echo "if 'No' then reboot your machine and run the script again."
sleep 5
echo "Go back to tailscale admin console page and click on your newaly added batocera machine and you'll find 'subnets' option waiting to be approved."
sleep 2
echo "Approve it, 'Disable Key Expiry' and you are done."
sleep 2
echo "Your Welcome....."
sleep 5
