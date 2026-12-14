// TEMPLATE: copy to <unity project>/Assets/<YourApp>/Runtime/CommandChannel.cs next to MainThreadLog.cs; copy Plugins/Android/CommandReceiver.java too.
// Rename: namespace Quest.Runtime if you like; edit Actions (same list as CommandReceiver.ACTIONS) and JavaClassName (package + class of the Java file).
// Explained in references/testing-and-bugs.md section 3a (the command channel) and references/performance-and-stability.md section 9 (one owner per queue).
//
// The managed side of the adb broadcast channel: `adb shell am broadcast -a <action> --es key value` -> CommandReceiver.java queues it as text
// -> exactly ONE owner calls Poll() each frame. Poll never throws for bad input: a malformed, stale or unknown entry is logged and skipped, so a
// bad broadcast cannot fail a running session (an empty key and an embedded newline once threw out of Update and failed a probe in the reference app).
// Verify a command by its effect marker in logcat, never by the exit code of `am broadcast` (it succeeds even when nothing consumed it).
//
// Off the headset this file compiles without UnityEngine (the Android JNI calls sit behind #if UNITY_ANDROID && !UNITY_EDITOR), so Parse, Escape,
// Unescape and the Poll policy can be unit-tested in a plain dotnet test project: set Source and Clock instead of calling Register.

