# Desktop Friends

macOS menu bar app: animated 3D dogs walk along the bottom of the screen, react to petting,
and call out distracting sites. Personal hobby project that runs on a work laptop.

## Hard rules

- No network code at all: no analytics, telemetry, update checks or crash reporting.
- No third party Swift packages unless the owner says yes first.
- The only permission allowed is Automation (Apple Events) for browsers. Never Accessibility,
  Screen Recording, Input Monitoring, Full Disk Access, camera or mic. If a feature seems to
  need one, stop and ask.
- Read and write only the app's Application Support folder and bundled resources.
  (`DF_SNAPSHOT` writes PNGs to a folder you pass, but only debug builds read `DF_*` switches.)
- Assets: CC0 or CC BY only, recorded in `ASSETS.md` and shown in the About window.
- Budget with three dogs on Apple silicon: idle CPU under 2%, walking under 8%, RAM under 200 MB.
- Ask before adding dependencies, requesting permissions, downloading assets or changing scope.
- Writing style: simple words, no em-dashes (code comments, docs, commit messages).

## Build and run

Command Line Tools only (no Xcode): Swift 6.4, macOS 27 SDK. Blender 5.3 for assets.

| Command | What it does |
|---|---|
| `make run` | Debug build, wraps it into `build/DesktopFriends.app`, ad-hoc signs it, opens it |
| `make release` | Optimized build for daily use (ignores all `DF_*` switches) |
| `make test` | Unit tests (Swift Testing) |
| `make measure` | Optimized build, then CPU and memory per behavior (dog shows on screen) |
| `make assets` | Re-converts source models into `Resources/Models` with headless Blender |

Run with logs: `DF_DEBUG=1 build/DesktopFriends.app/Contents/MacOS/DesktopFriends`.
Developer switches (`DF_SPIKE_MODE`, `DF_SNAPSHOT`, ...) are listed in
`Sources/DesktopFriends/Support/DebugOptions.swift`.

## Layout

- `Sources/DesktopFriends/App`: SwiftUI entry point and menu bar.
- `Overlay`: `OverlayPanel` (the NSPanel), `StripView` (CAMetalLayer), `Strip` (one per display:
  frame loop, frame rate, click-through), `OverlayController` (strips per screen, mouse polling).
- `Render`: `StripRenderer` (RealityRenderer, camera, world to screen mapping), `Lighting`,
  `SnapshotRunner` (off-screen test renders).
- `Pets`: `PetDefinition` (pet.json and model.json), `PetModel` (load, recolor, skeleton),
  `PoseTrack` (animation frames), `PosePlayer` (crossfades plus procedural layer),
  `SpikeBrain` (M0 only; the state machine replaces it in M1).
- `Resources/Pets/<id>/pet.json`: one file per dog. `Resources/Models/<name>/`: converted
  `model.usdz` plus `model.json` (clip index, material order, joints).
- `assets-src/`: original downloads. `tools/`: Blender conversion and GLB inspection.
  `scripts/`: app bundling and measurement.
- `Tests/DesktopFriendsTests`: unit tests.

## Architecture notes

- **Rendering.** RealityKit's `RealityRenderer` draws into our own transparent CAMetalLayer.
  We run the frame loop (a CADisplayLink from the view), so we choose the frame rate:
  walking 30 fps, idle 15 fps, resting 0 (paused; a timer or a click wakes it).
  ARView and RealityView have no frame rate control.
- **Camera.** Orthographic, so a dog looks the same anywhere on a 5120 px wide strip.
  `OrthographicCameraComponent.scale` is half the visible height in meters (measured with a
  0.5 m cube, `DF_SNAPSHOT_CUBE=1`). 230 points per meter, 12 degree tilt.
  `StripRenderer.viewPoint(forWorld:)` maps world to strip points; it matched the rendered
  pixels exactly in M0.
- **Overlay.** One borderless, non-activating NSPanel per display at status bar level,
  on all Spaces and next to fullscreen apps. It ignores mouse events except while
  `NSEvent.mouseLocation` (polled 30 times a second near a strip, 4 otherwise) is over a pet.
  No global event monitors.
- **Clip strategy (M0 decision).** One USDZ per model with all clips end to end on one
  timeline (`tools/convert_pet.py`). RealityKit loads it as one
  `SampledAnimation<JointTransforms>`. We read the frames once, slice them by the time ranges in
  `model.json`, crossfade ourselves, add the procedural layer, and write `jointTransforms`
  every frame. RealityKit's animation player is not used. Reason: tail wag by mood, head
  look-at, ear perk and dangling legs must edit joints after the clips, and owning the
  sampling makes that simple and predictable. A missing clip can fall back to procedural poses.
- **Procedural rotations** are given in pet space (x forward, y up) and converted to each
  joint's parent space (`PetModel.rotate`), so they work on any rig.
- **Recolor** by material name. `model.json` lists material names in RealityKit's material
  order (checked in M0 by triangle counts per mesh part).
- **Data driven.** A new model means new files under `Resources/Models` plus a `pet.json`.
  No code changes. USD export renames joints like `Ear1.L` to `Ear1_L`; lookups handle that.
- **Converter gotcha.** Clips only key some bones, so the converter resets the pose before
  sampling each clip. Without that, legs kept the previous clip's pose.

## Decisions log

- M0: Deployment target macOS 15 (first release with RealityRenderer and the orthographic
  camera). This Mac runs macOS 27.2.
- M0: SwiftPM plus Makefile instead of XcodeGen and xcodebuild, because Xcode is not installed
  (owner picked this). `make test` passes the Swift Testing plugin path the CLT needs.
- M0: Base model is the Quaternius Shiba Inu (CC0). Backup: "Shiba Inu Doggy" by aaadragon
  (CC BY). Breeds are recolors of one base, with leg tweaks for the corgi in M4.
- M0: Source files came from Poly Pizza (Quaternius' own uploads) because the Google Drive
  link was over its download quota.
- Bundle ID `local.desktopfriends.DesktopFriends`, ad-hoc signing. Ad-hoc signatures change on
  every build, so macOS may ask for Automation permission again after rebuilds (M3).

## M0 measurements (one dog, laptop screen, RealityKit, release build)

| Case | CPU | Memory |
|---|---|---|
| Walking, 30 fps | 10.1% | 501 MB |
| Walking, 60 fps | 15.8% | 506 MB |
| Idle, 15 fps | 5.2% | 501 MB |
| Resting, drawing paused | 0.1% | 223 MB |
| Walking, RealityKit drawing off (`DF_RENDER_MODE=clear`) | 1.9% | 229 MB |

Memory steps (`DF_BENCH=1 DF_BENCH_ONLY=<n>`): app alone 15 MB, RealityRenderer init +150 MB,
model +32 MB, first frame +170 to +300 MB (smallest 260 x 200 px test: 367 MB total).
Off screen RealityKit needs only about 0.55 ms CPU per frame; on screen it costs about 9% more.
MSAA, tone mapping and image lighting off: no real change. Verdict: RealityKit cannot meet
the 200 MB budget. Open decision (status page item 4): own Metal renderer vs RealityKit.

## Known rough edges

- Hit testing uses the pet's bind pose bounds. Good enough for M0; M2 makes it tighter.
- Only the first screen gets a dog. Multiple displays and Dock handling come in M1.
- The About window with credits comes with Settings.
