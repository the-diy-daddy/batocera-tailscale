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
if [[ -z "$TAILSCALE_DIR" || "$TAILSCALE_DIR" == "." || "$TAILSCALE_DIR" == ".." || "$TAILSCALE_DIR" == -* ]]; then
    echo "Error: Unexpected archive layout in Tailscale download." >&2
    exit 1
fi
tar -xf "tailscale_latest_${arch}.tgz" || exit 1

if [[ ! -f "$TAILSCALE_DIR/tailscale" || ! -f "$TAILSCALE_DIR/tailscaled" ]]; then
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

LOGIN_SERVER_FILE="/userdata/tailscale/login_server"
SERVICE_FILE="/userdata/system/services/tailscale"
if [[ -s "$LOGIN_SERVER_FILE" && -f "$SERVICE_FILE" ]] && ! grep -Eq '^[[:space:]]*[^#[:space:]].*--login-server' "$SERVICE_FILE"; then
    echo "Warning: $LOGIN_SERVER_FILE exists, but $SERVICE_FILE does not pass --login-server to 'tailscale up'." >&2
    echo "         Update the service file (or re-run an installer) if Tailscale fails to start." >&2
fi

batocera-services start tailscale
start_status=$?
if [[ $start_status -ne 0 ]]; then
    echo "Warning: Tailscale was updated, but the Tailscale service failed to start (exit $start_status)." >&2
    echo "Check /userdata/tailscale/tailscaled.log and /userdata/system/services/tailscale." >&2
fi
echo "Tailscale updated to $TAILSCALE_DIR."
/userdata/tailscale/tailscale version
if [[ $start_status -ne 0 ]]; then
    exit "$start_status"
fi
