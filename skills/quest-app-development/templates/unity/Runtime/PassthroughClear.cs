// TEMPLATE: copy to <unity project>/Assets/<YourApp>/Runtime/PassthroughClear.cs next to the other runtime templates.
// Rename: namespace Quest.Runtime if you like (ProjectSetup.BuildScene adds it by that name; change both).
// Explained in references/meta-sdk-gotchas.md and references/project-setup-and-build.md (passthrough is an underlay).
//
// Passthrough shows only where the eye buffer alpha is 0, so the eye cameras must clear to SolidColor (0,0,0,0). OVRCameraRig builds its eye
// cameras itself (core-210.0.0 Scripts/OVRCameraRig.cs:42,244,691) and can recreate or reconfigure them, so set the clear at run time too.
// This component retries each frame until it finds the cameras under the rig, applies the clear, then keeps re-applying it once a second
// (cheap) so a rig rebuild cannot silently turn passthrough black. Put it on the OVRCameraRig object.
// Compiled 2026-12-13 against the Unity 6000.3.30f1 reference assemblies; not run on a headset (UNVERIFIED on device: that Meta ever rebuilds
// the cameras after start; if passthrough is black, check the eye cameras' clear flags in the Inspector at run time).

using UnityEngine;

namespace Quest.Runtime
{
    [DisallowMultipleComponent]
    public sealed class PassthroughClear : MonoBehaviour
    {
        private float _nextCheck;

        private void Update()
        {
            if (Time.unscaledTime < _nextCheck) return;
            Camera[] cams = GetComponentsInChildren<Camera>(true);
            _nextCheck = Time.unscaledTime + (cams.Length == 0 ? 0f : 1f); // no cameras yet: retry next frame
            foreach (Camera cam in cams)
            {
                if (cam.clearFlags != CameraClearFlags.SolidColor) cam.clearFlags = CameraClearFlags.SolidColor;
                if (cam.backgroundColor != Color.clear) cam.backgroundColor = Color.clear;
            }
        }
    }
}
