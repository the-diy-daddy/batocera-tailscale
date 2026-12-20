#!/bin/bash

if [[ -f /userdata/system/custom.sh ]]; then
    BACKUP="/userdata/system/custom.sh.bak.$(date +%Y%m%d-%H%M%S)"
    cp -a /userdata/system/custom.sh "$BACKUP"
    echo "Existing /userdata/system/custom.sh backed up to $BACKUP"
fi

mkdir -p /userdata/system
cat << 'EOF' > /userdata/system/custom.sh
#!/bin/bash

case "$1" in
    start)
        if [[ -f /userdata/system/services/tailscale ]] && ! pgrep -x tailscaled > /dev/null 2>&1; then
            batocera-services start tailscale
        fi

        # Shutdown logic: Loop to check time
        (
            while true; do
                current_time=$(date +%H:%M)  # Get current time HH:MM

                if [[ "$current_time" == "20:00" ]]; then
                    echo "Scheduled shutdown at $current_time"
                    shutdown -h now
                    exit 0
                fi

                # Sleep until the start of the next minute to avoid missing the target time
                sleep $((60 - 10#$(date +%S)))
            done
        ) &
        ;;
    stop)
        ;;
esac

EOF

chmod +x /userdata/system/custom.sh

if [[ "$1" == "--reboot" ]]; then
    reboot
else
    echo "Scheduled shutdown installed. Reboot to activate it."
fi
