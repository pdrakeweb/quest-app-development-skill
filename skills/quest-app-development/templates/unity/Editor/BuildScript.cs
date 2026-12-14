// TEMPLATE: copy to <unity project>/Assets/<YourApp>/Editor/BuildScript.cs (an Editor-only folder; asmdef includes Editor only).
// Rename: namespace Quest.Build -> your namespace everywhere (all four Editor templates share it). Edit the constants in
// QuestBuildConfig (top of ProjectSetup.cs); this file has nothing project-specific left in it.
// Explained in references/project-setup-and-build.md (build method, build stamp, never a Development Build for the data-holding id).
// Requires a git work tree with at least one commit and git on the PATH of the Unity process: WriteBuildInfo stamps the commit and a failed git
// call fails the build (a copy of the project without .git, or a repository with no commit, fails with "git ... failed").
// Always builds an APK (EditorUserBuildSettings.buildAppBundle is forced false and restored); the output path is QuestBuildConfig's
// (this template does not read -buildOutput; scripts/unity-build.ps1 takes the path from the "<TAG>|build|ok|<path>" line).
//
// Batch entry points (run through scripts/unity-build.ps1, or by hand):
//   Unity -batchmode -nographics -quit -projectPath <unity dir> -executeMethod Quest.Build.BuildScript.BuildApk
//   Unity -batchmode -nographics -quit -projectPath <unity dir> -executeMethod Quest.Build.BuildScript.BuildDevApk
//   Unity -batchmode -nographics -quit -projectPath <unity dir> -executeMethod Quest.Build.BuildScript.BuildThrowaway
// Any error exits the editor with code 1; success exits 0. The log lines <TAG>|build|... are the contract with scripts/unity-build.ps1.

using System;
using System.Diagnostics;
using System.IO;
using UnityEditor;
using UnityEditor.Build.Reporting;
using UnityEngine;
using Debug = UnityEngine.Debug;

namespace Quest.Build
{
    /// <summary>Thrown by the build tooling; BuildGuard turns it into a BuildFailedException so the Unity build stops.</summary>
    public sealed class QuestBuildException : Exception
    {
        public QuestBuildException(string message) : base(message) { }
    }

    public static class BuildScript
    {
        /// <summary>
        /// The data-holding build: applicationId QuestBuildConfig.ApplicationId, never a Development Build. In Meta XR Core SDK 210 a Development
        /// Build gets the Meta XR Operator injected, with INTERNET and MediaProjection (core-210.0.0 Editor/MetaXROperator/MetaXROperatorBuildProcessor.cs:119,
        /// verified 2026-12-12). A signed-in device with real user data must never run that build.
        /// </summary>
        public static void BuildApk() { Build(QuestBuildConfig.ApplicationId, BuildOptions.None, QuestBuildConfig.OutputPath); }

        /// <summary>
        /// Desk-only Development Build under the separate applicationId suffix. Never installed on a headset that holds real data.
        /// scripts/install-and-launch.ps1 refuses it unless its allow switches are given (Development builds carry INTERNET and MediaProjection).
        /// </summary>
        public static void BuildDevApk()
        {
            Build(QuestBuildConfig.ApplicationId + QuestBuildConfig.DevApplicationIdSuffix, BuildOptions.Development, QuestBuildConfig.DevOutputPath);
        }

        /// <summary>
        /// A release build under its own applicationId and label, for experiments that must not touch the real app's data (for example an
        /// uninstall-dialog test). It passes the same checks as the data-holding id: no Development, no forbidden permissions.
        /// It does not touch the keystore settings, so it is signed like the real app; it never replaces the real app (different id).
        /// </summary>
        public static void BuildThrowaway()
        {
            Build(QuestBuildConfig.ApplicationId + QuestBuildConfig.ThrowawayApplicationIdSuffix, BuildOptions.None,
                QuestBuildConfig.ThrowawayOutputPath, QuestBuildConfig.ThrowawayProductName);
        }

        /// <summary>
        /// Throws unless Development is requested only together with the desk-only suffix. Called here and from BuildGuard, so a build started from
        /// the Editor menu is held to the same rule as a batch build.
        /// </summary>
        public static void CheckBuildPolicy(string applicationId, BuildOptions options)
        {
            bool isDev = (options & BuildOptions.Development) != 0;
            bool devId = applicationId.EndsWith(QuestBuildConfig.DevApplicationIdSuffix, StringComparison.Ordinal);
            bool throwawayId = applicationId.EndsWith(QuestBuildConfig.ThrowawayApplicationIdSuffix, StringComparison.Ordinal);
            if (throwawayId && devId)
                throw new QuestBuildException("applicationId '" + applicationId + "' cannot be both the throwaway id and the desk-only Development id");
            if (isDev && !devId)
                throw new QuestBuildException("refusing BuildOptions.Development for applicationId '" + applicationId + "'; Development builds are allowed only under '"
                    + QuestBuildConfig.DevApplicationIdSuffix + "' (desk-only)");
            if (!isDev && devId)
                throw new QuestBuildException("a '" + QuestBuildConfig.DevApplicationIdSuffix + "' applicationId must be a Development Build; got " + applicationId);
            // UNVERIFIED on a real run: https://docs.unity3d.com/ScriptReference/EditorUserBuildSettings-development.html
            if (!isDev && EditorUserBuildSettings.development)
                throw new QuestBuildException("EditorUserBuildSettings.development is on but the build options say release: untick Development Build in Build Settings");
        }

