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
Developer switches (`DF_SPIKE_MODE`, `DF_SNAPSHOT`, `DF_BENCH`, ...) are listed in
`Sources/DesktopFriends/Support/DebugOptions.swift`. Off-screen checks that need no screen
access: `DF_SNAPSHOT=/tmp/snap` (PNGs plus hit-area checks) and `DF_BENCH=1` (CPU and memory).

## Layout

- `Sources/DesktopFriends/App`: SwiftUI entry point, menu bar, `AppModel`.
- `Behavior`: `DogBehavior` (the state machine as plain logic: no rendering, no wall clock,
  seeded random numbers) and `DogController` (turns behavior into animation, facing, head turn,
  tail wag and position).
- `Overlay`: `OverlayPanel` (the NSPanel), `StripView` (CAMetalLayer), `Strip` (one per display:
  frame loop, frame rate, click-through, cursor), `OverlayController` (strips per screen, strip
  geometry, dogs moving between displays, mouse polling).
- `Support`: `Settings` (JSON in Application Support), `DebugOptions`.
- `Render`: `StripRenderer` (Metal renderer, camera, world to screen mapping), `Shaders`
  (Metal source, compiled at launch), `SnapshotRunner`, `Benchmark`.
- `Pets`: `PetDefinition` (pet.json and model.json types), `ModelData` (reads model.bin),
  `Pet` (one pet: rig facts, pose, placement, recolor, procedural poses, head turn, ground
  speed; `ModelAsset` holds GPU buffers), `JointPose` (pose math, skinning palette),
  `PoseTrack` (clip sampling), `PosePlayer` (plays pet.json states: clip crossfades,
  procedural poses blended on top, head turn, tail wag).
- `Resources/Pets/<id>/pet.json`: one file per dog. `Resources/Models/<name>/`: converted
  `model.json` (clip index, materials, joints) and `model.bin` (mesh, skin, animation frames).
- `assets-src/`: original downloads. `tools/`: Blender conversion and GLB inspection.
  `scripts/`: app bundling and measurement.
- `Tests/DesktopFriendsTests`: unit tests.

## Architecture notes

- **Rendering.** Our own small Metal renderer (`StripRenderer`), chosen in M0 after RealityKit
  measured far over budget (numbers below). GPU skinning in the vertex shader, soft lighting
  (wrapped key light, sky and ground fill, rim, a little sheen), 4x MSAA in memoryless targets
  (no memory cost on Apple silicon), a blob shadow, transparent background. One draw call
  per pet. Shaders are a Swift string compiled at launch (the Command Line Tools have no
  offline Metal compiler).
- **Frame loop.** A CADisplayLink from the view drives update and draw, so we choose the
  frame rate: walking 30 fps, idle 15 fps, resting 0 (paused; a timer or a click wakes it).
- **Camera.** Orthographic, so a dog looks the same anywhere on a 5120 px wide strip.
  230 points per meter, 12 degree tilt, ground line 12 pt above the strip's bottom edge
  (front paws dip about 10 pt when a dog turns to face you). `viewPoint(forWorld:)` maps
  world to strip points.
- **Overlay.** One borderless, non-activating NSPanel per display at status bar level,
  on all Spaces and next to fullscreen apps. It ignores mouse events except while
  `NSEvent.mouseLocation` (polled 30 times a second near a strip, 4 otherwise) is inside the
  pet's hit area. No global event monitors. Hit area: projected skinning joints padded by
  20 pt sideways and 10 pt up and down (covers every snapshot pose; M2 makes it tighter).
- **Model files.** `tools/convert_pet.py` (headless Blender) writes `model.json` plus
  `model.bin`: mesh in model space (meters, y up), 4 skin weights per vertex, inverse bind
  matrices, rest pose, and every clip's frames as parent-relative joint transforms. Joints
  are ordered parents first. Layout is documented at the top of the script.
- **Clip strategy (M0 decision).** All clips sit end to end on one timeline with a clip
  index of time ranges. `PoseTrack` samples a clip in whole frames, `PosePlayer` crossfades
  two clips, adds the procedural layer, and `Pet.setPose` computes the skinning palette
  (`global * inverseBind`). Nothing plays animations for us, so tail, head and ear control
  sit cleanly on top, and a missing clip can fall back to procedural poses.
