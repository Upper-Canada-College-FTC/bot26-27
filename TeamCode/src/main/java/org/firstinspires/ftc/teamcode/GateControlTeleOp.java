package org.firstinspires.ftc.teamcode;

import com.qualcomm.robotcore.eventloop.opmode.LinearOpMode;
import com.qualcomm.robotcore.eventloop.opmode.TeleOp;
import com.qualcomm.robotcore.hardware.DcMotor;
import com.qualcomm.robotcore.hardware.Servo;

/*
 * Gamepad 1 controls:
 *   RB starts motors 1 and 2 spinning opposite ways. Each further RB press
 *      swaps both directions, so they stay opposite but each runs the other way.
 *   A  holds the gate open: while A is held servo0 goes to the nonblocking
 *      angle, and when A is released it goes back to the blocking angle.
 *   B  toggles motor 0 forward on and off.
 *   X  toggles motor 0 in reverse on and off.
 *      Pressing the other button while motor 0 is running switches its direction.
 *
 * The gate starts in the blocking position when play is pressed.
 *
 * In the Robot Configuration on the Driver Station, name the motors on Control
 * Hub motor ports 0, 1 and 2 "motor0", "motor1" and "motor2", and the servo on
 * servo port 0 "servo0". If "motor2" isn't configured, everything else still
 * works and telemetry says so.
 */
@TeleOp(name = "Gate Control", group = "TeamCode")
public class GateControlTeleOp extends LinearOpMode {

    // Power for motor 0 when it is on (range 0.0 to 1.0).
    static final double MOTOR0_POWER = 1.0;

    // Power for motor 1 on the first RB press; motor 2 gets the opposite sign.
    // If they start the wrong way round, make this negative.
    static final double MOTOR1_POWER = 0.9;

    // Total travel of servo0 in degrees, from position 0.0 to 1.0.
    static final double SERVO_RANGE_DEGREES = 270.0;

    // Gate angles, in the same degrees the Servo Position Reader shows.
    static final double BLOCKING_DEGREES = 237.0;
    static final double NONBLOCKING_DEGREES = 170.0;

    @Override
    public void runOpMode() {
        DcMotor motor0 = hardwareMap.get(DcMotor.class, "motor0");
        motor0.setZeroPowerBehavior(DcMotor.ZeroPowerBehavior.BRAKE);
        DcMotor motor1 = hardwareMap.get(DcMotor.class, "motor1");
        motor1.setZeroPowerBehavior(DcMotor.ZeroPowerBehavior.BRAKE);
        // tryGet returns null instead of crashing if motor2 isn't in the configuration.
        DcMotor motor2 = hardwareMap.tryGet(DcMotor.class, "motor2");
        if (motor2 != null) {
            motor2.setZeroPowerBehavior(DcMotor.ZeroPowerBehavior.BRAKE);
        }
        Servo servo0 = hardwareMap.get(Servo.class, "servo0");

        // Motor 0: 1 = forward, -1 = reverse, 0 = off.
        int motor0Direction = 0;

        // Motors 1 and 2: 0 = off until RB is first pressed, then 1 or -1.
        int pairDirection = 0;

        telemetry.addData("Status", "Initialized. RB = motors 1/2, A = hold gate open, B/X = motor 0.");
        telemetry.update();

        waitForStart();

        while (opModeIsActive()) {
            // ...WasPressed() is true only once per press, so holding a button won't flicker the motor.
            if (gamepad1.rightBumperWasPressed()) {
                // off -> one way -> swapped -> one way -> ...
                pairDirection = (pairDirection == 1) ? -1 : 1;
            }
            if (gamepad1.bWasPressed()) {
                motor0Direction = (motor0Direction == 1) ? 0 : 1;
            }
            if (gamepad1.xWasPressed()) {
                motor0Direction = (motor0Direction == -1) ? 0 : -1;
            }

            boolean gateOpen = gamepad1.a;
            double gateDegrees = gateOpen ? NONBLOCKING_DEGREES : BLOCKING_DEGREES;
            servo0.setPosition(gateDegrees / SERVO_RANGE_DEGREES);

            motor0.setPower(motor0Direction * MOTOR0_POWER);
            double motor1Power = pairDirection * MOTOR1_POWER;
            motor1.setPower(motor1Power);
            if (motor2 != null) {
                // Motor 2 always spins the opposite way to motor 1.
                motor2.setPower(-motor1Power);
            }

            telemetry.addData("Gate (servo0)", "%s, %.0f deg", gateOpen ? "NONBLOCKING" : "BLOCKING", gateDegrees);
            String motor0State = (motor0Direction == 1) ? "FORWARD" : (motor0Direction == -1) ? "REVERSE" : "OFF";
            telemetry.addData("Motor 0", motor0State);
            telemetry.addData("Motor 0 power", motor0.getPower());
            String pairState = (pairDirection == 1) ? "NORMAL" : (pairDirection == -1) ? "SWAPPED" : "OFF";
            telemetry.addData("Motors 1/2", pairState);
            telemetry.addData("Motor 1 power", motor1.getPower());
            if (motor2 != null) {
                telemetry.addData("Motor 2 power", motor2.getPower());
            } else {
                telemetry.addData("Motor 2", "NOT CONFIGURED - add \"motor2\" on port 2");
            }
            telemetry.update();
        }
    }
}
