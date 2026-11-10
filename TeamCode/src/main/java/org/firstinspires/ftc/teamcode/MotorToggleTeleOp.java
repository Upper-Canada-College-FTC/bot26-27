package org.firstinspires.ftc.teamcode;

import com.qualcomm.robotcore.eventloop.opmode.LinearOpMode;
import com.qualcomm.robotcore.eventloop.opmode.TeleOp;
import com.qualcomm.robotcore.hardware.DcMotor;

/*
 * Press B on gamepad 1 to toggle the motor on port 0 on and off.
 *
 * In the Robot Configuration on the Driver Station, name the motor on
 * Control Hub motor port 0 "motor0".
 */
@TeleOp(name = "Motor Toggle", group = "TeamCode")
public class MotorToggleTeleOp extends LinearOpMode {

    // Power used when the motor is on (range -1.0 to 1.0).
    static final double MOTOR_POWER = 1.0;

    @Override
    public void runOpMode() {
        DcMotor motor0 = hardwareMap.get(DcMotor.class, "motor0");
        motor0.setZeroPowerBehavior(DcMotor.ZeroPowerBehavior.BRAKE);

        boolean motorOn = false;

        telemetry.addData("Status", "Initialized. Press B to toggle motor 0.");
        telemetry.update();

        waitForStart();

        while (opModeIsActive()) {
            // bWasPressed() is true only once per press, so holding B won't flicker the motor.
            if (gamepad1.bWasPressed()) {
                motorOn = !motorOn;
            }

            motor0.setPower(motorOn ? MOTOR_POWER : 0.0);

            telemetry.addData("Motor 0", motorOn ? "ON" : "OFF");
            telemetry.addData("Power", motor0.getPower());
            telemetry.update();
        }
    }
}
