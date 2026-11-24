#!/usr/bin/env bash
#
# Fast deploys to the Control Hub over its Wi-Fi. See DEPLOYING.md.
#
#   scripts/deploy.sh hot     Hot-reload only the TeamCode classes with Sloth (a few
#                             seconds; the Robot Controller app keeps running). Default.
#   scripts/deploy.sh full    Build the trimmed APK for the hub's CPU, install it,
#                             restart the Robot Controller app, and check it stays up.
#   scripts/deploy.sh doctor  Check the Wi-Fi link to the hub and measure its speed.
#   scripts/deploy.sh prep    While on the internet: fill Gradle's cache so builds work
#                             on the hub's Wi-Fi, which has no internet.
#   scripts/deploy.sh logs    Stream the robot's log (Ctrl-C to stop).
#
# Use `full` the first time, and again after changing anything outside
# org.firstinspires.ftc.teamcode: Gradle files, dependencies, FtcRobotController, or
# TeamCode resources/assets. Use `hot` for everything else.
#
# Builds run with --offline. The hub is reached at ROBOT_ADDR (default
# 192.168.43.1:5555); set ANDROID_SERIAL to pick a different attached device.
# Each run's output is saved to build/deploy/last-run.log, and a one-line summary
# with timings is appended to build/deploy/history.log.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROBOT_ADDR="${ROBOT_ADDR:-192.168.43.1:5555}"
RC_PACKAGE="com.qualcomm.ftcrobotcontroller"
RC_ACTIVITY="org.firstinspires.ftc.robotcontroller.internal.PermissionValidatorWrapper"
APK_DIR="$ROOT/TeamCode/build/outputs/apk/debug"
LOG_DIR="$ROOT/build/deploy"
MODE="${1:-hot}"

cd "$ROOT"

# Prefer the adb from the SDK this project builds against, like Gradle and Sloth do.
ADB="adb"
sdk_dir="$(sed -n 's/^sdk\.dir=//p' local.properties 2>/dev/null || true)"
if [[ -n "$sdk_dir" && -x "$sdk_dir/platform-tools/adb" ]]; then
    ADB="$sdk_dir/platform-tools/adb"
fi

