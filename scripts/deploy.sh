#!/usr/bin/env bash
#
# Fast deploys to the Control Hub.
#
#   scripts/deploy.sh hot    Hot-reload only the TeamCode classes with Sloth (a few
#                            seconds; the Robot Controller app keeps running). Default.
#   scripts/deploy.sh full   Build the trimmed APK for the hub's CPU, install it with
#                            a delta install, and restart the Robot Controller app.
#
# Use `full` the first time, and again after changing anything outside
# org.firstinspires.ftc.teamcode: Gradle files, dependencies, FtcRobotController, or
# TeamCode resources/assets. Use `hot` for everything else.
#
# If no device is attached the script runs `adb connect` to the hub's Wi-Fi address
# (override with ROBOT_ADDR=ip:port) and leaves the connection up, so later deploys
# skip reconnecting.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROBOT_ADDR="${ROBOT_ADDR:-192.168.43.1:5555}"
RC_PACKAGE="com.qualcomm.ftcrobotcontroller"
RC_ACTIVITY="org.firstinspires.ftc.robotcontroller.internal.PermissionValidatorWrapper"
APK_DIR="$ROOT/TeamCode/build/outputs/apk/debug"

cd "$ROOT"

# Prefer the adb from the SDK this project builds against, like Gradle and Sloth do.
ADB="adb"
sdk_dir="$(sed -n 's/^sdk\.dir=//p' local.properties 2>/dev/null || true)"
if [[ -n "$sdk_dir" && -x "$sdk_dir/platform-tools/adb" ]]; then
    ADB="$sdk_dir/platform-tools/adb"
fi

start=$SECONDS
step() { printf '\n==> [%ss] %s\n' "$((SECONDS - start))" "$*"; }

device_serial() {
    "$ADB" devices | awk 'NR > 1 && $2 == "device" { print $1; exit }'
}

ensure_device() {
    SERIAL="$(device_serial)"
    if [[ -z "$SERIAL" ]]; then
        step "No device attached; connecting to $ROBOT_ADDR"
        "$ADB" connect "$ROBOT_ADDR" >/dev/null || true
        SERIAL="$(device_serial)"
    fi
    if [[ -z "$SERIAL" ]]; then
        echo "No robot found. Join the Control Hub's Wi-Fi or plug in USB, then retry." >&2
        exit 1
    fi
    export ANDROID_SERIAL="$SERIAL"
}

deploy_hot() {
    ensure_device
    step "Hot-reloading TeamCode on $SERIAL with Sloth"
    ./gradlew :TeamCode:deploySloth
}

deploy_full() {
    ensure_device

    local abi apk
    abi="$("$ADB" shell getprop ro.product.cpu.abi | tr -d '\r')"
    case "$abi" in
        arm64-v8a | armeabi-v7a) ;;
        *) echo "Unsupported device ABI '$abi'." >&2; exit 1 ;;
    esac
    apk="$APK_DIR/TeamCode-$abi-debug.apk"

    # removeSlothRemote deletes any hot-reloaded TeamCode jar on the hub; left in
    # place, Sloth would load it over the freshly installed classes.
    step "Building $abi APK"
    ./gradlew :TeamCode:assembleDebug :TeamCode:removeSlothRemote

    step "Installing $(du -h "$apk" | cut -f1 | tr -d ' ') APK on $SERIAL"
    # `android install` (Android CLI) sends only the bytes that changed since the
    # last install. Fall back to a plain install if the CLI is missing or its delta
    # installer doesn't work on the hub's Android version.
    if ! { command -v android >/dev/null &&
           android install --device="$SERIAL" --apks="$apk"; }; then
        step "Delta install unavailable; falling back to adb install"
        "$ADB" install -r "$apk"
    fi

    step "Restarting the Robot Controller app"
    "$ADB" shell am force-stop "$RC_PACKAGE"
    "$ADB" shell am start -n "$RC_PACKAGE/$RC_ACTIVITY" >/dev/null
}

case "${1:-hot}" in
    hot) deploy_hot ;;
    full) deploy_full ;;
    *) sed -n '3,9p' "$0" >&2; exit 2 ;;
esac

step "Done"
