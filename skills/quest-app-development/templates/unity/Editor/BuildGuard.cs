// TEMPLATE: copy to <unity project>/Assets/<YourApp>/Editor/BuildGuard.cs next to BuildScript.cs, GradleManifestGuard.cs and ProjectSetup.cs.
// Rename: namespace Quest.Build (shared by all four Editor files). Nothing project-specific is in this file; the application id, suffixes and log
// tag come from QuestBuildConfig (ProjectSetup.cs). Explained in references/project-setup-and-build.md (section 8: two Meta injections).
//
// Runs for EVERY Android build, including File > Build from the Editor menu, not only the batch entry points in BuildScript.
//   1. Applies BuildScript.CheckBuildPolicy: a Development Build is allowed only under the desk-only suffix id.
//   2. For a release (data-holding or throwaway) build, clears the Meta Dev Agent connection settings IN MEMORY. In Meta XR Core SDK 210
//      DevAgentBuildProcessor (callbackOrder 1; core-210.0.0 Editor/ImmersiveDebugger/DevAgent/DevAgentBuildProcessor.cs:34-70, verified
//      2026-12-12) writes this PC's LAN address and an Agent Bridge access token into Assets/Resources/DevAgentSettings.asset at the start of
//      every build, and Resources/ is packed into the APK. This guard runs after it (callbackOrder 1000), so the APK carries empty values,
//      and the postprocess step puts back what Meta saved. SCRUB, DO NOT REJECT: an early version refused to build when the file held values,
//      and that blocked every build because Meta writes them before this hook runs.
// Values are never logged; problems name fields and lengths only.

using System;
using System.Collections.Generic;
using UnityEditor;
using UnityEditor.Build;
using UnityEditor.Build.Reporting;
using UnityEngine;

namespace Quest.Build
{
    internal sealed class BuildGuard : IPreprocessBuildWithReport, IPostprocessBuildWithReport
    {
        public int callbackOrder => 1000; // after Meta's DevAgentBuildProcessor (1)

        /// <summary>True between the preprocess of a non-Development Android build and the next build; read by GradleManifestGuard.</summary>
        internal static bool CurrentBuildIsDataHolding { get; private set; }

        private static bool _restorePending;
        private static int _savedPort;
        private static bool _savedEnabled;
        private static string _savedWitToken;

        public void OnPreprocessBuild(BuildReport report)
        {
            CurrentBuildIsDataHolding = false;
            if (report.summary.platform != BuildTarget.Android) return;
            string id = PlayerSettings.GetApplicationIdentifier(NamedBuildTarget.Android);
            try { BuildScript.CheckBuildPolicy(id, report.summary.options); }
            catch (QuestBuildException e) { throw new BuildFailedException("build policy: " + e.Message); }
            if ((report.summary.options & BuildOptions.Development) != 0) return; // the desk-only build the policy above allowed
            CurrentBuildIsDataHolding = true;
            ScrubDevAgentSettings();
        }

        public void OnPostprocessBuild(BuildReport report)
        {
            if (!_restorePending) return;
            _restorePending = false;
            var obj = AssetDatabase.LoadAssetAtPath<ScriptableObject>(DevAgentSettingsPolicy.AssetPath);
            if (obj == null) return;
            var so = new SerializedObject(obj);
            Prop(so, "serverPort").intValue = _savedPort;
            Prop(so, "enabled").boolValue = _savedEnabled;
            Prop(so, "witClientAccessToken").stringValue = _savedWitToken;
            so.ApplyModifiedPropertiesWithoutUndo();
            // serverAddress and accessToken stay cleared here on purpose: Meta's own postprocess restores the values it saved for them.
        }

