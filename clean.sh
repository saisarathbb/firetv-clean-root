#!/usr/bin/env bash
# One-line Fire TV cleanup: debloats Fire OS, blocks OTAs, and installs CleanYourTV (or any launcher) as native default Home.
#
# Usage:
#   ./clean.sh 192.168.1.50
#   ./clean.sh 192.168.1.50 --launcher-only
#   ./clean.sh 192.168.1.50 --debloat-only
#   ./clean.sh 192.168.1.50 --build
#   ./clean.sh 192.168.1.50 --apk /path/to/ProjectivyLauncher.apk
#   ./clean.sh 192.168.1.50 --home com.spocky.projengmenu/.ui.home.MainActivity
#   TV_HOST=192.168.1.50 ./clean.sh

set -euo pipefail

# Prevent MSYS / Git-Bash on Windows from mangling remote POSIX paths (e.g. /data/local/tmp/...)
export MSYS_NO_PATHCONV=1
export MSYS2_ARG_CONV_EXCL="*"

SCRIPT_DIR=$(cd "$(dirname "$0")" && (pwd -W 2>/dev/null || pwd))
cd "$SCRIPT_DIR"

TV_HOST=""
MODE="full"
BUILD_SOURCE=0
CUSTOM_APK=""
CUSTOM_HOME=""
LAUNCHER_PKG="com.gathin.tvhome"
LAUNCHER_HOME="com.gathin.tvhome/.MainActivity"
MODEL=""
BOARD=""
FIREOS=""
API_LEVEL=28

# Parse arguments
while [ $# -gt 0 ]; do
    case "$1" in
        --launcher-only) MODE="launcher"; shift ;;
        --debloat-only)  MODE="debloat"; shift ;;
        --build)         BUILD_SOURCE=1; shift ;;
        --apk)
            [ $# -ge 2 ] || { echo "ERROR: --apk requires a file path." >&2; exit 1; }
            CUSTOM_APK="$2"; shift 2 ;;
        --home)
            [ $# -ge 2 ] || { echo "ERROR: --home requires a package or pkg/activity component." >&2; exit 1; }
            CUSTOM_HOME="$2"; shift 2 ;;
        --help|-h)
            echo "Usage: $0 <TV_IP_ADDRESS> [--launcher-only | --debloat-only | --build] [--apk <launcher.apk>] [--home <pkg[/activity]>]"
            exit 0 ;;
        *)
            if [ -z "$TV_HOST" ]; then TV_HOST="$1"; shift;
            else echo "Unknown argument: $1" >&2; exit 1; fi ;;
    esac
done

TV_HOST="${TV_HOST:-${TV_HOST_ENV:-}}"
if [ -z "$TV_HOST" ]; then
    echo "Usage: ./clean.sh <TV_IP_ADDRESS> [options]" >&2
    echo "Example: ./clean.sh 192.168.1.50" >&2
    exit 1
fi

case "$TV_HOST" in
    *:*) TARGET="$TV_HOST" ;;
    *)   TARGET="${TV_HOST}:5555" ;;
esac

echo "=========================================================="
echo " FireTV Clean Root (Mode: $MODE)"
echo " Target: $TARGET"
echo "=========================================================="

# Dedicated ADB helper function for safe parameter expansion
run_adb() {
    adb -s "$TARGET" "$@"
}

# Execute a shell command as root via GhostLock with 15s timeout (< /dev/null prevents swallowing stdin in loops)
su_exec() {
    timeout 15s adb -s "$TARGET" shell "/data/local/tmp/gl/su -c '$*'" < /dev/null
}

