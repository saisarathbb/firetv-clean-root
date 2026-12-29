#!/usr/bin/env bash
# One-line Fire TV original state restoration.
# Re-enables the stock Amazon launcher, OOBE, and debloated services.
# NOTE: This does NOT wipe data or factory reset the device. All apps and user logins remain intact.
#
# Usage:
#   ./restore.sh 192.168.1.50
#   or: TV_HOST=192.168.1.50 ./restore.sh

set -euo pipefail

# Prevent MSYS / Git-Bash on Windows from mangling remote POSIX paths (e.g. /data/local/tmp/...)
export MSYS_NO_PATHCONV=1
export MSYS2_ARG_CONV_EXCL="*"

SCRIPT_DIR=$(cd "$(dirname "$0")" && (pwd -W 2>/dev/null || pwd))
cd "$SCRIPT_DIR"

TV_HOST="${1:-${TV_HOST:-}}"
if [ -z "$TV_HOST" ]; then
    echo "Usage: ./restore.sh <TV_IP_ADDRESS>" >&2
    exit 1
fi

case "$TV_HOST" in
    *:*) TARGET="$TV_HOST" ;;
    *)   TARGET="${TV_HOST}:5555" ;;
esac

echo "=========================================================="
echo " Restoring Fire TV to Original State"
echo " (Does NOT factory reset; preserves all app data)"
echo " Target: $TARGET"
echo "=========================================================="

su_exec() {
    timeout 15s adb -s "$TARGET" shell "/data/local/tmp/gl/su -c '$*'" < /dev/null
}

echo "Connecting to device..."
connected=0
n=0
while [ "$n" -lt 15 ]; do
    timeout 5s adb connect "$TARGET" >/dev/null 2>&1 || true
    if timeout 3s adb -s "$TARGET" get-state 2>/dev/null | grep -q "device"; then
        connected=1
        break
    fi
    n=$((n + 1))
    sleep 2
done

if [ "$connected" -ne 1 ]; then
    echo "ERROR: Connection timed out. Make sure the TV is turned ON and awake." >&2
    exit 1
fi

BOARD=$(timeout 5s adb -s "$TARGET" shell getprop ro.product.name 2>/dev/null | tr -d '\r' || true)
FIREOS=$(timeout 5s adb -s "$TARGET" shell getprop ro.build.version.name 2>/dev/null | tr -d '\r' || true)
API_LEVEL=$(timeout 5s adb -s "$TARGET" shell getprop ro.build.version.sdk 2>/dev/null | tr -d '\r' || echo 28)
case "$API_LEVEL" in ''|*[!0-9]*) API_LEVEL=28 ;; esac

echo "[1/4] Re-enabling stock Amazon launcher..."
su_exec "pm enable --user 0 com.amazon.tv.launcher 2>/dev/null || pm enable com.amazon.tv.launcher 2>/dev/null || true"
su_exec "pm enable com.amazon.tv.launcher/.ui.HomeActivity_vNext 2>/dev/null || true"
su_exec "pm enable --user 0 com.amazon.tv.oobe 2>/dev/null || pm enable com.amazon.tv.oobe || true"
su_exec "pm enable --user 0 com.amazon.firehomestarter 2>/dev/null || pm enable com.amazon.firehomestarter || true"

echo "[2/4] Resetting default HOME to stock launcher..."
if [ "$API_LEVEL" -ge 24 ]; then
    STOCK_ACT=$(timeout 5s adb -s "$TARGET" shell "cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME com.amazon.tv.launcher" | tail -n 1 | tr -d '\r' || true)
    if [ -n "$STOCK_ACT" ]; then
        su_exec "cmd package set-home-activity --user 0 $STOCK_ACT"
    fi
else
    echo "Fire OS 5 (API $API_LEVEL): HomeActivity_vNext re-enabled."
fi

echo "[3/4] Re-enabling debloated packages..."
PROFILE="profiles/sheldon_lite_fireos7.txt"
if [ "$BOARD" = "tank" ] || [ "$API_LEVEL" -lt 24 ] || case "$FIREOS" in "Fire OS 5"*) true ;; *) false ;; esac; then
    PROFILE="profiles/tank_fireos5.txt"
elif [ "$BOARD" = "mantis" ] || case "$FIREOS" in "Fire OS 6"*) true ;; *) false ;; esac; then
    PROFILE="profiles/mantis_4k_fireos6.txt"
fi
if [ -f "$PROFILE" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
        pkg=$(echo "$line" | sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
        [ -z "$pkg" ] && continue
        su_exec "pm enable --user 0 $pkg 2>/dev/null || pm enable $pkg 2>/dev/null || true"
    done < "$PROFILE"
fi

echo "[4/4] Resetting Private DNS to opportunistic..."
if [ "$API_LEVEL" -ge 28 ]; then
    su_exec "settings put global private_dns_mode opportunistic"
fi

timeout 5s adb -s "$TARGET" shell "input keyevent 3"
echo "Original Amazon launcher and services restored."
