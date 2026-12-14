// TEMPLATE: copy to <unity project>/Assets/<YourApp>/Runtime/MainThreadLog.cs (a runtime assembly folder).
// Rename: namespace Quest.Runtime if you like; edit Tag and ReadyLine (the same values as logTag and readyMarker in quest-app.json).
// Explained in references/performance-and-stability.md section 8 (JNI from worker threads) and references/testing-and-bugs.md section 3a (marker protocol).
//
// Log lines "<TAG>|<event>|k=v k=v" for scripts/install-and-launch.ps1 to grep. On the device each line goes to logcat tag <TAG> through
// android.util.Log (a JNI call) and also to Debug.Log. Only the MAIN thread may call JNI: a line written on any other thread goes to Debug.Log
// at once (thread-safe) and is queued; the main thread writes the queued lines to android.util.Log in FlushPending, which the app calls from
// Update and once more at the end of a run. Why: a worker thread that calls JNI without attaching crashes the app, and a lazily created JNI
// class handle shared with a worker is a race; without the queue, marker lines written from workers are lost.
// Compiles outside Unity only with the UnityEngine stubs; read carefully, then compile the project once after copying.

using System;
using System.Collections.Concurrent;
using System.Globalization;
using System.Text;
using System.Threading;
using UnityEngine;

namespace Quest.Runtime
{
    public static class MainThreadLog
    {
        /// <summary>TODO: logcat tag and line prefix. Same value as logTag in quest-app.json.</summary>
        public const string Tag = "APP";
        /// <summary>TODO: exactly the readyMarker in quest-app.json. Write it once the UI is up (Ready()).</summary>
        public const string ReadyLine = "APP|ready";
#if UNITY_ANDROID && !UNITY_EDITOR
        private static AndroidJavaClass _androidLog;
#endif
        private struct Pending { public string Line; public bool IsError; }
        private static readonly ConcurrentQueue<Pending> PendingLines = new ConcurrentQueue<Pending>();
        private static volatile int _mainThreadId; // 0 until InitOnMainThread

        /// <summary>
        /// Call first, on the main thread, before anything else logs (the app's Awake). Records the main thread, creates the android.util.Log handle
        /// eagerly (no lazy static raced by a worker), and on the device turns off the stack trace of LogType.Log lines (Error and Exception keep
        /// theirs): every line is also a Debug.Log line, and resolving a script stack trace for each one is a per-line cost.
        /// </summary>
        public static void InitOnMainThread()
        {
            _mainThreadId = Thread.CurrentThread.ManagedThreadId;
#if UNITY_ANDROID && !UNITY_EDITOR
            if (_androidLog == null) _androidLog = new AndroidJavaClass("android.util.Log");
            Application.SetStackTraceLogType(LogType.Log, StackTraceLogType.None);
#endif
        }

        /// <summary>True on the thread that called <see cref="InitOnMainThread"/>; false everywhere before that call.</summary>
        public static bool IsMainThread { get { int id = _mainThreadId; return id != 0 && Thread.CurrentThread.ManagedThreadId == id; } }

        /// <summary>Lines written off the main thread and not yet passed to android.util.Log.</summary>
        public static int PendingCount { get { return PendingLines.Count; } }

        /// <summary>
        /// Main thread only: writes the queued lines to android.util.Log (on the device; in the Editor they already went to Debug.Log, so the queue is
        /// only emptied). Throws on any other thread and before <see cref="InitOnMainThread"/>.
        /// </summary>
        public static void FlushPending()
        {
            if (_mainThreadId == 0) throw new InvalidOperationException("MainThreadLog.FlushPending before InitOnMainThread");
            if (!IsMainThread) throw new InvalidOperationException("MainThreadLog.FlushPending called off the main thread (thread " + Thread.CurrentThread.ManagedThreadId + ")");
            Pending p;
            while (PendingLines.TryDequeue(out p))
            {
#if UNITY_ANDROID && !UNITY_EDITOR
                AndroidLog(p.Line, p.IsError);
#endif
            }
        }

        /// <summary>kv is alternating key, value. Values are formatted invariant; whitespace in values becomes '_'.</summary>
        public static void Event(string evt, params object[] kv)
        {
            if (string.IsNullOrEmpty(evt)) throw new ArgumentException("MainThreadLog.Event needs an event name");
            if (kv != null && kv.Length % 2 != 0) throw new ArgumentException("MainThreadLog.Event(" + evt + "): odd key/value list");
            var sb = new StringBuilder(Tag).Append('|').Append(evt);
            if (kv != null && kv.Length > 0)
            {
                sb.Append('|');
                for (int i = 0; i < kv.Length; i += 2)
                {
                    if (i > 0) sb.Append(' ');
                    sb.Append(kv[i]).Append('=').Append(Fmt(kv[i + 1]));
                }
            }
            Write(sb.ToString(), false);
        }

        /// <summary>A line whose shape a contract fixes exactly.</summary>
        public static void Raw(string line) { Write(line, false); }

        public static void Error(string evt, string message) { Write(Tag + "|" + evt + "|error=" + Fmt(message), true); }

        /// <summary>Call once the UI is up. scripts/install-and-launch.ps1 waits for this line.</summary>
        public static void Ready() { Write(ReadyLine, false); }

        private static string Fmt(object v)
        {
            if (v == null) return "null";
            string s = v is IFormattable f ? f.ToString(null, CultureInfo.InvariantCulture) : v.ToString();
            return s.Replace(' ', '_').Replace('\n', '_').Replace('\r', '_');
        }

        private static void Write(string line, bool isError)
        {
            if (!IsMainThread) PendingLines.Enqueue(new Pending { Line = line, IsError = isError });
#if UNITY_ANDROID && !UNITY_EDITOR
            else AndroidLog(line, isError);
#endif
            if (isError) Debug.LogError(line); else Debug.Log(line);
        }

#if UNITY_ANDROID && !UNITY_EDITOR
        /// <summary>Main thread only (callers check IsMainThread): the JNI write the install script greps.</summary>
        private static void AndroidLog(string line, bool isError)
        {
            if (_androidLog == null) _androidLog = new AndroidJavaClass("android.util.Log");
            _androidLog.CallStatic<int>(isError ? "e" : "i", Tag, line);
        }
#endif
    }
}