- **Procedural rotations** are given in pet space (x forward, y up, z to the pet's right) and
  converted to each joint's parent space (`Pet.rotate`), so they work on any rig.
- **States in pet.json.** `states` maps each behavior animation (idle, lookAround, sniff, walk,
  run, sit, lie, sleep, happy, bark, alert, dragged, falling) to a clip, an optional part of it
  (`from`/`to` seconds), `loop`, `speed`, and an optional procedural `pose`. A test checks every
  pet defines every animation the behavior can ask for.
- **Procedural poses** (`poses` in pet.json) are joint turns in pet space blended over a clip.
  The Quaternius rig drives the paws with separate IK bones on the ground, so `bones.feet`
  pairs each paw with its leg: in a pose the paw follows the leg, then the pet is shifted so
  the lowest paw is back at standing height. Sit, lie and sleep were tuned with
  `DF_SNAPSHOT_STATES=idle,sit,sit+look,lie,sleep` (leg angles worked out from the rest joint
  positions, see the M1 notes in git history).
- **Ground speed.** Walk and run speeds come from the clips: planted paws in an in-place cycle
  slide back at exactly the speed the pet should move (`ModelData.groundSpeed`). Shiba: walk
  0.33 m/s, run 1.09 m/s. `walkSpeed` or `runSpeed` in pet.json override it.
- **Behavior.** `DogBehavior` is a state machine over `DogState` (idle, wander, run, sit, lie,
  sleep, lookAtCursor, happy, bark, alert, dragged, falling). Autonomous flow: idle picks wander
  (most), run (zoomies), sit or lie by personality; walks end in idle or sit; sit leads to idle
  or lie; lie leads to sleep when tired or at night. Energy drains in about 20 minutes awake
  (2.5x faster 22:00 to 06:00, faster when running or after 30 minutes without interaction)
  and refills while sleeping. Events: cursor near (curious dogs stop and watch, then return to
  their posture), click (sit and look at you; wakes a sleeper), double click (bark), petted
  (happy), drag and drop (dragged, falling, lands happy), watcher alert on and off. Each state
  sets its frame rate: 30 moving, 15 idle and sitting, 10 lying, 6 sleeping; 30 while poses
  still blend. `DF_FORCE_STATE` holds one state for measurements.
- **Strips and the Dock.** Default ground is the top of the Dock (`visibleFrame.minY`, which
  also leaves out a Dock on the side). The strip reaches 12 pt below the ground line, into the
  Dock, so front paws are not cut off when a dog turns to face you. Option "Walk on Screen
  Edge" (menu) uses the bottom of the screen instead. Dogs keep 0.45 m from strip ends,
  except ends that touch another display (side by side, heights overlapping): there they walk
  across and are handed to that display's strip at the same desktop spot
  (`OverlayController.transferX`). Dogs on a display that goes away drop in on the main one.
- **Settings** are JSON in `~/Library/Application Support/DesktopFriends/settings.json`
  (not UserDefaults). Missing keys keep defaults.
- **Recolor** by material name: `model.json` lists materials (with default colors) in the
  order of the material number stored per vertex; `pet.json` overrides by name.
- **Data driven.** A new model means new files under `Resources/Models` plus a `pet.json`.
  No code changes.
- **Converter gotchas.** Clips only key some bones, so the converter resets the pose before
  sampling each clip (otherwise legs kept the previous clip's pose). The glTF importer adds
  an "Icosphere" bone-shape mesh; it is turned off (`disable_bone_shape`).

## Measurements (one dog, laptop screen, release build, `make measure`)

| Case | RealityKit (M0 spike) | Own Metal renderer |
|---|---|---|
| Walking, 30 fps | 10.1% CPU, 501 MB | 2.0% CPU, 176 MB |
| Walking, 60 fps | 15.8%, 506 MB | 4.1%, 181 MB |
| Idle, 15 fps | 5.2%, 501 MB | 1.1%, 177 MB |
| Resting, drawing paused | 0.1%, 223 MB | 0.0%, 34 MB |

M1, one dog per state (`make measure`): walking (30 fps) 2.4% CPU, idle and sitting (15 fps)
1.5%, lying (10 fps) 1.0%, sleeping (6 fps) 0.8%, about 176 MB in every state.

Memory note: on this Mac the first Metal command a process sends (even a plain clear, no
drawing) raises its footprint from about 4 MB to 148 MB. That is GPU driver memory, the same
for any app that draws with the GPU, and it is freed after a while with no GPU work (hence
34 MB when resting). Our renderer adds about 25 MB on top. Off screen the Metal renderer needs
about 0.07 ms of CPU per frame (RealityKit: 0.55 ms), and three dogs cost about the same as one.

## Decisions log

- M0: Deployment target macOS 15. This Mac runs macOS 27.2.
- M0: SwiftPM plus Makefile instead of XcodeGen and xcodebuild, because Xcode is not installed
  (owner picked this). `make test` passes the Swift Testing plugin path the CLT needs.
- M0: Base model is the Quaternius Shiba Inu (CC0). Backup: "Shiba Inu Doggy" by aaadragon
  (CC BY). Breeds are recolors of one base, with leg tweaks for the corgi in M4.
- M0: Source files came from Poly Pizza (Quaternius' own uploads) because the Google Drive
  link was over its download quota.
- M0: Own Metal renderer instead of RealityKit (owner picked 4A): RealityKit could not get under
  the memory budget. Model files are our own binary format instead of USDZ.
- M0: Look is "smooth and round" (owner picked 5C): smooth shading plus one subdivision level,
  11,700 triangles per dog.
- Bundle ID `local.desktopfriends.DesktopFriends`, ad-hoc signing. Ad-hoc signatures change on
  every build, so macOS may ask for Automation permission again after rebuilds (M3).

- M1: Sit, lie and sleep are procedural poses on the Idle clip (the model has no clips for
  them). The end of the "Death" clip (lying on its side) was the other sleep option; the
  procedural sleep (head down, legs folded) read better.

## Known rough edges

- Hit area is a padded rectangle around the joints. M2 makes it tighter.
- Hover cursor, petting, dragging and hearts are M2; the behavior already handles their events.
- Moving between displays is unit tested but not yet tried with a real second display.
- Idle at 15 fps costs 1.5% for one dog; three dogs share one draw pass, so M4 should land
  near 2%. If not, idle can drop to 12 fps.
- The About window with credits comes with Settings.