        /// <summary>Clears the Dev Agent connection fields of the loaded asset, re-reads them and fails the build unless they are clean.</summary>
        internal static void ScrubDevAgentSettings()
        {
            var obj = AssetDatabase.LoadAssetAtPath<ScriptableObject>(DevAgentSettingsPolicy.AssetPath);
            if (obj == null)
            {
                // Meta never creates the asset during a build (core-210.0.0 Scripts/Util/OVRRuntimeAssetsBase.cs:96), so none is packed.
                Debug.Log(QuestBuildConfig.Line("build", "devagent=absent"));
                return;
            }
            var so = new SerializedObject(obj);
            _savedPort = Prop(so, "serverPort").intValue;
            _savedEnabled = Prop(so, "enabled").boolValue;
            _savedWitToken = Prop(so, "witClientAccessToken").stringValue;
            _restorePending = true;

            Prop(so, "serverAddress").stringValue = "";
            Prop(so, "accessToken").stringValue = "";
            Prop(so, "witClientAccessToken").stringValue = "";
            Prop(so, "serverPort").intValue = 0;
            Prop(so, "enabled").boolValue = false;
            so.ApplyModifiedPropertiesWithoutUndo();

            var check = new SerializedObject(obj);
            var fields = new Dictionary<string, string>
            {
                { "enabled", Prop(check, "enabled").boolValue ? "1" : "0" },
                { "serverAddress", Prop(check, "serverAddress").stringValue },
                { "serverPort", Prop(check, "serverPort").intValue.ToString() },
                { "accessToken", Prop(check, "accessToken").stringValue },
                { "witClientAccessToken", Prop(check, "witClientAccessToken").stringValue },
            };
            List<string> problems = DevAgentSettingsPolicy.ProblemsFromFields(fields);
            if (problems.Count > 0)
                throw new BuildFailedException(DevAgentSettingsPolicy.AssetPath + " still holds build-PC connection data after clearing: " + string.Join("; ", problems));
            Debug.Log(QuestBuildConfig.Line("build", "devagent=cleared"));
        }

        private static SerializedProperty Prop(SerializedObject so, string name)
        {
            SerializedProperty p = so.FindProperty(name);
            if (p == null)
                throw new BuildFailedException("field '" + name + "' not found in " + DevAgentSettingsPolicy.AssetPath
                    + ": Meta changed the Dev Agent settings; update BuildGuard before building (core-210.0.0 Scripts/ImmersiveDebugger/DevAgent/RuntimeSettings.cs:78,161)");
            return p;
        }
    }

    /// <summary>
    /// What a clean DevAgentSettings asset looks like. Reports field names and lengths, never values. A missing key is a problem: the field was
    /// renamed upstream and the guard no longer knows what it clears. The string overload reads the asset's YAML text, so a script or a test can
    /// run the same check without Unity (scan the built project, or the file in a CI step).
    /// </summary>
    public static class DevAgentSettingsPolicy
    {
        public const string AssetPath = "Assets/Resources/DevAgentSettings.asset";
        public static readonly string[] SecretKeys = { "serverAddress", "serverPort", "accessToken", "witClientAccessToken" };

        public static List<string> ProblemsFromFields(IDictionary<string, string> fields)
        {
            var problems = new List<string>();
            string en;
            if (!fields.TryGetValue("enabled", out en)) problems.Add("enabled is missing");
            else if (en != "0") problems.Add("enabled is " + en + " (must be 0)");
            foreach (string key in SecretKeys)
            {
                string val;
                if (!fields.TryGetValue(key, out val)) { problems.Add(key + " is missing"); continue; }
                val = (val ?? "").Trim();
                if (val.Length > 0 && val != "0") problems.Add(key + " is set (" + val.Length + " characters)");
            }
            return problems;
        }

        /// <summary>The same check on the YAML text of the asset file (top-level "key: value" lines).</summary>
        public static List<string> Problems(string assetYaml)
        {
            var fields = new Dictionary<string, string>();
            foreach (string raw in assetYaml.Split('\n'))
            {
                string line = raw.Trim();
                int c = line.IndexOf(':');
                if (c <= 0) continue;
                string key = line.Substring(0, c);
                if (key == "enabled" || Array.IndexOf(SecretKeys, key) >= 0) fields[key] = line.Substring(c + 1).Trim();
            }
            return ProblemsFromFields(fields);
        }
    }
}