start=$SECONDS
SERIAL=""
step() { printf '\n==> [%ss] %s\n' "$((SECONDS - start))" "$*"; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

record_run() {
    local rc=$?
    printf '%s  %-6s  %-22s  %4ss  %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$MODE" \
        "${SERIAL:--}" "$((SECONDS - start))" "$([[ $rc == 0 ]] && echo ok || echo "FAILED ($rc)")" \
        >> "$LOG_DIR/history.log"
}

gradle_offline() {
    if ! ./gradlew --offline "$@"; then
        die "The build failed. If it says a dependency has 'No cached version' for offline
mode, join a network with internet and run: scripts/deploy.sh prep"
    fi
}

# --- Connecting -------------------------------------------------------------------

device_state() {
    "$ADB" devices | awk -v s="$1" 'NR > 1 && $1 == s { print $2 }'
}

attached_serials() {
    "$ADB" devices | awk 'NR > 1 && $2 == "device" { print $1 }'
}

mac_ips() {
    ifconfig | awk '/inet / && $2 != "127.0.0.1" { print $2 }'
}

hub_reachable() {
    nc -z -G 3 "${ROBOT_ADDR%:*}" "${ROBOT_ADDR##*:}" >/dev/null 2>&1
}

# (Re)connects adb to the hub over Wi-Fi. A dropped Wi-Fi link leaves a stale
# "offline" entry that a plain `adb connect` won't replace, so disconnect first.
connect_robot() {
    local attempt
    for attempt in 1 2 3; do
        if ! hub_reachable; then
            echo "Can't reach the hub at $ROBOT_ADDR (attempt $attempt/3)." >&2
            sleep 2
            continue
        fi
        "$ADB" disconnect "$ROBOT_ADDR" >/dev/null 2>&1 || true
        "$ADB" connect "$ROBOT_ADDR" >/dev/null 2>&1 || true
        for _ in 1 2 3 4 5; do
            [[ "$(device_state "$ROBOT_ADDR")" == device ]] && return 0
            sleep 1
        done
    done
    die "No connection to the hub. This Mac's addresses: $(mac_ips | tr '\n' ' ')
Join the hub's Wi-Fi network (<team#>-RC); you should get a 192.168.43.x address.
Then run: scripts/deploy.sh doctor"
}

# Picks the device to deploy to and exports it as ANDROID_SERIAL, which adb and
# Sloth's Gradle tasks both honor.
ensure_device() {
    if [[ -n "${ANDROID_SERIAL:-}" ]]; then
        SERIAL="$ANDROID_SERIAL"
        if [[ "$(device_state "$SERIAL")" != device ]]; then
            if [[ "$SERIAL" == *:* ]]; then
                ROBOT_ADDR="$SERIAL" connect_robot
            else
                die "Device $SERIAL is not attached."
            fi
        fi
        return
    fi

    local serials
    serials="$(attached_serials)"
    if [[ -z "$serials" ]]; then
        step "Connecting to the hub at $ROBOT_ADDR"
        connect_robot
        serials="$ROBOT_ADDR"
    fi
    if [[ "$serials" == *$'\n'* ]]; then
        printf 'Several devices are attached:\n%s\n' "$serials" >&2
        die "Pick one with ANDROID_SERIAL=<serial> $0 $MODE"
    fi
    SERIAL="$serials"
    export ANDROID_SERIAL="$SERIAL"
}

# Restores the connection after a mid-deploy Wi-Fi drop.
reconnect() {
    [[ "$SERIAL" == *:* ]] || return 0
    step "Reconnecting to $SERIAL"
    ROBOT_ADDR="$SERIAL" connect_robot
}

# --- Checks on the robot ----------------------------------------------------------

rc_pid() {
    "$ADB" shell pidof "$RC_PACKAGE" 2>/dev/null | tr -d '\r' || true
}

# Waits for the Robot Controller app to start and then stay up for a few seconds;
# a crash in startup code (static initializers, OpMode registration) shows up as
# a FATAL EXCEPTION in the crash buffer and, on the hub, an OS restart with a new pid.
rc_stays_up() {
    local pid=""
    for _ in $(seq 1 20); do
        pid="$(rc_pid)"
        [[ -n "$pid" ]] && break
        sleep 1
    done
    [[ -n "$pid" ]] || return 1
    sleep 6
    [[ "$(rc_pid)" == "$pid" ]] || return 1
    ! "$ADB" logcat -b crash -d 2>/dev/null | grep -q "Process: $RC_PACKAGE"
}

restart_rc() {
    "$ADB" logcat -b crash -c 2>/dev/null || true
    "$ADB" shell am force-stop "$RC_PACKAGE"
    "$ADB" shell am start -n "$RC_PACKAGE/$RC_ACTIVITY" >/dev/null
}

# A plain streamed install. Delta installs don't work on the hub's Android 7.1
# (API 25): `android install`'s device agent needs API 26 classes and crashes, and
# `adb install --fastdeploy` refuses the device. Both fall back to sending the whole
# APK anyway, so the remaining lever is APK size (see TeamCode/build.gradle).
# -g grants runtime permissions, which the headless hub can't prompt for.
install_apk() {
    local out
    if out="$("$ADB" install -r -g "$1" 2>&1)"; then
        echo "$out" | tail -1
        return 0
    fi
    echo "$out"
    if [[ "$out" == *INSTALL_FAILED_UPDATE_INCOMPATIBLE* ]]; then
        die "The hub's Robot Controller app is signed with a different key (it was
probably installed by the REV Hardware Client). Replace it once with:
    $ADB uninstall $RC_PACKAGE
    scripts/deploy.sh full
Robot configurations live in /sdcard/FIRST and survive this. Afterwards every
team laptop builds with the SDK's shared debug key, so this won't recur."
    fi
    if [[ "$out" == *INSTALL_FAILED* ]]; then
        die "The hub rejected the APK (see the message above)."
    fi
    return 1
}

# --- Modes ------------------------------------------------------------------------

deploy_hot() {
    ensure_device
    local since
    since="$("$ADB" shell date '+%m-%d %H:%M:%S.000' | tr -d '\r')"

    step "Hot-reloading TeamCode on $SERIAL with Sloth"
    gradle_offline :TeamCode:deploySloth

    # Sloth applies an upload once the robot is on its default (idle) OpMode.
    local log=""
    for _ in 1 2 3 4; do
        log="$("$ADB" logcat -d -T "$since" -s SlothTeamCodeLoader:V 2>/dev/null || true)"
        [[ "$log" == *"Processed TeamCode Load"* ]] && break
        sleep 1
    done
    if [[ "$log" == *"Processed TeamCode Load"* ]]; then
        step "Sloth loaded the new TeamCode; the OpMode list is updated"
    else
        step "Uploaded. Sloth will load it once no OpMode is running (press Stop on the Driver Station)"
    fi
}

