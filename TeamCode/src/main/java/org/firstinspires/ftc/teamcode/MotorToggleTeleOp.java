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
 * Controls the motor on port 1 with gamepad 1:
 *   Y cycles the motor through clockwise -> counterclockwise -> stop.
 *
 * In the Robot Configuration on the Driver Station, name the motors on
 * Control Hub motor ports 0 and 1 "motor0" and "motor1".
 */
@TeleOp(name = "Motor Toggle", group = "TeamCode")
public class MotorToggleTeleOp extends LinearOpMode {

    // Power used when the motor is on (range 0.0 to 1.0).
    static final double MOTOR_POWER = 1.0;

    // Power for motor 1. Positive is treated as clockwise; if motor 1 spins the
    // wrong way first, make this negative.
    static final double MOTOR1_POWER = 0.9;

    @Override
    public void runOpMode() {
        DcMotor motor0 = hardwareMap.get(DcMotor.class, "motor0");
        motor0.setZeroPowerBehavior(DcMotor.ZeroPowerBehavior.BRAKE);
        DcMotor motor1 = hardwareMap.get(DcMotor.class, "motor1");
        motor1.setZeroPowerBehavior(DcMotor.ZeroPowerBehavior.BRAKE);

        // 1 = forward, -1 = reverse, 0 = off.
        int direction = 0;

        // Motor 1 step in the Y cycle: 0 = stop, 1 = clockwise, 2 = counterclockwise.
        int motor1Step = 0;

        telemetry.addData("Status", "Initialized. B = forward, X = reverse, Y = cycle motor 1.");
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
            if (gamepad1.yWasPressed()) {
                // stop -> clockwise -> counterclockwise -> stop -> ...
                motor1Step = (motor1Step + 1) % 3;
            }

            motor0.setPower(direction * MOTOR_POWER);
            if (motor1Step == 1) {
                motor1.setPower(MOTOR1_POWER);
            } else if (motor1Step == 2) {
                motor1.setPower(-MOTOR1_POWER);
            } else {
                motor1.setPower(0.0);
            }

            String state = (direction == 1) ? "FORWARD" : (direction == -1) ? "REVERSE" : "OFF";
            telemetry.addData("Motor 0", state);
            telemetry.addData("Motor 0 power", motor0.getPower());
            String motor1State = (motor1Step == 1) ? "CLOCKWISE" : (motor1Step == 2) ? "COUNTERCLOCKWISE" : "STOP";
            telemetry.addData("Motor 1", motor1State);
            telemetry.addData("Motor 1 power", motor1.getPower());
            telemetry.update();
        }
    }
}
