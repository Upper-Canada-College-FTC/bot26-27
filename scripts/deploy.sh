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
#
# Every connection attempt is logged in detail to build/deploy/connect-debug.log (and
# shown on screen), so a failed connection on the hub's Wi-Fi can be diagnosed later.

CONNECT_LOG="$LOG_DIR/connect-debug.log"
ADB_SERVER_LOG="${TMPDIR:-/tmp}/adb.$(id -u).log"
PROBE_RESULT=""

now_ms() { perl -MTime::HiRes=time -e 'printf "%d", time * 1000'; }

clog() {
    printf '    [%s] %s\n' "$(date '+%H:%M:%S')" "$*" | tee -a "$CONNECT_LOG"
}

# Logs stdin as indented lines under the previous clog line.
clog_lines() {
    sed 's/^/        | /' | tee -a "$CONNECT_LOG"
}

# Runs adb with a time limit. A wedged ADB server otherwise makes adb hang forever
# with no output. perl's alarm survives exec, and macOS has no `timeout`.
adb_t() {
    local secs="$1"
    shift
    perl -e 'alarm shift; exec @ARGV or exit 127' "$secs" "$ADB" "$@"
}

# Runs an adb command with a time limit and logs its output, exit code and duration.
adb_logged() {
    local secs="$1" t0 out rc
    shift
    t0="$(now_ms)"
    out="$(adb_t "$secs" "$@" 2>&1)" && rc=0 || rc=$?
    clog "adb $* -> exit $rc after $(($(now_ms) - t0)) ms$([[ $rc == 142 ]] && echo ", killed at the ${secs}s limit")"
    [[ -z "$out" ]] || printf '%s\n' "$out" | tr -d '\r' | clog_lines
    return "$rc"
}

device_state() {
    adb_t 10 devices | awk -v s="$1" 'NR > 1 && $1 == s { print $2 }'
}

attached_serials() {
    adb_t 10 devices | awk 'NR > 1 && $2 == "device" { print $1 }'
}

mac_ips() {
    ifconfig | awk '/inet / && $2 != "127.0.0.1" { print $2 }'
}

hub_reachable() {
    nc -z -G 3 "${ROBOT_ADDR%:*}" "${ROBOT_ADDR##*:}" >/dev/null 2>&1
}

# Talks ADB's wire protocol to the hub directly, bypassing this Mac's ADB server: sends
# the CNXN hello packet and reports what comes back. A healthy hub replies CNXN within
# milliseconds. This separates "the hub's adbd isn't answering" from "this Mac's ADB
# server is stuck", which look identical in `adb devices` (both show "offline").
adb_probe() {
    perl -MIO::Socket::INET -MIO::Select -e '
        my ($host, $port, $wait) = @ARGV;
        $SIG{ALRM} = sub { print "TCP connect timed out after ${wait}s\n"; exit 2 };
        alarm $wait;
        my $s = IO::Socket::INET->new(PeerAddr => $host, PeerPort => $port)
            or do { print "TCP connect failed: $!\n"; exit 2 };
        alarm 0;
        my $data = "host::\0";
        my $sum = 0;
        $sum += $_ for unpack "C*", $data;
        my $cnxn = 0x4e584e43;
        $SIG{PIPE} = "IGNORE";
        defined syswrite $s, pack("V6", $cnxn, 0x01000000, 4096, length $data, $sum, $cnxn ^ 0xffffffff) . $data
            or do { print "TCP connected, but sending failed: $!\n"; exit 2 };
        my $sel = IO::Select->new($s);
        my $head = "";
        while (length $head < 24) {
            $sel->can_read($wait) or do { print "TCP connected, but no ADB reply within ${wait}s\n"; exit 3 };
            sysread $s, $head, 24 - length $head, length $head
                or do { print "TCP connected, but the hub closed it without an ADB reply\n"; exit 4 };
        }
        my (undef, $arg0, $arg1, $len) = unpack "V4", $head;
        my $body = "";
        while (length $body < $len && $sel->can_read($wait)) {
            sysread $s, $body, $len - length $body, length $body or last;
        }
        $body =~ s/[^\x20-\x7e]/./g;
        printf "replied %s (version 0x%08x, maxdata %d) %s\n", substr($head, 0, 4), $arg0, $arg1, substr($body, 0, 200);
    ' "${ROBOT_ADDR%:*}" "${ROBOT_ADDR##*:}" 5
}

# A snapshot of everything on the Mac's side that bears on reaching the hub.
connection_report() {
    local host="${ROBOT_ADDR%:*}" server
    clog "Connection report for $ROBOT_ADDR, $(date '+%Y-%m-%d %H:%M:%S'), $(sw_vers -productVersion 2>/dev/null | sed 's/^/macOS /')"
    clog "adb: $ADB ($("$ADB" version 2>&1 | sed -n 2p))"
    server="$(pgrep -f 'adb.*fork-server' | paste -sd, - || true)"
    if [[ -n "$server" ]]; then
        clog "ADB server process:"
        ps -o pid,ppid,lstart,command -p "$server" | clog_lines
    else
        clog "No ADB server running; the first adb command will start one."
    fi
    clog "This Mac's addresses: $(mac_ips | tr '\n' ' ')"
    clog "Route to $host:"
    route -n get "$host" 2>&1 | grep -E 'route to|gateway|interface' | clog_lines || true
    clog "Ping $host:"
    ping -c 3 -i 0.2 -t 3 "$host" 2>&1 | tail -2 | clog_lines || true
    clog "adb devices -l:"
    adb_t 10 devices -l 2>&1 | sed 1d | sed '/^$/d' | clog_lines || true
}