        private static void Build(string applicationId, BuildOptions buildOptions, string outputPath, string productName = null)
        {
            string savedId = null;
            string savedProduct = null;
            bool savedAab = EditorUserBuildSettings.buildAppBundle;
            try
            {
                CheckBuildPolicy(applicationId, buildOptions);
                EditorUserBuildSettings.buildAppBundle = false; // a ticked Build App Bundle would produce an .aab and fail below at "does not exist"
                ProjectSetup.AssertFeatures(); // refuse to build with the wrong OpenXR features
                WriteBuildInfo();
                savedId = PlayerSettings.GetApplicationIdentifier(UnityEditor.Build.NamedBuildTarget.Android);
                PlayerSettings.SetApplicationIdentifier(UnityEditor.Build.NamedBuildTarget.Android, applicationId);
                if (productName != null)
                {
                    savedProduct = PlayerSettings.productName;
                    PlayerSettings.productName = productName;
                }
                Directory.CreateDirectory(Path.GetDirectoryName(outputPath));
                if (File.Exists(outputPath)) File.Delete(outputPath);
                var opts = new BuildPlayerOptions
                {
                    scenes = new[] { QuestBuildConfig.ScenePath },
                    locationPathName = outputPath,
                    target = BuildTarget.Android,
                    targetGroup = BuildTargetGroup.Android,
                    options = buildOptions
                };
                BuildReport report = BuildPipeline.BuildPlayer(opts);
                // Restore at once: EditorApplication.Exit below may end the process before the finally block runs.
                PlayerSettings.SetApplicationIdentifier(UnityEditor.Build.NamedBuildTarget.Android, savedId);
                savedId = null;
                if (savedProduct != null) { PlayerSettings.productName = savedProduct; savedProduct = null; }
                EditorUserBuildSettings.buildAppBundle = savedAab;
                BuildSummary sum = report.summary;
                Debug.Log(QuestBuildConfig.Line("build", "result=" + sum.result + "|errors=" + sum.totalErrors + "|warnings=" + sum.totalWarnings + "|bytes=" + sum.totalSize));
                if (sum.result != BuildResult.Succeeded || sum.totalErrors > 0)
                    throw new QuestBuildException("build did not succeed: " + sum.result + ", " + sum.totalErrors + " error(s)");
                if (!File.Exists(outputPath)) throw new QuestBuildException("build reported success but " + outputPath + " does not exist");
                Debug.Log(QuestBuildConfig.Line("build", "ok|" + outputPath + "|applicationId=" + applicationId + "|development=" + ((buildOptions & BuildOptions.Development) != 0)));
                if (Application.isBatchMode) EditorApplication.Exit(0);
            }
            catch (Exception e)
            {
                Debug.LogError(QuestBuildConfig.Line("build", "FAILED " + e.GetType().Name + ": " + e.Message));
                if (Application.isBatchMode) EditorApplication.Exit(1);
                throw;
            }
            finally
            {
                // A desk-only or throwaway build must never leave the project on its id (or the reverse).
                if (savedId != null) PlayerSettings.SetApplicationIdentifier(UnityEditor.Build.NamedBuildTarget.Android, savedId);
                if (savedProduct != null) PlayerSettings.productName = savedProduct;
                EditorUserBuildSettings.buildAppBundle = savedAab;
            }
        }

        /// <summary>
        /// Writes "commit=<sha>[+dirty]" and "built_utc=<time>" to QuestBuildConfig.BuildInfoPath (a Resources file read at runtime and shown in the
        /// log and on a panel), so an APK on a headset can be tied to a commit. The file and its .meta are excluded from the dirty check, otherwise a
        /// second build would be stamped +dirty by the first. Keep both gitignored.
        /// </summary>
        private static void WriteBuildInfo()
        {
            string sha = Git("rev-parse --short=12 HEAD");
            string p = QuestBuildConfig.BuildInfoPath;
            // Pathspecs are relative to the working directory, which is the Unity project folder in batch mode.
            bool dirty = Git("status --porcelain -- . \":(exclude)" + p + "\" \":(exclude)" + p + ".meta\"").Length > 0;
            Directory.CreateDirectory(Path.GetDirectoryName(p));
            File.WriteAllText(p, "commit=" + sha + (dirty ? "+dirty" : "") + "\nbuilt_utc=" + DateTime.UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'") + "\n");
            AssetDatabase.ImportAsset(p);
        }

        private static string Git(string args)
        {
            var psi = new ProcessStartInfo("git", args) { RedirectStandardOutput = true, RedirectStandardError = true, UseShellExecute = false, CreateNoWindow = true };
            using (Process p = Process.Start(psi))
            {
                // Read stdout before stderr only works while stderr stays small; git status and rev-parse here print nothing large.
                string o = p.StandardOutput.ReadToEnd().Trim();
                string err = p.StandardError.ReadToEnd();
                p.WaitForExit();
                if (p.ExitCode != 0) throw new QuestBuildException("git " + args + " failed: " + err.Trim());
                return o;
            }
        }
    }
}
