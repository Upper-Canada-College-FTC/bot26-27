package org.firstinspires.ftc.teamcode;

import com.qualcomm.robotcore.eventloop.opmode.LinearOpMode;
import com.qualcomm.robotcore.eventloop.opmode.TeleOp;
import com.qualcomm.robotcore.hardware.PwmControl;
import com.qualcomm.robotcore.hardware.Servo;
import com.qualcomm.robotcore.hardware.ServoImplEx;
import com.qualcomm.robotcore.util.RobotLog;

/*
 * Read-only: shows the current position of the servo named "servo0" (Control Hub
 * servo port 0) on telemetry, and never commands the servo, so it won't move.
 *
 * Servos have no position sensor, so this is the position the hub is currently
 * telling the servo to go to (worked out from the PWM pulse it is sending), not
 * a measured angle. If the hub isn't sending a pulse, the servo is unpowered and
 * there is no position to report.
 *
 * Readings appear as soon as INIT is pressed; pressing play isn't needed.
 * Each reading is also written to the robot log with the tag "ServoReader".
 */
@TeleOp(name = "Servo Position Reader", group = "TeamCode")
public class ServoPositionReader extends LinearOpMode {

    // Total travel of the servo in degrees, from position 0.0 to 1.0. Change this
    // to match the servo plugged into port 0.
    static final double SERVO_RANGE_DEGREES = 270.0;

    @Override
    public void runOpMode() {
        Servo servo0 = hardwareMap.get(Servo.class, "servo0");

        long lastLogMs = 0;
        while (opModeInInit() || opModeIsActive()) {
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

            sleep(100);
        }
    }
}