using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace Quest.Runtime
{
    /// <summary>One broadcast as queued by CommandReceiver.</summary>
    public sealed class Command
    {
        public string Action; // for example "com.example.app.cmd.START"
        public readonly Dictionary<string, string> Extras = new Dictionary<string, string>();
        /// <summary>SystemClock.elapsedRealtime() (ms) when the receiver queued the entry (the "_t_ms" line); null for an entry without a stamp.</summary>
        public long? ReceivedElapsedMs;
    }

    public sealed class CommandChannel
    {
        /// <summary>TODO: the actions this app accepts; the same list as CommandReceiver.ACTIONS. An entry with any other action is logged "cmd_ignored".</summary>
        public static readonly string[] Actions =
        {
            "com.example.app.cmd.START",
            "com.example.app.cmd.STOP",
        };
        /// <summary>TODO: fully qualified name of CommandReceiver.java's class (its package line plus the class name).</summary>
        public const string JavaClassName = "com.example.app.CommandReceiver";
        /// <summary>The receiver's arrival stamp line key; it never reaches <see cref="Command.Extras"/>.</summary>
        public const string StampKey = "_t_ms";
        /// <summary>An entry older than this when polled is dropped with a log line. 5 s: queued stale commands replayed after a run had ended.</summary>
        public const long MaxAgeMs = 5000;

        /// <summary>Wire these in the app: <c>channel.Log = MainThreadLog.Event;</c>. Null means no logging (tests).</summary>
        public delegate void LogEvent(string evt, params object[] kv);
        public LogEvent Log;
        /// <summary>Source of raw queue entries (null when empty). Register sets it to the Java poll; tests set it to a list.</summary>
        public Func<string> Source;
        /// <summary>The clock of the arrival stamp (Android elapsedRealtime, ms). Register sets it to the Java nowMs; tests set a fake.</summary>
        public Func<long> Clock;

        public bool Registered { get; private set; }
        public string Failure { get; private set; }
        private string _owner;
#if UNITY_ANDROID && !UNITY_EDITOR
        private UnityEngine.AndroidJavaClass _receiver;
#endif

        /// <summary>
        /// One owner per queue: the first caller claims it, a second caller with a different name throws at once. Why: in the reference app a base
        /// class drained and discarded the POSE queue, starving the real owner silently; the same mistake is possible here. Cooperative only:
        /// <see cref="Poll"/> checks nothing, so a second consumer that never calls Claim can still drain the queue.
        /// </summary>
        public void Claim(string owner)
        {
            if (string.IsNullOrEmpty(owner)) throw new ArgumentException("CommandChannel.Claim needs an owner name");
            if (_owner != null && _owner != owner) throw new InvalidOperationException("CommandChannel is already owned by '" + _owner + "'; '" + owner + "' must not poll it");
            _owner = owner;
        }

        /// <summary>
        /// Call once at app start (not per feature: a receiver registered inside a feature loses idle broadcasts with no feedback). Show
        /// <see cref="Failure"/> on a visible panel line when Registered is false; a logcat line alone is not enough.
        /// </summary>
        public void Register()
        {
#if UNITY_ANDROID && !UNITY_EDITOR
            try
            {
                _receiver = new UnityEngine.AndroidJavaClass(JavaClassName);
                using (var unity = new UnityEngine.AndroidJavaClass("com.unity3d.player.UnityPlayer"))
                using (var activity = unity.GetStatic<UnityEngine.AndroidJavaObject>("currentActivity"))
                    _receiver.CallStatic("register", activity);
                Source = () => _receiver.CallStatic<string>("poll");
                Clock = () => _receiver.CallStatic<long>("nowMs");
                Registered = true;
            }
            catch (UnityEngine.AndroidJavaException e) { Failure = e.Message; Registered = false; }
#else
            Failure = "not on the headset: broadcast receiver unavailable";
#endif
        }

        /// <summary>Entries the Java receiver dropped because its queue was full (it also logs cmd_overflow); null off the headset.</summary>
        public int? Dropped()
        {
#if UNITY_ANDROID && !UNITY_EDITOR
            return Registered ? (int?)_receiver.CallStatic<int>("dropped") : null;
#else
            return null;
#endif
        }

        /// <summary>
        /// Returns the next usable command or null. Skips, with a log line each: a malformed entry (cmd_malformed), an entry older than
        /// <see cref="MaxAgeMs"/> (cmd_dropped reason=stale) and an action not in <see cref="Actions"/> (cmd_ignored). Never throws for bad input.
        /// </summary>
        public Command Poll()
        {
            if (Source == null) return null;
            string raw;
            while ((raw = Source()) != null)
            {
                Command c;
                try { c = Parse(raw); }
                catch (FormatException e) { Emit("cmd_malformed", "reason", e.Message); continue; }
                if (Array.IndexOf(Actions, c.Action) < 0) { Emit("cmd_ignored", "action", c.Action, "reason", "unknown_action"); continue; }
                if (IsStale(c.ReceivedElapsedMs, Clock == null ? (long?)null : Clock(), MaxAgeMs))
                {
                    Emit("cmd_dropped", "action", c.Action, "reason", "stale");
                    continue;
                }
                return c;
            }
            return null;
        }

        /// <summary>True when the entry has a stamp, the clock is known, and the entry is older than maxAgeMs. An unstamped entry is never stale.</summary>
        public static bool IsStale(long? stampMs, long? nowMs, long maxAgeMs)
        {
            return stampMs.HasValue && nowMs.HasValue && nowMs.Value - stampMs.Value > maxAgeMs;
        }

        private void Emit(string evt, params object[] kv) { if (Log != null) Log(evt, kv); }

        /// <summary>
        /// Parses one queue entry. Splits on '\n' and takes the first '=' of each extra line (a key never contains '=': the receiver drops the whole
        /// entry and logs cmd_malformed). Throws FormatException for a line with no '=' at all, a bad escape, a duplicate key or a bad stamp; an
        /// empty key is accepted. Keys and values are unescaped. The "_t_ms" line becomes <see cref="Command.ReceivedElapsedMs"/>.
        /// </summary>
        public static Command Parse(string raw)
        {
            if (raw == null) throw new FormatException("broadcast entry is null");
            string[] lines = raw.Split('\n');
            var c = new Command { Action = lines[0] };
            for (int i = 1; i < lines.Length; i++)
            {
                int eq = lines[i].IndexOf('=');
                if (eq < 0) throw new FormatException("malformed broadcast extra line (no '=')");
                string key = Unescape(lines[i].Substring(0, eq)), value = Unescape(lines[i].Substring(eq + 1));
                if (key == StampKey)
                {
                    long ms;
                    if (c.ReceivedElapsedMs.HasValue) throw new FormatException("broadcast entry has two " + StampKey + " lines");
                    if (!long.TryParse(value, NumberStyles.Integer, CultureInfo.InvariantCulture, out ms)) throw new FormatException("broadcast " + StampKey + " is not an integer");
                    c.ReceivedElapsedMs = ms;
                    continue;
                }
                if (c.Extras.ContainsKey(key)) throw new FormatException("broadcast extra '" + key + "' appears twice");
                c.Extras[key] = value;
            }
            return c;
        }

        /// <summary>The receiver's escaping (CommandReceiver.esc): '\' becomes "\\" and a newline "\n".</summary>
        public static string Escape(string s)
        {
            if (s == null) throw new ArgumentException("cannot escape null");
            return s.Replace("\\", "\\\\").Replace("\n", "\\n");
        }

        /// <summary>Inverse of <see cref="Escape"/>; any other backslash sequence (or a trailing backslash) throws FormatException.</summary>
        public static string Unescape(string s)
        {
            if (s.IndexOf('\\') < 0) return s;
            var sb = new StringBuilder(s.Length);
            for (int i = 0; i < s.Length; i++)
            {
                char ch = s[i];
                if (ch != '\\') { sb.Append(ch); continue; }
                if (i + 1 >= s.Length) throw new FormatException("broadcast text ends in a lone backslash");
                char n = s[++i];
                if (n == '\\') sb.Append('\\');
                else if (n == 'n') sb.Append('\n');
                else throw new FormatException("broadcast text has an unknown escape '\\" + n + "'");
            }
            return sb.ToString();
        }
    }
}