deploy_full() {
    ensure_device

    local abi apk good
    abi="$("$ADB" shell getprop ro.product.cpu.abi | tr -d '\r')"
    case "$abi" in
        arm64-v8a | armeabi-v7a) ;;
        *) die "Unsupported device ABI '$abi'." ;;
    esac
    apk="$APK_DIR/TeamCode-$abi-debug.apk"
    good="$LOG_DIR/last-good-$abi.apk"

    # removeSlothRemote deletes any hot-reloaded TeamCode jar on the hub; left in
    # place, Sloth would load it over the freshly installed classes.
    step "Building $abi APK"
    gradle_offline :TeamCode:assembleDebug :TeamCode:removeSlothRemote

    step "Installing $(du -h "$apk" | cut -f1 | tr -d ' ') APK on $SERIAL"
    if ! install_apk "$apk"; then
        reconnect
        step "Retrying the install"
        install_apk "$apk" || die "The install failed twice. Run scripts/deploy.sh doctor."
    fi

    step "Restarting the Robot Controller app and checking it stays up"
    restart_rc
    if rc_stays_up; then
        cp "$apk" "$good"
        step "Robot Controller is running"
        return
    fi

    echo "The Robot Controller app crashed after the install:" >&2
    "$ADB" logcat -b crash -d 2>/dev/null | head -40 >&2 || true
    if [[ -f "$good" ]]; then
        step "Rolling back to the last APK that ran ($(date -r "$good" '+%b %d %H:%M'))"
        install_apk "$good"
        restart_rc
        rc_stays_up && echo "Rollback worked; the robot runs the previous build." >&2
    fi
    die "The new build crashes on startup. The stack trace above shows where."
}

doctor() {
    step "This Mac's network addresses"
    mac_ips
    if ! mac_ips | grep -q '^192\.168\.43\.'; then
        echo "No 192.168.43.x address: this Mac doesn't look joined to the hub's Wi-Fi."
    fi

    [[ "${ANDROID_SERIAL:-}" == *:* ]] && ROBOT_ADDR="$ANDROID_SERIAL"
    step "Hub reachability at $ROBOT_ADDR"
    if hub_reachable; then echo "ADB port is open."; else echo "ADB port is NOT reachable."; fi

    ensure_device
    step "Robot ($SERIAL)"
    # shellcheck disable=SC2016  # expands on the robot
    "$ADB" shell 'printf "model        %s\nandroid      %s (API %s)\nabi          %s\n" \
        "$(getprop ro.product.model)" "$(getprop ro.build.version.release)" \
        "$(getprop ro.build.version.sdk)" "$(getprop ro.product.cpu.abi)"' | tr -d '\r'
    "$ADB" shell getprop | tr -d '\r' | grep -i -E 'controlhub|revrobotics|ftc' | head -8 || true
    "$ADB" shell dumpsys package "$RC_PACKAGE" | tr -d '\r' \
        | grep -m1 versionName | sed 's/^ */RC app       /' || echo "RC app       not installed"

    step "Measuring transfer speed (8 MB test file)"
    local tmp rate
    tmp="$(mktemp)"
    head -c 8388608 /dev/urandom > "$tmp"
    rate="$("$ADB" push "$tmp" /data/local/tmp/deploy-speed-test 2>&1 | tail -1)"
    "$ADB" shell rm -f /data/local/tmp/deploy-speed-test
    rm -f "$tmp"
    echo "$rate"
    local mbps apk
    mbps="$(echo "$rate" | sed -n 's/.* \([0-9.]*\) MB\/s.*/\1/p')"
    apk="$APK_DIR/TeamCode-$("$ADB" shell getprop ro.product.cpu.abi | tr -d '\r')-debug.apk"
    if [[ -n "$mbps" && -f "$apk" ]]; then
        awk -v size="$(stat -f%z "$apk")" -v r="$mbps" \
            'BEGIN { printf "A full install sends %.0f MB: about %.0f s of transfer at this speed.\n", size / 1048576, size / 1048576 / r }'
    fi
}

prep() {
    step "Downloading and caching everything the build needs"
    ./gradlew :TeamCode:assembleDebug :TeamCode:tasks --quiet >/dev/null
    step "Checking that an offline build works"
    gradle_offline :TeamCode:assembleDebug --quiet
    step "Ready: deploys will work on the hub's Wi-Fi without internet"
}

mkdir -p "$LOG_DIR"
case "$MODE" in
    logs)
        ensure_device
        exec "$ADB" logcat -v time RobotCore:V SlothTeamCodeLoader:V AndroidRuntime:E System.err:W '*:S'
        ;;
    hot | full | doctor | prep) ;;
    *) sed -n '3,13p' "$0" >&2; exit 2 ;;
esac

exec > >(tee "$LOG_DIR/last-run.log") 2>&1
trap record_run EXIT

case "$MODE" in
    hot) deploy_hot ;;
    full) deploy_full ;;
    doctor) doctor ;;
    prep) prep ;;
esac

step "Done"
