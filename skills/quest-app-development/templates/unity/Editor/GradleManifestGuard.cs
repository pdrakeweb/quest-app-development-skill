// TEMPLATE: copy to <unity project>/Assets/<YourApp>/Editor/GradleManifestGuard.cs next to the other three Editor templates.
// Rename: namespace Quest.Build (shared by all four Editor files). The permissions to strip and the required list come from QuestBuildConfig
// (ProjectSetup.cs): StripPermissions, RequiredPermissions, AssertRequiredInGradleManifests. Explained in references/project-setup-and-build.md
// (section 7, "The Auto INTERNET trap").
//
// Why this exists (verified in the first real build of the reference app, 2026-12-12): PlayerSettings.Android.forceInternetPermission = false is
// Unity's "Auto" mode, not "never". Unity still adds INTERNET when managed code references networking APIs, and Meta's packages do, so the
// generated unityLibrary/src/main/AndroidManifest.xml held INTERNET although the project template had none.
// After Unity and Meta finish the Gradle project (Meta's OVRGradleGeneration runs at callbackOrder 99999: core-210.0.0 Editor/OVRGradleGeneration.cs:89),
// this hook removes each stripped permission from the library manifest and adds a tools:node="remove" rule to the launcher (application) manifest,
// so an AAR that declares it is dropped at manifest merge too.
// The result is checked on the APK itself by scripts/unity-build.ps1 -Build and scripts/install-and-launch.ps1 (aapt2). Never trust this hook alone.
// Meta wraps its own hook in "#if UNITY_ANDROID" (core-210.0.0 Editor/OVRGradleGeneration.cs:76-80). This file does the same: the editor define
// follows the active build target, so with a non-Android active target the type is simply absent. (UnityEditor.Android needs the Android module.)
#if UNITY_ANDROID

using System.IO;
using System.Xml;
using UnityEditor.Android;
using UnityEditor.Build;
using UnityEngine;

namespace Quest.Build
{
    internal sealed class GradleManifestGuard : IPostGenerateGradleAndroidProject
    {
        private const string AndroidNs = "http://schemas.android.com/apk/res/android";
        private const string ToolsNs = "http://schemas.android.com/tools";

        public int callbackOrder => 100000; // above Meta's 99999

        public void OnPostGenerateGradleAndroidProject(string path)
        {
            if (!BuildGuard.CurrentBuildIsDataHolding)
            {
                Debug.Log(QuestBuildConfig.Line("build", "manifest-strip=skipped (desk-only Development build)"));
                return;
            }
            string libManifest = Path.Combine(path, "src", "main", "AndroidManifest.xml");
            string launcherManifest = Path.Combine(path, "..", "launcher", "src", "main", "AndroidManifest.xml");
            if (!File.Exists(libManifest)) throw new BuildFailedException("generated library manifest not found: " + libManifest);
            if (!File.Exists(launcherManifest))
                throw new BuildFailedException("generated launcher manifest not found: " + launcherManifest + " (Unity changed the Gradle layout; update GradleManifestGuard)");

            int removed = 0;
            foreach (string permission in QuestBuildConfig.StripPermissions)
            {
                removed += RemovePermission(libManifest, permission);
                AddRemoveRule(launcherManifest, permission);
            }
            if (QuestBuildConfig.AssertRequiredInGradleManifests) AssertRequired(libManifest, launcherManifest);
            Debug.Log(QuestBuildConfig.Line("build", "manifest-strip=done|library_entries_removed=" + removed));
        }

        private static int RemovePermission(string file, string permission)
        {
            var doc = new XmlDocument { PreserveWhitespace = true };
            doc.Load(file);
            int n = 0;
            foreach (XmlElement e in Permissions(doc))
            {
                if (e.GetAttribute("name", AndroidNs) != permission) continue;
                e.ParentNode.RemoveChild(e);
                n++;
            }
            if (n > 0) doc.Save(file);
            return n;
        }

        private static void AddRemoveRule(string file, string permission)
        {
            var doc = new XmlDocument { PreserveWhitespace = true };
            doc.Load(file);
            XmlElement root = doc.DocumentElement;
            if (root == null || root.Name != "manifest") throw new BuildFailedException("no <manifest> root in " + file);
            foreach (XmlElement e in Permissions(doc))
            {
                if (e.GetAttribute("name", AndroidNs) != permission) continue;
                if (e.GetAttribute("node", ToolsNs) == "remove") return; // already present
                e.ParentNode.RemoveChild(e); // a plain entry in the app manifest is replaced by the remove rule
            }
            if (string.IsNullOrEmpty(root.GetAttribute("xmlns:tools"))) root.SetAttribute("xmlns:tools", ToolsNs);
            XmlElement rule = doc.CreateElement("uses-permission");
            rule.SetAttribute("name", AndroidNs, permission);
            rule.SetAttribute("node", ToolsNs, "remove");
            root.AppendChild(rule);
            doc.Save(file);
        }

        /// <summary>
        /// UNVERIFIED (added in this template, not in the reference app): fails when a required permission is in neither generated manifest.
        /// Turn it off (QuestBuildConfig.AssertRequiredInGradleManifests) if a required permission is only added at manifest merge from an AAR.
        /// </summary>
        private static void AssertRequired(string libManifest, string launcherManifest)
        {
            var present = new System.Collections.Generic.HashSet<string>();
            foreach (string file in new[] { libManifest, launcherManifest })
            {
                var doc = new XmlDocument();
                doc.Load(file);
                foreach (XmlElement e in Permissions(doc))
                    if (e.GetAttribute("node", ToolsNs) != "remove") present.Add(e.GetAttribute("name", AndroidNs));
            }
            foreach (string p in QuestBuildConfig.RequiredPermissions)
                if (!present.Contains(p)) throw new BuildFailedException("required permission missing from the generated Gradle manifests: " + p);
        }

        private static XmlElement[] Permissions(XmlDocument doc)
        {
            XmlNodeList list = doc.GetElementsByTagName("uses-permission");
            var arr = new XmlElement[list.Count];
            for (int i = 0; i < list.Count; i++) arr[i] = (XmlElement)list[i];
            return arr;
        }
    }
}
#endif
