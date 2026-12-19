#!/bin/bash

# Updates the Tailscale binaries installed in /userdata/tailscale to the latest
# stable version while keeping the existing state, configuration and service intact.

echo "......"
sleep 1
echo "............."
sleep 1

if [[ ! -f /userdata/tailscale/tailscaled || ! -f /userdata/tailscale/tailscale ]]; then
    echo "Error: Tailscale is not installed in /userdata/tailscale. Run an install script first." >&2
    exit 1
fi

arch=""
if [[ "$(uname -m)" == "x86_64" ]]; then
        arch="386"
fi
if [[ "$(uname -m)" == "aarch64" ]]; then
        arch="arm64"
fi
if [[ "$(uname -m)" == "aarch32" ]]; then
        arch="arm"
fi
if [[ "$(uname -m)" == "amd64" ]]; then
        arch="amd64"
fi
if [[ "$(uname -m)" == "riscv64" ]]; then
        arch="riscv64"
fi
if [[ "$(uname -m)" == "x86" ]]; then
        arch="386"
fi
if [[ "$(uname -m)" == "armv7l" ]]; then
        arch="arm"
fi

if [[ -z "$arch" ]]; then
    echo "Error: Unsupported architecture: $(uname -m)" >&2
    exit 1
fi

echo "Updating Tailscale for $arch to the latest stable version........"
sleep 2

TMP_DIR="/userdata/temp-tailscale-update"
rm -rf "$TMP_DIR"
mkdir -p "$TMP_DIR"
trap 'rm -rf "$TMP_DIR"' EXIT
cd "$TMP_DIR" || exit 1

if ! wget -q "https://pkgs.tailscale.com/stable/tailscale_latest_${arch}.tgz"; then
    echo "Error: Failed to download the latest Tailscale release." >&2
    exit 1
fi

if ! tar -tzf "tailscale_latest_${arch}.tgz" > /dev/null 2>&1; then
    echo "Error: Downloaded Tailscale archive is invalid." >&2
    exit 1
fi

TAILSCALE_DIR=$(tar -tzf "tailscale_latest_${arch}.tgz" | head -n1 | cut -d/ -f1)
tar -xf "tailscale_latest_${arch}.tgz" || exit 1

if [[ -z "$TAILSCALE_DIR" || ! -f "$TAILSCALE_DIR/tailscale" || ! -f "$TAILSCALE_DIR/tailscaled" ]]; then
    echo "Error: Tailscale binaries not found in the downloaded archive." >&2
    exit 1
fi

echo "Installing $TAILSCALE_DIR........"
batocera-services stop tailscale || true
pkill -x tailscaled 2>/dev/null || true
sleep 2

cp "$TAILSCALE_DIR/tailscale" /userdata/tailscale/tailscale.new || exit 1
cp "$TAILSCALE_DIR/tailscaled" /userdata/tailscale/tailscaled.new || exit 1
chmod +x /userdata/tailscale/tailscale.new /userdata/tailscale/tailscaled.new
mv -f /userdata/tailscale/tailscale.new /userdata/tailscale/tailscale
mv -f /userdata/tailscale/tailscaled.new /userdata/tailscale/tailscaled

if [[ -d "$TAILSCALE_DIR/systemd" ]]; then
    rm -rf /userdata/tailscale/systemd
    cp -r "$TAILSCALE_DIR/systemd" /userdata/tailscale/systemd
fi

batocera-services start tailscale || true
echo "Tailscale updated to $TAILSCALE_DIR."
/userdata/tailscale/tailscale version
