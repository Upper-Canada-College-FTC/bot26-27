package org.firstinspires.ftc.teamcode;

import com.qualcomm.robotcore.eventloop.opmode.LinearOpMode;
import com.qualcomm.robotcore.eventloop.opmode.TeleOp;
import com.qualcomm.robotcore.hardware.PwmControl;
import com.qualcomm.robotcore.hardware.Servo;
import com.qualcomm.robotcore.hardware.ServoImplEx;
import com.qualcomm.robotcore.util.RobotLog;

/*
 * Shows the current position of the servo named "servo0" (Control Hub servo
 * port 0) on telemetry, and lets you move it with gamepad 1 to find positions:
 *   X lowers the position by POSITION_STEP.
 *   B or Y raises the position by POSITION_STEP.
 * Tapping moves one step. Holding moves one step straight away, then after
 * REPEAT_DELAY_MS keeps stepping every REPEAT_INTERVAL_MS until released.
 * The servo doesn't move until one of these buttons is pressed. If it isn't being driven yet,
 * the first press starts from START_POSITION, so it will jump there first.
 *
 * Servos have no position sensor, so this is the position the hub is currently
 * telling the servo to go to (worked out from the PWM pulse it is sending), not
 * a measured angle. If the hub isn't sending a pulse, the servo is unpowered and
 * there is no position to report.
 *
 * Readings and the buttons work as soon as INIT is pressed; pressing play isn't
 * needed. Every change, plus a reading once a second, is also written to the
 * robot log with the tag "ServoReader".
 *
 * ServoReaderAdbTrigger can ask it to command one position first (via
 * requestedPosition); the servo then moves there and holds it until the OpMode
 * stops, and the buttons adjust from there.
 */
@TeleOp(name = "Servo Position Reader", group = "TeamCode")
public class ServoPositionReader extends LinearOpMode {

    // Total travel of the servo in degrees, from position 0.0 to 1.0. Change this
    // to match the servo plugged into port 0.
    static final double SERVO_RANGE_DEGREES = 270.0;

    // How far one press moves the servo (0.01 is 2.7 degrees on a 270 degree servo).
    static final double POSITION_STEP = 0.01;

    // While a button is held: wait this long before repeating, then step this often.
    // 50 ms is 20 steps a second, about 54 degrees a second on a 270 degree servo.
    static final long REPEAT_DELAY_MS = 300;
    static final long REPEAT_INTERVAL_MS = 50;

    // Where the first press starts from if the servo isn't being driven yet.
    static final double START_POSITION = 0.5;

    // Position to command once at init, or NaN to leave the servo alone. Used
    // once and then cleared, so the next run is read-only again.
    static volatile double requestedPosition = Double.NaN;

    @Override
    public void runOpMode() {
        Servo servo0 = hardwareMap.get(Servo.class, "servo0");

        // Position this OpMode has commanded, or NaN if it hasn't commanded one yet.
        double target = requestedPosition;
        requestedPosition = Double.NaN;
        if (!Double.isNaN(target)) {
            target = Math.max(0.0, Math.min(1.0, target));
            RobotLog.ii("ServoReader", "commanding servo0 to %.3f", target);
            servo0.setPosition(target);
        }

        long lastLogMs = 0;

        // Direction currently held: 1 = raise (B or Y), -1 = lower (X), 0 = neither.
        int heldDirection = 0;
        long holdStartMs = 0;
        long lastStepMs = 0;

        while (opModeInInit() || opModeIsActive()) {
            boolean raiseHeld = gamepad1.b || gamepad1.y;
            boolean lowerHeld = gamepad1.x;

            // Pressing raise and lower at once counts as neither, so the servo stays put.
            int direction = 0;
            if (raiseHeld && !lowerHeld) {
                direction = 1;
            } else if (lowerHeld && !raiseHeld) {
                direction = -1;
            }

            long now = System.currentTimeMillis();
            boolean step = false;
            if (direction == 0) {
                heldDirection = 0;
            } else if (direction != heldDirection) {
                // New press: step once straight away.
                heldDirection = direction;
                holdStartMs = now;
                lastStepMs = now;
                step = true;
            } else if (now - holdStartMs >= REPEAT_DELAY_MS && now - lastStepMs >= REPEAT_INTERVAL_MS) {
                // Still held: keep stepping.
                lastStepMs = now;
                step = true;
            }

            if (step) {
                if (Double.isNaN(target)) {
                    target = START_POSITION;
                } else {
                    target += direction * POSITION_STEP;
                }
                target = Math.max(0.0, Math.min(1.0, target));
                servo0.setPosition(target);
                RobotLog.ii("ServoReader", "%s: servo0 -> %.3f (%.1f deg)",
                        direction == 1 ? "raise" : "lower", target, target * SERVO_RANGE_DEGREES);
            }

            double position = servo0.getPosition();
            double degrees = position * SERVO_RANGE_DEGREES;

            // getPosition() returns 0.0 both at the 0 end and when no pulse is being
            // sent, so check whether the hub is actually driving the servo.
            String pwm = "unknown";
            String pulseRange = "unknown";
            if (servo0 instanceof ServoImplEx) {
                ServoImplEx servoEx = (ServoImplEx) servo0;
                pwm = servoEx.isPwmEnabled() ? "ON" : "OFF (servo not powered)";
                PwmControl.PwmRange range = servoEx.getPwmRange();
                pulseRange = String.format("%.0f-%.0f us", range.usPulseLower, range.usPulseUpper);
            }

            telemetry.addData("Controls", "X = lower, B/Y = raise (%.2f per step, hold to repeat)", POSITION_STEP);
            telemetry.addData("servo0 position (0-1)", "%.3f", position);
            telemetry.addData("servo0 degrees", "%.1f of %.0f", degrees, SERVO_RANGE_DEGREES);
            telemetry.addData("PWM output", pwm);
            telemetry.addData("Pulse range", pulseRange);
            telemetry.update();

            if (System.currentTimeMillis() - lastLogMs >= 1000) {
                RobotLog.ii("ServoReader", "servo0 position=%.3f degrees=%.1f pwm=%s range=%s",
                        position, degrees, pwm, pulseRange);
                lastLogMs = System.currentTimeMillis();
            }

            sleep(20);
        }
    }
}