# 1. Connect over ADB with active network retry
check_connection() {
    echo "[1/6] Connecting to device..."
    local n=0
    local connected=0

    # For TCP/IP network devices, poll with active connect instead of a blind wait-for-device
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
        echo "ERROR: Connection timed out to $TARGET. Make sure the TV is turned ON, connected to Wi-Fi, and awake." >&2
        exit 1
    fi

    MODEL=$(timeout 5s adb -s "$TARGET" shell getprop ro.product.model 2>/dev/null | tr -d '\r')
    BOARD=$(timeout 5s adb -s "$TARGET" shell getprop ro.product.name 2>/dev/null | tr -d '\r')
    FIREOS=$(timeout 5s adb -s "$TARGET" shell getprop ro.build.version.name 2>/dev/null | tr -d '\r')
    API_LEVEL=$(timeout 5s adb -s "$TARGET" shell getprop ro.build.version.sdk 2>/dev/null | tr -d '\r' || echo 28)
    case "$API_LEVEL" in ''|*[!0-9]*) API_LEVEL=28 ;; esac
    echo "Connected: $MODEL ($BOARD) running $FIREOS (API $API_LEVEL)"
}

# 2. Check/Initialize GhostLock Root Daemon
check_root() {
    echo "[2/6] Checking root access (GhostLock)..."
    STATUS=$(timeout 5s adb -s "$TARGET" shell "/data/local/tmp/gl/su -c 'id'" 2>&1 || true)
    if ! echo "$STATUS" | grep -q "uid=0(root)"; then
        echo "Root daemon not active. Starting /data/local/tmp/gl/ghostlock_root..."
        timeout 5s adb -s "$TARGET" shell "nohup /data/local/tmp/gl/ghostlock_root > /data/local/tmp/gl/daemon.log 2>&1 &"
        sleep 2
        for _ in {1..8}; do
            STATUS=$(timeout 5s adb -s "$TARGET" shell "/data/local/tmp/gl/su -c 'id'" 2>&1 || true)
            if echo "$STATUS" | grep -q "uid=0(root)"; then break; fi
            sleep 1
        done
    fi

    if ! echo "$STATUS" | grep -q "uid=0(root)"; then
        echo "ERROR: GhostLock root daemon failed to start on $TARGET." >&2
        echo "Note: GhostLock exploit binary is not bundled in this repo." >&2
        echo "Please obtain the matching binary for your kernel from https://github.com/R0rt1z2/GhostLock or XDA," >&2
        echo "push it to /data/local/tmp/gl/ghostlock_root on the device, and chmod +x it." >&2
        exit 1
    fi
    echo "Root verified: $STATUS"
}

# 3. Debloat Telemetry, Metrics & Ads
debloat_system() {
    echo "[3/6] Debloating telemetry, analytics, and recommendation services..."
    PROFILE="profiles/sheldon_lite_fireos7.txt"
    if [ "$BOARD" = "tank" ] || [ "$API_LEVEL" -lt 24 ] || case "$FIREOS" in "Fire OS 5"*) true ;; *) false ;; esac; then
        PROFILE="profiles/tank_fireos5.txt"
    elif [ "$BOARD" = "mantis" ] || case "$FIREOS" in "Fire OS 6"*) true ;; *) false ;; esac; then
        PROFILE="profiles/mantis_4k_fireos6.txt"
    fi
    echo "Using profile: $PROFILE"

    # Critical load-bearing packages that must NEVER be touched
    WHITELIST="com.amazon.tv.settings.v2 com.amazon.tv.ime"

    if [ -f "$PROFILE" ]; then
        while IFS= read -r line || [ -n "$line" ]; do
            pkg=$(echo "$line" | sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
            [ -z "$pkg" ] && continue

            # Safety guard
            for safe in $WHITELIST; do
                if [ "$pkg" = "$safe" ]; then continue 2; fi
            done

            su_exec "pm disable-user --user 0 $pkg 2>/dev/null || pm disable $pkg 2>/dev/null || true"
        done < "$PROFILE"
        echo "Debloat profile applied."
    fi

    # Set AdGuard Private DNS (Android 9+ / API 28+)
    if [ "$API_LEVEL" -ge 28 ]; then
        echo "Setting AdGuard Private DNS (ad and tracker blocking)..."
        su_exec "settings put global private_dns_specifier dns.adguard-dns.com; settings put global private_dns_mode hostname"
    fi
}

