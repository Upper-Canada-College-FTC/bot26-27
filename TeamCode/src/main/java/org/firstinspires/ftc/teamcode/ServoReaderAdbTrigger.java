package org.firstinspires.ftc.teamcode;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;

import com.qualcomm.ftccommon.FtcEventLoop;
import com.qualcomm.robotcore.eventloop.opmode.OpModeManagerImpl;
import com.qualcomm.robotcore.util.RobotLog;

import org.firstinspires.ftc.ftccommon.external.OnCreateEventLoop;

/*
 * Lets a laptop connected over adb start and stop the "Servo Position Reader"
 * OpMode without a Driver Station:
 *
 *   adb shell am broadcast -a org.firstinspires.ftc.teamcode.SERVO_READER_INIT
 *   adb logcat -d | grep ServoReader
 *   adb shell am broadcast -a org.firstinspires.ftc.teamcode.SERVO_READER_STOP
 *
 * Only the read-only reader OpMode can be started this way, so nothing that
 * moves the robot can be triggered from adb.
 */
public class ServoReaderAdbTrigger {

    static final String ACTION_INIT = "org.firstinspires.ftc.teamcode.SERVO_READER_INIT";
    static final String ACTION_STOP = "org.firstinspires.ftc.teamcode.SERVO_READER_STOP";
    static final String READER_OPMODE_NAME = "Servo Position Reader";

    // The event loop is recreated on every robot restart, so keep track of the
    // previous receiver and replace it rather than stacking up duplicates.
    private static BroadcastReceiver receiver;

    @OnCreateEventLoop
    public static void attachEventLoop(Context context, FtcEventLoop eventLoop) {
        final OpModeManagerImpl opModeManager = eventLoop.getOpModeManager();
        Context appContext = context.getApplicationContext();

        if (receiver != null) {
            appContext.unregisterReceiver(receiver);
        }
        receiver = new BroadcastReceiver() {
            @Override
            public void onReceive(Context c, Intent intent) {
                if (ACTION_INIT.equals(intent.getAction())) {
                    RobotLog.ii("ServoReader", "adb requested init of %s", READER_OPMODE_NAME);
                    opModeManager.initOpMode(READER_OPMODE_NAME);
                } else if (ACTION_STOP.equals(intent.getAction())) {
                    RobotLog.ii("ServoReader", "adb requested stop");
                    opModeManager.initOpMode(OpModeManagerImpl.DEFAULT_OP_MODE_NAME);
                }
            }
        };

        IntentFilter filter = new IntentFilter();
        filter.addAction(ACTION_INIT);
        filter.addAction(ACTION_STOP);
        appContext.registerReceiver(receiver, filter);
    }
}
