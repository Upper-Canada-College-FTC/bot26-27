# Deploying to the robot over Wi-Fi

The Control Hub's USB-C port is broken, so every deploy goes over the hub's own
Wi-Fi network. That network has no internet, so everything below is set up to work
offline. All of it runs through one script, `scripts/deploy.sh`.

| Command | What it does | Use it when |
| --- | --- | --- |
| `scripts/deploy.sh` | Hot-reloads just the TeamCode classes with Sloth. The app keeps running. Takes a few seconds. | You changed code in `org.firstinspires.ftc.teamcode`. This covers almost every change. |
| `scripts/deploy.sh full` | Builds the trimmed APK, installs it, restarts the app, and checks that it stays up. If it crashes, the script rolls back to the last APK that ran. | First deploy from a laptop; after changing Gradle files, dependencies, `FtcRobotController`, or TeamCode resources; or when hot-reloaded code acts strangely. |
| `scripts/deploy.sh doctor` | Checks the Wi-Fi link, shows the hub's details, and measures transfer speed. | At the start of a session, or when anything fails to connect. |
| `scripts/deploy.sh prep` | Fills Gradle's cache so builds work offline. | On the internet, once per laptop and again after any dependency or SDK change. |
| `scripts/deploy.sh logs` | Streams the robot's log. | Debugging. There's no USB, so this is your logcat. |

## Before you go to the robot (on the internet)

Run `scripts/deploy.sh prep`. It ends with "Ready" once offline builds work. You only
need to run it again after changing a dependency or the FTC SDK version.

## Each session

1. Power the robot and wait for the hub's LED to turn green.
2. On the Mac, join the hub's Wi-Fi network (`<team#>-RC`). You should get a
   `192.168.43.x` address.
3. Run `scripts/deploy.sh doctor`. It prints the measured transfer speed and how
   long a full install will take at that speed.
4. If you haven't deployed from this laptop yet, or the app might be out of date, run
   `scripts/deploy.sh full`.
5. Edit code, then run `scripts/deploy.sh`. Sloth loads the new classes when no
   OpMode is running. If one is running, press Stop on the Driver Station. The
   script tells you which of the two happened. Then re-open the OpMode list.

The script reconnects ADB by itself, including after a Wi-Fi drop.

## Make the link faster

- **Use 5 GHz.** Control Hub OS 1.1.2 and later default to 5 GHz, which is usually much
  faster than 2.4 GHz in a busy school. The Driver Station shows the channel under
  the network name. Channels 36 and up are 5 GHz; channels 1 to 13 are 2.4 GHz. To
  switch bands, open `http://192.168.43.1:8080`, go to **Manage**, then **Wi-Fi
  band**. The REV Driver Hub supports 5 GHz.
- **Keep the laptop close** to the robot with nothing in between, and try
  `doctor` again if the speed looks low.
- **Stop macOS from hopping back to school Wi-Fi.** The hub's network has no
  internet, and macOS sometimes switches to a remembered network that does. If
  `doctor` or deploys keep losing the hub, open System Settings → Wi-Fi, click
  (i) next to the school network, and turn off **Auto-Join** while you work on the
  robot.

## Staying online while connected to the robot (optional)

The Mac has one Wi-Fi radio, so joining the hub's network drops the internet. To get
internet from somewhere else at the same time:

1. Plug in a USB-C Ethernet adapter, or connect an iPhone by cable with Personal
   Hotspot on.
2. System Settings → Network → the **⋯** menu → **Set Service Order…**. Drag
   Ethernet or iPhone USB above Wi-Fi.
3. Join the hub's Wi-Fi as usual. Robot traffic still goes over Wi-Fi because
   `192.168.43.x` is the Wi-Fi network's own subnet. Everything else uses the
   other connection.

This also means Claude Code, Gradle downloads and GitHub keep working mid-session.

## When something goes wrong

- **"No ADB connection to the hub"**: the script prints every connection step and
  saves it to `build/deploy/connect-debug.log`. The log includes the route and ping
  to the hub, the ADB server's state and its own log, and a direct ADB handshake
  that bypasses the Mac's ADB server. If the hub stays "offline" the script
  restarts the ADB server once, then again with tracing on. The error message ends
  with the likely cause:
  - *ADB port never answered*: you're not on the hub's Wi-Fi, or macOS is blocking
    your terminal from the local network (System Settings → Privacy & Security →
    Local Network, turn the terminal app on, then quit and reopen it).
  - *Port open but the hub's ADB service doesn't answer*: the hub side is stuck.
    Power-cycle the robot and try again.
  - *The hub answers ADB directly, but the Mac's ADB server doesn't*: another
    program is running its own adb (Android Studio, REV Hardware Client). Quit it.
- **The build says "No cached version … available for offline mode"**: get on the
  internet and run `scripts/deploy.sh prep`.
- **`INSTALL_FAILED_UPDATE_INCOMPATIBLE`**: the app on the hub was installed by the
  REV Hardware Client, which signs with a different key. The script prints the
  one-time uninstall command. Robot configurations are stored in `/sdcard/FIRST`,
  so the uninstall doesn't delete them.
- **"The new build crashes on startup"**: the script prints the stack trace and
  reinstalls the last build that ran, so the robot stays usable. Fix the code and
  run `full` again.
- **Hot-reloaded code behaves oddly**: run `scripts/deploy.sh full`. It also clears
  Sloth's uploaded copy.
- **Can't join the hub's Wi-Fi at all**: hold the hub's button while it powers on
  until the LED flashes several colours. This resets the network name and password
  to factory values and switches to 2.4 GHz. Switch back to 5 GHz afterwards (see
  above). The hub's Wi-Fi is run by the Control Hub OS, not the Robot Controller
  app, so a broken app doesn't take Wi-Fi down with it.

Every run is recorded in `build/deploy/`. `history.log` has one line per deploy with
its duration and result, and `last-run.log` has the full output of the latest run.

## What "trimmed APK" means

A full install has to send the whole APK over Wi-Fi, so `TeamCode/build.gradle`
leaves out what an Android Studio team never uses on the robot. That cuts it from
52 MB to about 25 MB:

- the other CPU's native libraries;
- the OnBotJava browser editor's compiler, its classpath jars, and its source maps.

The browser editor still opens, but it can't compile. To install the stock,
untrimmed app, run:

```sh
./gradlew -PfullApk :TeamCode:installDebug
```
