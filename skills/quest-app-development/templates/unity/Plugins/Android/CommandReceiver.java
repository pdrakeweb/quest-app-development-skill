// TEMPLATE: copy to <unity project>/Assets/Plugins/Android/CommandReceiver.java (Gradle compiles .java files from there; commit its .meta).
// Rename: the package line, TAG, ACTIONS (and the class name if you like; then change the string in CommandChannel.cs, which calls it by name,
// and the file name in QuestBuildConfig.RequiredPluginFiles in ProjectSetup.cs, or setup fails with "is missing").
// The .dev and .throwaway builds of one app register the SAME actions: if two variants are installed, close one before broadcasting (both react),
// or address one with `am broadcast -p <applicationId>` (UNVERIFIED on Horizon OS).
// Explained in references/testing-and-bugs.md section 3a (the command channel). The managed consumer is unity/Runtime/CommandChannel.cs.
// Not recompiled after generalising from the reference app: a Java file is not compiled by Unity's -Compile pass, only by a real APK build.
package com.example.app; // TODO: any package; it must match the class name string in CommandChannel.cs

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Bundle;
import android.os.SystemClock;
import java.util.ArrayDeque;

/**
 * Receives adb broadcasts (adb shell am broadcast -a <action> --es key value) and queues each as text for the managed side to poll.
 * Queue entry: the action; "_t_ms=" + SystemClock.elapsedRealtime() at arrival; then one "key=value" line per extra, with '\' written as "\\"
 * and a newline as "\n" in both key and value. An extra whose key contains '=' cannot be represented (the reader splits at the first '='):
 * the whole entry is dropped and "<TAG>|cmd_malformed" is logged. The queue holds at most MAX_QUEUE entries; a new entry beyond that is dropped
 * and "<TAG>|cmd_overflow|dropped=n" is logged. No data leaves the device.
 */
public final class CommandReceiver extends BroadcastReceiver {
    /** TODO: your log tag; the same value as logTag in quest-app.json and MainThreadLog.Tag. */
    static final String TAG = "APP";
    /** TODO: your actions. Keep them in step with CommandChannel.Actions. Use a prefix no other installed app uses (two apps with one action both react). */
    public static final String[] ACTIONS = {
        "com.example.app.cmd.START",
        "com.example.app.cmd.STOP",
    };
    public static final int MAX_QUEUE = 32;
    private static CommandReceiver registered;
    private static final Object LOCK = new Object();
    private static final ArrayDeque<String> QUEUE = new ArrayDeque<String>();
    private static int dropped;

    /** The receiver's escaping, mirrored by CommandChannel.Escape/Unescape on the managed side. */
    static String esc(String s) {
        return s.replace("\\", "\\\\").replace("\n", "\\n");
    }

    /** A log field value with no whitespace (the log line shape is k=v separated by spaces). */
    private static String field(String s) {
        return s == null ? "null" : s.replaceAll("\\s", "_");
    }

    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent == null || intent.getAction() == null) {
            android.util.Log.e(TAG, TAG + "|cmd_malformed|action=null reason=no_action");
            return;
        }
        String action = intent.getAction();
        if (action.indexOf('\n') >= 0) {
            android.util.Log.e(TAG, TAG + "|cmd_malformed|action=" + field(action) + " reason=action_contains_newline");
            return;
        }
        // The arrival stamp is on the same clock the managed side reads through nowMs(), so the age of an entry is nowMs() - _t_ms.
        StringBuilder sb = new StringBuilder(action).append("\n_t_ms=").append(SystemClock.elapsedRealtime());
        Bundle extras = intent.getExtras();
        if (extras != null) {
            for (String key : extras.keySet()) {
                if (key.indexOf('=') >= 0) {
                    android.util.Log.e(TAG, TAG + "|cmd_malformed|action=" + field(action) + " reason=key_contains_equals");
                    return;
                }
                Object v = extras.get(key); // Bundle.get(String) is deprecated from API 33 but still present
                sb.append('\n').append(esc(key)).append('=').append(esc(String.valueOf(v)));
            }
        }
        int n;
        synchronized (LOCK) {
            if (QUEUE.size() < MAX_QUEUE) {
                QUEUE.addLast(sb.toString());
                return;
            }
            n = ++dropped;
        }
        android.util.Log.e(TAG, TAG + "|cmd_overflow|dropped=" + n + " action=" + field(action));
    }

    /** Returns the next queued command or null. */
    public static String poll() {
        synchronized (LOCK) {
            return QUEUE.pollFirst();
        }
    }

    /** Entries dropped since start because the queue was full. */
    public static int dropped() {
        synchronized (LOCK) {
            return dropped;
        }
    }

    /** The clock of the arrival stamp, for the managed side's stale-entry check. */
    public static long nowMs() {
        return SystemClock.elapsedRealtime();
    }

    /**
     * Permission a sender must hold. The adb shell uid holds android.permission.DUMP (signature|privileged|development), an ordinary app does not,
     * so only adb can send these commands. UNVERIFIED on device: whether Horizon OS gives the shell DUMP and delivers a broadcast to a
     * runtime-registered exported receiver. If it does not, `adb shell am broadcast` shows a "Permission Denial" line in logcat; the
     * "<TAG>|cmd_receiver" line below names the permission so that failure is attributable.
     */
    public static final String SENDER_PERMISSION = "android.permission.DUMP";

    /** Registers one receiver for every action, exported but guarded by SENDER_PERMISSION (dynamic filter only; the manifest is unchanged). */
    public static synchronized void register(Context context) {
        // Idempotent: a second registration must not add a second receiver, which would queue every broadcast twice.
        if (registered != null) {
            return;
        }
        IntentFilter filter = new IntentFilter();
        for (String a : ACTIONS) {
            filter.addAction(a);
        }
        // UNVERIFIED on device: behaviour after Activity recreation. Registering on the Activity ties the receiver to that Activity context and the
        // guard above never re-registers; the application context lives with the process, so it is used when available.
        Context app = context.getApplicationContext();
        if (app != null) {
            context = app;
        }
        CommandReceiver receiver = new CommandReceiver();
        // Context.registerReceiver(receiver, filter, broadcastPermission, handler, flags) is the API 33 overload; the 4-argument form is used below 33.
        if (android.os.Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(receiver, filter, SENDER_PERMISSION, null, Context.RECEIVER_EXPORTED);
        } else {
            context.registerReceiver(receiver, filter, SENDER_PERMISSION, null);
        }
        registered = receiver;
        android.util.Log.i(TAG, TAG + "|cmd_receiver|registered=1 permission=" + SENDER_PERMISSION);
    }
}