# Resolve package name from a local APK using host tools if available
detect_local_apk_pkg() {
    local apk_path="$1"
    if command -v aapt2 >/dev/null 2>&1; then
        aapt2 dump packagename "$apk_path" 2>/dev/null | head -n 1 | tr -d '\r' || true
    elif command -v aapt >/dev/null 2>&1; then
        aapt dump badging "$apk_path" 2>/dev/null | sed -n "s/^package: name='\([^']*\)'.*/\1/p" | head -n 1 || true
    fi
}

# Resolve CATEGORY_HOME component for an installed launcher package
resolve_home_activity() {
    local pkg="$1"
    local resolved
    resolved=$(timeout 5s adb -s "$TARGET" shell "cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME $pkg" 2>/dev/null | tail -n 1 | tr -d '\r' || true)
    case "$resolved" in
        "$pkg"/*) echo "$resolved" ;;
        *) echo "" ;;
    esac
}

# 4. Custom Launcher Installation & Safe Handover
install_launcher() {
    local apk=""
    local before_pkgs=""
    local after_pkgs=""
    local detected_pkg=""

    if [ -n "$CUSTOM_APK" ]; then
        if [ ! -f "$CUSTOM_APK" ]; then
            echo "ERROR: Custom APK not found at '$CUSTOM_APK'." >&2
            exit 1
        fi
        apk="$CUSTOM_APK"
        LAUNCHER_PKG=""
        LAUNCHER_HOME=""
        echo "[4/6] Installing custom launcher from $apk..."
    elif [ -n "$CUSTOM_HOME" ]; then
        case "$CUSTOM_HOME" in
            */*)
                LAUNCHER_PKG="${CUSTOM_HOME%%/*}"
                LAUNCHER_HOME="$CUSTOM_HOME"
                ;;
            *)
                LAUNCHER_PKG="$CUSTOM_HOME"
                LAUNCHER_HOME=""
                ;;
        esac
        echo "[4/6] Binding already-installed launcher '$LAUNCHER_PKG' as native Home..."
        if ! timeout 5s adb -s "$TARGET" shell "pm path $LAUNCHER_PKG" >/dev/null 2>&1; then
            echo "ERROR: Package '$LAUNCHER_PKG' is not installed on $TARGET. Pass --apk <file> to install it." >&2
            exit 1
        fi
    else
        if [ "$API_LEVEL" -lt 26 ]; then
            echo "ERROR: CleanYourTV requires Android 8.0+ (API 26+), but this device is running $FIREOS (API $API_LEVEL)." >&2
            echo "Pass a compatible launcher (such as Leanback Launcher or Aura TV) via --apk <file.apk> or --home <pkg>." >&2
            exit 1
        fi
        echo "[4/6] Installing CleanYourTV custom launcher..."
        apk="launcher/cleanyourtv-release.apk"

        # Optional: Build from source if requested or missing
        if [ "$BUILD_SOURCE" -eq 1 ] || [ ! -f "$apk" ]; then
            if [ -d "launcher/app" ] && [ -x "launcher/gradlew" ]; then
                echo "Building CleanYourTV APK from source..."
                (cd launcher && ./gradlew assembleRelease -q)
                apk="launcher/app/build/outputs/apk/release/app-release.apk"
            elif [ ! -f "$apk" ]; then
                echo "ERROR: Launcher APK not found at $apk and source not available to build." >&2
                exit 1
            fi
        fi
    fi

    if [ -n "$apk" ]; then
        if [ -n "$CUSTOM_APK" ] && [ -z "$CUSTOM_HOME" ]; then
            detected_pkg=$(detect_local_apk_pkg "$apk")
            before_pkgs=$(timeout 5s adb -s "$TARGET" shell "pm list packages -3" 2>/dev/null | tr -d '\r' | sort || true)
        fi

        # Method 1: Push APK to staging area with timeout
        echo "Pushing $apk to device..."
        if ! timeout 30s adb -s "$TARGET" push "$apk" /data/local/tmp/custom_launcher.apk >/dev/null; then
            echo "ERROR: File push timed out over Wi-Fi." >&2
            exit 1
        fi

        # Method 2: Install APK with validation
        echo "Installing launcher package..."
        INSTALL_OUT=$(su_exec "pm install -r /data/local/tmp/custom_launcher.apk; rm -f /data/local/tmp/custom_launcher.apk")
        echo "$INSTALL_OUT"
        if ! echo "$INSTALL_OUT" | grep -q "Success"; then
            echo "ERROR: Launcher install failed; stock launcher left untouched." >&2
            exit 1
        fi

        if [ -n "$CUSTOM_HOME" ]; then
            case "$CUSTOM_HOME" in
                */*)
                    LAUNCHER_PKG="${CUSTOM_HOME%%/*}"
                    LAUNCHER_HOME="$CUSTOM_HOME"
                    ;;
                *)
                    LAUNCHER_PKG="$CUSTOM_HOME"
                    LAUNCHER_HOME=""
                    ;;
            esac
        elif [ -n "$CUSTOM_APK" ]; then
            if [ -n "$detected_pkg" ]; then
                LAUNCHER_PKG="$detected_pkg"
            else
                after_pkgs=$(timeout 5s adb -s "$TARGET" shell "pm list packages -3" 2>/dev/null | tr -d '\r' | sort || true)
                LAUNCHER_PKG=$(comm -13 <(printf '%s\n' "$before_pkgs") <(printf '%s\n' "$after_pkgs") | sed -n 's/^package://p' | head -n 1 || true)
                if [ -z "$LAUNCHER_PKG" ]; then
                    local newest_dir
                    newest_dir=$(su_exec "ls -1t /data/app 2>/dev/null | head -n 1" | tr -d '\r' || true)
                    if [ -n "$newest_dir" ]; then
                        LAUNCHER_PKG=$(timeout 5s adb -s "$TARGET" shell "pm list packages -f" 2>/dev/null | tr -d '\r' | grep "/$newest_dir/" | sed -n 's/.*=\([^=]*\)$/\1/p' | head -n 1 || true)
                    fi
                fi
            fi
            if [ -z "$LAUNCHER_PKG" ]; then
                echo "ERROR: Could not auto-detect package name for '$apk'. Re-run with --home <pkg/activity>." >&2
                exit 1
            fi
        fi
    fi

    if [ -z "$LAUNCHER_HOME" ] && [ "$API_LEVEL" -ge 24 ]; then
        LAUNCHER_HOME=$(resolve_home_activity "$LAUNCHER_PKG")
        if [ -z "$LAUNCHER_HOME" ]; then
            echo "ERROR: Package '$LAUNCHER_PKG' does not expose a CATEGORY_HOME activity. Re-run with --home <pkg/activity>." >&2
            exit 1
        fi
    fi

    # Method 3: Grant permissions and compile AOT
    echo "Optimizing launcher ($LAUNCHER_PKG)..."
    if [ "$LAUNCHER_PKG" = "com.gathin.tvhome" ]; then
        su_exec "pm grant com.gathin.tvhome android.permission.ACCESS_FINE_LOCATION 2>/dev/null || true"
    fi
    if [ "$API_LEVEL" -ge 24 ]; then
        su_exec "cmd package compile -m speed -f $LAUNCHER_PKG 2>/dev/null || true"
    fi

    # Method 4: Test launch the activity BEFORE touching stock launcher
    if [ -n "$LAUNCHER_HOME" ]; then
        echo "Testing launcher startup ($LAUNCHER_HOME)..."
        START_OUT=$(timeout 10s adb -s "$TARGET" shell "am start -W -n $LAUNCHER_HOME" 2>&1 || true)
        echo "$START_OUT"
        if echo "$START_OUT" | grep -qi "Error"; then
            echo "ERROR: Launcher activity '$LAUNCHER_HOME' failed to start; stock launcher left enabled." >&2
            exit 1
        fi
    fi

    # Method 5: Disable stock Amazon launcher & Method 6/7: Bind/verify HOME
    if [ "$API_LEVEL" -lt 24 ]; then
        echo "Fire OS 5 (API $API_LEVEL): disabling stock HomeActivity_vNext only (preserving Settings)..."
        su_exec "pm disable com.amazon.tv.launcher/.ui.HomeActivity_vNext 2>/dev/null || true"
        su_exec "pm disable com.amazon.firehomestarter 2>/dev/null || true"
        echo "Press Home on your remote and select '$LAUNCHER_PKG' -> Always if prompted."
    else
        echo "Disabling stock Amazon launcher and setup wrappers..."
        su_exec "pm disable-user --user 0 com.amazon.tv.launcher 2>/dev/null || pm disable com.amazon.tv.launcher"
        su_exec "pm disable-user --user 0 com.amazon.tv.oobe 2>/dev/null || pm disable com.amazon.tv.oobe || true"
        su_exec "pm disable-user --user 0 com.amazon.firehomestarter 2>/dev/null || pm disable com.amazon.firehomestarter || true"

        echo "Setting $LAUNCHER_HOME as default Home activity..."
        su_exec "cmd package set-home-activity --user 0 $LAUNCHER_HOME"

        HOME_NOW=$(timeout 5s adb -s "$TARGET" shell "cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME" | tail -n 1 | tr -d '\r')
        case "$HOME_NOW" in
            "$LAUNCHER_PKG"/*)
                echo "Home successfully resolved to: $HOME_NOW"
                ;;
            *)
                echo "WARNING: Home resolved to '$HOME_NOW' instead of $LAUNCHER_PKG. Rolling back..." >&2
                su_exec "pm enable --user 0 com.amazon.tv.launcher 2>/dev/null || true"
                exit 1
                ;;
        esac
    fi

    # Method 8: Optional key accessibility services (CleanYourTV only)
    if [ "$LAUNCHER_PKG" = "com.gathin.tvhome" ] && [ "${HOME_KEY_SERVICE:-0}" = 1 ]; then
        echo "Enabling HomeKeyService for remotes sending KEYCODE_ALL_APPS..."
        su_exec "settings put secure enabled_accessibility_services com.gathin.tvhome/.HomeKeyService; settings put secure accessibility_enabled 1"
    fi
}

# 5. Block Amazon OTA Updates
block_ota() {
    echo "[5/6] Neutralizing OTA updaters..."
    OTA_PKGS="com.amazon.device.software.ota com.amazon.device.software.ota.override com.amazon.tv.forcedotaupdater.v2"
    for ota in $OTA_PKGS; do
        su_exec "pm disable-user --user 0 $ota 2>/dev/null || pm disable $ota 2>/dev/null || true"
        su_exec "pm clear $ota 2>/dev/null || true"
    done
}

# 6. Launch and Bring Launcher to Front
launch_home() {
    echo "[6/6] Bringing $LAUNCHER_PKG to front..."
    if [ -n "$LAUNCHER_HOME" ]; then
        timeout 5s adb -s "$TARGET" shell "am start -n $LAUNCHER_HOME >/dev/null 2>&1 || true"
    fi
    timeout 5s adb -s "$TARGET" shell "input keyevent 3"
}

# Execution Pipeline
check_connection
check_root

if [ "$MODE" = "full" ] || [ "$MODE" = "debloat" ]; then
    debloat_system
fi

if [ "$MODE" = "full" ] || [ "$MODE" = "launcher" ]; then
    install_launcher
fi

if [ "$MODE" = "full" ]; then
    block_ota
    launch_home
fi

echo ""
echo "=========================================================="
echo " Finished! $LAUNCHER_PKG is now the native Home launcher."
echo " Press Home on your Fire TV remote to verify."
echo "=========================================================="
