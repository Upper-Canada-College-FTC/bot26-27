package org.firstinspires.ftc.teamcode;

import com.qualcomm.robotcore.eventloop.opmode.LinearOpMode;
import com.qualcomm.robotcore.eventloop.opmode.TeleOp;
import com.qualcomm.robotcore.hardware.DcMotor;

/*
 * Controls the motor on port 0 with gamepad 1:
 *   B toggles the motor forward on and off.
 *   X toggles the motor in reverse on and off.
 * Pressing the other button while the motor is running switches its direction.
 *
 * In the Robot Configuration on the Driver Station, name the motor on
 * Control Hub motor port 0 "motor0".
 */
@TeleOp(name = "Motor Toggle", group = "TeamCode")
public class MotorToggleTeleOp extends LinearOpMode {

    // Power used when the motor is on (range 0.0 to 1.0).
    static final double MOTOR_POWER = 1.0;

    @Override
    public void runOpMode() {
        DcMotor motor0 = hardwareMap.get(DcMotor.class, "motor0");
        motor0.setZeroPowerBehavior(DcMotor.ZeroPowerBehavior.BRAKE);

        // 1 = forward, -1 = reverse, 0 = off.
        int direction = 0;

        telemetry.addData("Status", "Initialized. B = forward, X = reverse.");
        telemetry.update();

        waitForStart();

        while (opModeIsActive()) {
            // ...WasPressed() is true only once per press, so holding a button won't flicker the motor.
            if (gamepad1.bWasPressed()) {
                direction = (direction == 1) ? 0 : 1;
            }
            if (gamepad1.xWasPressed()) {
                direction = (direction == -1) ? 0 : -1;
            }

            motor0.setPower(direction * MOTOR_POWER);

            String state = (direction == 1) ? "FORWARD" : (direction == -1) ? "REVERSE" : "OFF";
            telemetry.addData("Motor 0", state);
            telemetry.addData("Power", motor0.getPower());
            telemetry.update();
        }
    }
}