# The ADB server's own log lines about the hub since $1 ("MM-DD HH:MM:SS").
server_log_since() {
    [[ -f "$ADB_SERVER_LOG" ]] || return 0
    clog "ADB server log ($ADB_SERVER_LOG), lines about ${ROBOT_ADDR%:*} since $1:"
    local lines
    lines="$(awk -v since="$1" -v host="${ROBOT_ADDR%:*}" \
        'substr($0, 1, 14) >= since && (index($0, host) || / [EW] adb /)' "$ADB_SERVER_LOG" \
        | tail -25 | cut -c1-220)"
    printf '%s\n' "${lines:-(none; the server logs connection details only after a restart with ADB_TRACE)}" | clog_lines
}

# Restarts this Mac's ADB server. One started from a different app (an IDE, an AI
# tool's sandbox) or left over from an earlier Wi-Fi network can keep the hub stuck at
# "offline" forever; a fresh server started from this terminal clears that.
restart_adb_server() {
    clog "Restarting the ADB server${1:+ with ADB_TRACE=$1}"
    adb_logged 10 kill-server || true
    ADB_TRACE="${1:-}" adb_logged 20 start-server || true
}

# (Re)connects adb to the hub over Wi-Fi, logging every step. A dropped Wi-Fi link
# leaves a stale "offline" entry that a plain `adb connect` won't replace, so it
# disconnects first, and restarts the ADB server if the hub stays offline.
connect_robot() {
    local attempt state last_state since t0 port_open=0
    since="$(date '+%m-%d %H:%M:%S')"
    echo "Connecting to $ROBOT_ADDR. Details are logged to ${CONNECT_LOG#"$ROOT"/}." >&2
    connection_report >&2
    for attempt in 1 2 3; do
        clog "Attempt $attempt/3" >&2
        t0="$(now_ms)"
        if ! hub_reachable; then
            clog "TCP port ${ROBOT_ADDR##*:} on ${ROBOT_ADDR%:*} not reachable (checked for $(($(now_ms) - t0)) ms)" >&2
            sleep 2
            continue
        fi
        port_open=1
        clog "TCP port is open ($(($(now_ms) - t0)) ms)" >&2
        PROBE_RESULT="$(adb_probe || true)"
        clog "Direct ADB handshake: $PROBE_RESULT" >&2

        adb_logged 10 disconnect "$ROBOT_ADDR" >&2 || true
        adb_logged 20 connect "$ROBOT_ADDR" >&2 || true
        last_state=""
        for _ in 1 2 3 4 5 6; do
            state="$(device_state "$ROBOT_ADDR" || true)"
            if [[ "$state" != "$last_state" ]]; then
                clog "adb state: ${state:-not listed}" >&2
                last_state="$state"
            fi
            if [[ "$state" == device ]]; then
                clog "Connected" >&2
                return 0
            fi
            sleep 1
        done
        clog "Still '${state:-not listed}' after 6 s" >&2
        server_log_since "$since" >&2
        case "$attempt" in
            1) restart_adb_server >&2 ;;
            2) restart_adb_server "adb,transport,auth,sockets" >&2 ;;
        esac
    done
    clog "Giving up" >&2

    local why
    if [[ $port_open == 0 ]]; then
        why="The hub's ADB port never answered. This Mac's addresses: $(mac_ips | tr '\n' ' ')
Join the hub's Wi-Fi network (<team#>-RC); you should get a 192.168.43.x address.
If you do have one, macOS may be blocking this terminal from the local network:
System Settings > Privacy & Security > Local Network, turn your terminal app on,
then quit and reopen it."
    elif [[ "$PROBE_RESULT" == "replied CNXN"* ]]; then
        why="The hub answers ADB directly, but this Mac's ADB server never brought the
connection online, even after a restart. Check for another adb fighting over the
server (Android Studio, REV Hardware Client, \`which -a adb\`), quit those, and retry."
    elif [[ "$PROBE_RESULT" == "replied AUTH"* ]]; then
        why="The hub asks this Mac to authorize its ADB key, and the hub has no screen to
approve it on. Send ${CONNECT_LOG#"$ROOT"/} to whoever maintains the deploy script."
    else
        why="The hub accepts connections on port ${ROBOT_ADDR##*:}, but its ADB service doesn't answer:
    $PROBE_RESULT
That's on the hub's side. Power-cycle the robot, wait for the green LED, rejoin
its Wi-Fi, and run scripts/deploy.sh doctor again."
    fi
    die "No ADB connection to the hub.
$why
Full connection log: ${CONNECT_LOG#"$ROOT"/}"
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
    if hub_reachable; then
        echo "ADB port is open."
        echo "Direct ADB handshake: $(adb_probe || true)"
    else
        echo "ADB port is NOT reachable."
    fi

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
: > "$CONNECT_LOG"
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
