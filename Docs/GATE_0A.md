# Gate 0A Debug Prototype

This is a **local diagnostic prototype**, not a release or distributable build. It bundles only original procedural placeholder art. Supplied Riot-related files are neither copied nor loaded.

## Build and run

```sh
swift test
./Scripts/run_debug.sh
```

The menu-bar accessory (`🍄`) creates one transparent, nonactivating, click-through panel per display. A green procedural mushroom and cyan original scan ring animate near each screen center. Ordinary applications must remain clickable.

The placeholder runs an accelerated six-second **plant → hide → reveal** loop. **Arm one-shot center click action** enables a separate Debug active tap only for the center mushroom bounds: rejected clicks pass through; one accepted left-down/up pair is consumed, flashes the Lens ring, then disarms.

## Provisional platform contract

- The SwiftPM manifest currently uses macOS 14 only as a local compiler floor. U1 is unconfirmed, so this is not a supported deployment-target claim.
- Overlay visibility on All Spaces/full-screen, mixed-scale displays, Input Monitoring/Accessibility prompts, cursor suppression, and click routing remain host-specific manual checks.
- The passive listen-only observer and active suppression/click taps are separate services and permissions are diagnosed independently.
- `Scripts/inventory_glb.py` records read-only scene/node/mesh/skin/animation channel+sampler/accessor/material/texture/image/buffer metadata. It does not extract, copy, convert, or authorize distribution.

## Privileged cursor feasibility check

The active event tap is intentionally not exercised unattended.

1. Choose **Request Input Monitoring Permission…** to verify passive global-pointer observation access, then choose **Request Accessibility Permission…** for the separate active tap. Grant the built binary in **System Settings → Privacy & Security** and relaunch if required.
2. Choose **Suppress real cursor in 3 seconds (2s)**.
3. Make Finder, Safari, or another app frontmost and keep moving the physical pointer.
4. Record the frontmost app and Console category `cursor` timestamps. The pointer must remain stationary for `2.0s ±200ms`, then resume. Down/up events must not be swallowed.
5. Repeat while dragging. U7 is unresolved, so this spike suppresses move/drag events while always passing down/up.
6. Quit normally during suppression, then repeat with force termination. Input must resume; forced termination relies on macOS removing the process-owned event tap.
7. Confirm clicks pass through the overlays on every display and after switching Spaces.

If real movement is not suppressed while another app stays frontmost, Gate 0A is blocked. A visual-only cursor is not a fallback.

## Safety and limits

- Only move/drag events can be discarded before a monotonic two-second deadline.
- Reentrant triggers cannot extend the deadline.
- Tap disablement releases first, then performs one bounded re-enable attempt.
- The C callback's atomic monotonic deadline is the independent safety release: movement passes as soon as that deadline expires even if Swift's control plane is delayed. The main-queue `deadline + 100ms` watchdog is control-plane telemetry and state reconciliation, not the primary input-restoration mechanism.
- Normal quit disables the tap and removes its run-loop source.
- Build success does not prove privileged foreground-independence, timing, process-death behavior, Spaces, or multi-display behavior; manual evidence is required.
- Placeholders are not final game assets. Gameplay, production renderer selection, conversion, packaging, and distribution are excluded. U1–U12 and Gate 0B remain open.
