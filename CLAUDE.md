# Desktop Friends

macOS menu bar app: animated 3D dogs walk along the bottom of the screen, react to petting,
and call out distracting sites. Personal hobby project.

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
| `make run` | Debug build, wraps it into `build/DesktopFriends.app`, signs it, quits a running copy, opens it |
| `make release` | Optimized build for daily use (ignores all `DF_*` switches) |
| `make test` | Unit tests (Swift Testing) |
| `make measure` | Optimized build, then CPU and memory per behavior (dog shows on screen) |
| `make assets` | Re-converts source models into `Resources/Models` with headless Blender |

Run with logs: `DF_DEBUG=1 build/DesktopFriends.app/Contents/MacOS/DesktopFriends`.
Developer switches (`DF_SPIKE_MODE`, `DF_SNAPSHOT`, `DF_BENCH`, ...) are listed in
`Sources/DesktopFriends/Support/DebugOptions.swift`. Off-screen checks that need no screen
access: `DF_SNAPSHOT=/tmp/snap` (PNGs plus hit-area checks) and `DF_BENCH=1` (CPU and memory).

## Layout

- `Sources/DesktopFriends/App`: SwiftUI entry point and menu (`DesktopFriendsApp`), `AppModel`
  (glue between overlay, watcher, focus timer, stats, settings), `SettingsView` (settings and
  stats window).
- `Behavior`: `DogBehavior` (the state machine as plain logic: no rendering, no wall clock,
  seeded random numbers) and `DogController` (turns behavior into animation, facing, head turn,
  tail wag and position).
- `Overlay`: `OverlayPanel` (the NSPanel), `StripView` (CAMetalLayer), `Strip` (one per display:
  frame loop, frame rate, click-through, cursor), `OverlayController` (strips per screen, strip
  geometry, dogs moving between displays, mouse polling).
- `Watcher`: `WatcherConfig` (lists, schedule, timings), `DistractionMatcher` (pure matching),
  `EscalationEngine` (pure timing, plus `SnoozeState`), `BrowserReader` (AppleScript, the only
  Apple Events use), `WatcherController` (frontmost app, 1 s tick, stats, return greeting).
- `Stats`: `StatsStore` (per day JSON), `FocusTimer` (pure countdown).
- `Support`: `Settings` (JSON in Application Support), `SoundPlayer`, `DebugOptions`.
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
- **Behavior.** `DogBehavior` is a state machine over `DogState` (idle, wander, run, sit, lie, sleep,
  lookAtCursor, happy, bark, alert, dragged, falling). Rewritten 2026-12-30, because the dogs walked too much,
  turned back all the time and looked alike. A dog stays in one posture for a long block; which one comes
  next follows the shares in `habits` (weight = share / typical length). Inside a block `pickLook` changes the
  look (plain, or one of the pet's `quirks`). Walks come from the dog's own timer (`walkIn`), go toward
  something (cursor, friend, favorite spot, or further the same way), wait when another dog is walking (80%),
  almost never turn back within 20 s (3% change their mind), and start with a turn on the spot. Energy drains in about 20 minutes awake and
  refills while sleeping; tired dogs and night mean more sleep. Events: cursor near (by curiosity, 0 = never),
  click, double click, petted, drag and drop, watcher alert. Each state sets its frame rate: 30 moving, 15 idle
  and sitting, 10 lying, 6 sleeping. `DF_FORCE_STATE` holds one state for measurements.
- **Dogs' Energy** (owner's option): `settings.dogsEnergy`, active or chill (default, owner's choice). Each pet.json has `habits` for both:
  shares per posture, walks per 10 min, distance, legs, trot share, zoomies per hour, pace, calm (block length). The
  shares are weights, tuned until the simulated day came out right, so they are not the final percentages.
- **Quirks** in pet.json: a look inside a posture with weight, seconds, `face` (0 side on, 0.6 usual, 2.75 facing you,
  -1.9 back to you), `gaze`, `wag`, `rest` (pause before it repeats), `quick` (30 fps). The direction is picked per block.
- **Pace.** `DogLook.pace` slows the walk clip and the ground speed together, so paws do not slide. `PosePlayer.tempo`
  gives each dog its own speed for everything in place, so two dogs never breathe in step.
- **Breed characters (owner's wish).** Shiba: chillest, ignores the cursor. Golden: sits facing you and smiles
  (`smile`), gives a paw, seeks company. Corgi: busiest, shows its back and wiggles (`wiggle`), sploots (`sploot`).
- **Checking behavior.** `DogDayTests` simulates 8 hours of the three real dogs and prints a DAY line per dog.
  `DF_SNAPSHOT=<folder> DF_SCENE=60` films them living together with the real behavior (options in `SnapshotRunner`).
- **Strips and the Dock.** Default ground is the top of the Dock (`visibleFrame.minY`, which
  also leaves out a Dock on the side). The strip reaches 12 pt below the ground line, into the
  Dock, so front paws are not cut off when a dog turns to face you. Option "Walk on Screen
  Edge" (menu) uses the bottom of the screen instead. Dogs keep 0.45 m from strip ends,
  except ends that touch another display (side by side, heights overlapping): there they walk
  across and are handed to that display's strip at the same desktop spot
  (`OverlayController.transferX`). Stacked displays (one above the other) count as side by side
  too (`stackedNeighbor`, owner's choice): the dog walks fully out of view at either end and
  comes in at the opposite end of the other display. Dogs on a display that goes away drop in on the main one.
- **Settings** are JSON in `~/Library/Application Support/DesktopFriends/settings.json`
  (not UserDefaults). Missing keys keep defaults.
- **Recolor** by material name: `model.json` lists materials (with default colors) in the
  order of the material number stored per vertex; `pet.json` overrides by name.
- **Data driven.** A new model means new files under `Resources/Models` plus a `pet.json`.
  No code changes.
- **Converter gotchas.** Clips only key some bones, so the converter resets the pose before
  sampling each clip (otherwise legs kept the previous clip's pose). The glTF importer adds
  an "Icosphere" bone-shape mesh; it is turned off (`disable_bone_shape`).

## Our own dogs (from scratch, started 2026-12-29)

- The owner did not like the free model's animation, so we make our own dogs with code. First one:
  a fat Corgi (`Resources/Pets/corgi`, in the app since 2026-12-29; the old recolored one is in git before that). Owner's taste: natural
  proportions, short muzzle, small ears, tiny tail, closed soft smile most of the time, tongue
  out only sometimes. Always show pictures or videos and ask before settling on a look.
- `make corgi` (or `make dog-<name>`) builds one in two steps. `tools/dogs/breeds.py` has each
  breed's proportions and colors, `shape.py` has the body as math (signed
  distance functions), paint, bones and bone weights; `mesh.py` turns that into a light mesh
  (about 52,000 triangles, 10 to 15 s, cached in `build/<name>-mesh.npz`); `motion.py` poses the bones for every
  frame and writes the model files (1 s, so movement is quick to tune).
- The mouth is sculpted closed and the jaw bone opens it. The other way around left a dark gap,
  a short chin and folds, which looked like an old person without teeth from the side.
- Movements are plain functions of time in
  `motion.py` (`idle`, `walk`, `run`, `sit`, `lie`, `sleep`, `bark`, `happy`, ...); legs are solved
  from where the paws should be, so paws do not slide. `follow` adds ears, belly and tongue that
  lag and bounce (small springs). Resting poses are lowered until the body touches the floor.
- Tongue: clips keep the mouth shut (except running, happy, bow, held, giving a paw). `PantRhythm` decides when a dog
  pants and how the mouth moves; `PosePlayer.addPanting` lays it over the current clip (joints in `bones.mouth`, open
  pose from the `Pant` clip). When: random stretches in `personality.pantSeconds` (Golden varies most, then Corgi, then
  Shiba, owner's order), share from `panting` or a quirk's `pant`, more after a run (`warmth`), never while walking.
  How: breaths in groups of similar ones that glide in speed and depth, tip trails the jaw, the tongue hangs from
  gravity (`Pet.headRoll`), lolls to a side, belly and head breathe along, short freezes, nose licks. 24 fps while the mouth
  is open. The tongue is either in or out: half way it sticks through the lip. Two earlier fixed loops felt "algorithmic".
- Second one: a slim black and tan Shiba (`Resources/Pets/shiba`, in the app since 2026-12-29).
  Same bones and movements; `breeds.py` sets its step length and sitting angle, and `TALL` (how
  much longer its legs are than the Corgi's) moves paws and nose where needed. 
- Shiba look comes from the owner's photos: black almost everywhere, light color only on the muzzle
  sides, cheek edges, throat and two chest patches, tan lower legs, lean body, sturdy legs and
  paws. When it sits or lies, the back feet lie flat up to the heel (`flat`, `HEEL` in breeds.py);
  upright feet tore the skin, because long legs have no room to fold under a slim body.
- Breeds move differently: `STYLES` in `motion.py` replaces or adds clips per breed (all have a `Trot`). The
  Shiba folds its ears out sideways when happy ("airplane ears"), gives side-eye, pants
  little, complains when held, sleeps curled up, and sometimes cleans a paw like a cat when it sits (a quirk, state `sitHabit`).
- Third one: the Golden (`Resources/Pets/golden`, since 2026-12-29). Big tufts are in the shape
  (`feathers`), the fine combed hair is drawn per pixel by the shader (`hairStrands`), which costs no
  memory. Sculpted strands looked like wrinkled skin and belly tufts like teats: do not retry that.
  Material 1 is "Hair" (paint alpha = hair length), 2 is "Mouth" (no edge light). Hanging ears swing
  on slower springs. It pants most of the time, offers a paw when it sits, and likes being held.
- The old Quaternius model is not used by any dog now. It stays in the repo for the model tests, and
  `bundle.sh` leaves it out of the app. Procedural poses (`poses`) still work but no pet uses them.
- 2026-12-30: the owner rejected that Golden and found that Shiba too round (both reused the Corgi's long
  body). Both were rebuilt with real proportions and are in the app since 2026-12-30. The two bullets above
  describe behavior that still holds; their old shapes in `breeds.py` and `shape.py` are not used anymore
  (only the Corgi is built from there).
- `tools/dogs/anatomy.py` builds the Shiba and the Golden: shape, face, colors, bones, weights. Unit: shoulder
  height = 1. Body and head are outlines (top line, bottom line, width per x), legs, neck and tail are
  tapered chains, with little blending. `LOOKS` holds each dog's colors and pose settings.
  The owner wants a GPT-6.3-Astra review after every pass; those are in `docs/reviews/`.
- Owner's notes on these two: thighs come down lower; Shiba look is approved; Golden needs a little hair and
  color gradient (not smooth, not hairy), a smile like the photos (lips in two curves, corners up, narrow
  jaw, big tongue), and full, almost straight back legs. Its tail hangs (`SIT_TAIL`, `LIE_TAIL`, `HAPPY_TAIL` lift it).
- Corgi shape notes from the owner: face a soft wedge (not a circle, not a fox), full round glutes with a crease, orange coat.
- The Corgi got the same finish on 2026-12-30 (hair, eyes, nose, lips, finer mesh), still built by `shape.py` and `breeds.py`.
- Details: finer grid (`GRID`) worked out only near the surface, 52,000 triangles. The head is tilted, so eyes
  and lids go through `level`. Shut lids grow a little to cover the rim of the eye and are painted like the fur
  where they rest. Fur shines less than smooth skin (`dull` in the shader). `streaks` paints soft tone changes
  along the hair. `JAW_SLIM` narrows the lower jaw as it opens.
- Skin rules that stopped tearing: left and right legs never touch (a gap in `legs`), trunk skin never follows the
  lower leg bones, the belly tucks in when sitting (`SIT_BELLY`), and the curl keeps the elbows in (`CURL_PAWS`).
- To try a look without touching the app: `make dog-shiba MODELS=<relative folder>` and `DF_RESOURCES`.
- Eyes of the Golden and the Corgi (2026-12-30, `IRIS_LIGHT` in their settings turns this on; the Shiba keeps plain dark
  eyes): `eyeball` in `mesh.py` paints iris, round pupil, dark ring and lid shadow; `liner` is the dark rim, a band on the
  skin that fades into the fur (`RIM_WIDTH`; too strong looks like makeup). The rim has its own bone (`Rim`) and sinks
  away when the eye shuts. The Golden also has `Plug` (fur that fills the socket when shut) and `Lash` (the line of a
  sleeping eye), because its fur is too steep next to the nose for the lids. The side axis must point outward on both eyes.
- Golden's face from the front (2026-12-30; it faces the owner most, so this view matters most). Before it was a pale, smooth
  mask with two dark eyes. `face` in `GOLDEN` turns it on: shape in `Dog.skull` (lip pads, brows, cheeks that taper to the chin),
  paint in `golden_face` (gold head, cream only around nose and lips, darker fur around the eyes, light brows, fold beside the
  muzzle). Shadows are placed as seen from the front (`seen`): points given in 3D end up inside the head and do not show.
  Material 3 "Face" is short hair that fans out from the nose (`faceStrands`, center `faceCenter` in model.json). Once an
  eye is shut its lids sink behind `Plug`, and a line is drawn: `Lash` (blink, sleep) or `Joy` (happy arch).
- Golden's ears (2026-12-30) are parts of their own (`path` in `ear`, `Dog.leaf`, `EAR_PARTS`), with two bones each (`Ear`, `Ear2`).
  When they were one skin with the cheeks, a swing pulled the cheek along like melted plastic. `follow` hangs each half on a
  soft spring, lets gravity pull when the head tilts, and stops them at the head. The owner's favorite expression is one photo
  of a Golden: head tilted, nose up a little, small relaxed eyes, big smile, warm honey fur. `pantNod` tips the nose up only
  while the mouth is open (with the mouth shut it looks like a frown).
- Lying (Shiba and Golden, `LIE` in their settings, used by `lie_pose`): elbows on the floor under the shoulders, forearms flat ahead,
  back legs folded in a Z with a full thigh, foot flat. Before, the back paws were too far ahead (thigh like a tube) and the
  elbows floated. `Pet.look` tips the head up at most 0.28 rad: further up, a shut mouth looks like a frown.
- Face bones: `Jaw`, `Tongue1/2`, `LidTop`, `LidLow` per eye (blink closes the top lid, a happy
  squint raises the low one, `joy` closes the eyes in an upward curve), `Ear.L/R`. Color is painted per vertex, alpha is gloss (eyes, nose).
- Model format is now DFM2: 56 bytes per vertex, the last 4 are painted color and gloss.
- `states.<name>.intro` in pet.json plays a clip once before the state's own clip (sitting down);
  `introAfter` picks one by the state before (`SitUp` when idle follows sit).
- `scripts/film.sh corgi out.mp4 "walk@-0.4:4,sit@-0.7:6"` films a pet with the app's renderer
  (needs ffmpeg). `tools/spikes/corgi_look.py` is the look study with all earlier versions.
- Measured with three new Corgis on two displays (laptop and 5120 px monitor), optimized build:
  walking 2.5% CPU, idle 1.4%, running 2.4%, sleeping 0.6%, 199 to 202 MB (old dogs in the same
  setup: 192 to 196 MB). Memory is right at the 200 MB budget, so watch it when more own models
  are added.
- Live check with the rebuilt Shiba and Golden plus the Corgi, laptop and 5120 px monitor: 211 to 212 MB, 1.8% CPU
  idle, 2.8% walking. The dogs before them measured 206 to 211 MB in the same setup, so most of it is the big
  screen. Over the 200 MB budget; the owner accepted it (item 39). With the calmer behavior, finer Corgi, smooth panting and new eyes: 217 to 219 MB, 1.8 to 2.8% CPU.
  With the new Golden face: 226 to 227 MB, 2.5 to 3.0% (the version before, measured in between: 219 to 224 MB, 2.1 to 2.9%). With separate ears: 227 MB, 2.2 to 2.7%.
  Model files are memory mapped: vertices, triangles and frames are read from the file, not copied.
- `personality.bounce` must stay 0 for our own dogs: it lifts the whole dog, paws included.
- To measure without touching the owner's settings or stats, run the optimized binary with
  `CFFIXED_USER_HOME=<temp folder>` and a settings.json that turns the watcher off.

## WhatsApp stickers (Corgi, 2026-12-30)

- `tools/stickers/make.sh` builds the pack "Byul the Corgi" (owner's name for it), `stickers/Byul-the-Corgi.wastickers` (output folder, not in git) and checks WhatsApp's rules. `poses.py` has the movements
  (run by `motion.py` through `CLIPS`), `sticker.swift` fits, bounces and outlines the frames, `pack.sh` writes WebP files.
- Owner's taste: no text, almost no symbols, the Corgi's own face and body must show the feeling. The first version (text, hearts,
  anger marks, drawn faces) felt "too generic, too AI, too standard".
- `act` in `poses.py` gives the face more than the app has: gaze, eye size, slanted upper lid (one clean cap over the rim), brows,
  mouth corners, drooping ears, wink. The app's own Corgi is not changed.

## M2 to M5 notes

- **Touch (Strip).** Mouse down on a dog starts a gesture: no movement is a click (sit and
  look; double click barks), sideways movement is petting (coming back 10 pt from the farthest
  point is one stroke: `.petted`, a heart, happiness up), pulling up 14 pt (or 40 pt while
  petting) picks the dog up. While a dog is held or falling the panel grows to the top of the
  screen (bottom edge fixed, so world positions do not move), then shrinks back.
- **Whole dog visible.** We look down a little, so legs stretched toward the viewer are drawn lower and were cut off at the strip's
  bottom (worst without a Dock, where nothing is free below the ground line). `StripRenderer.keepInView` moves such a dog back
  (`position.z`), which is up on the screen, just enough. It uses `HitCapsule.corners`, the real outermost vertices.
- **Carrying to another display.** The strip where the mouse went down gets all events until the
  button goes up. It asks `OverlayController.carry` which display is under the cursor; the dog is
  handed to that strip, which grows and holds it. Works for side by side and stacked displays.
  Treats and balls land on the main display,
  or on another one if no dog is on the main one (`playStrip`).
- **Overlap.** Each pet draws in its own depth slice (`Pet.drawOrder`, sorted in
  `StripRenderer`), so one dog is fully in front of another. A picked up dog comes to the front.
- **Cursor.** Open and closed hand are set both directly and from `cursorUpdate` (tracking area
  with `.activeAlways`). Not confirmed on a real screen yet (status item 10a); macOS may ignore
  cursor changes from an app that is not active.
- **Hit shape.** `ModelData.hitCapsules`: per joint, a capsule fitted to the vertices that joint
  moves most (axis from the joint toward their middle, 10th to 90th percentile length, 75th
  percentile radius), stored in joint space so it follows the pose. `StripRenderer.hitTest`
  projects them. Snapshot check prints coverage: at least 99.7% of the dog is clickable, about
  30% of the empty space right around it also is.
- **Hearts and props.** Camera-facing quads in one instanced draw; the heart is a distance
  function in the fragment shader. Treats and balls reuse it (alpha above 1 marks a round prop).
- **Procedural extras** in `PosePlayer`: sway (while held),
  bark head toss (`barkPulse`, scaled by `personality.drama`), ear perk (`bones.ears`), breed
  `shape` turns (Golden ear fold). Breed `stretch` is applied in `Pet.modelMatrix` (Corgi).
- **Watcher flow.** `WatcherController.tick` (1 Hz): frontmost bundle id from NSWorkspace
  notifications; if it is a supported browser, the watcher is on (enabled, inside work hours,
  not on a break) and 2 s have passed, read the tab with `BrowserReader`. Then
  `DistractionMatcher.isBlocked` feeds `EscalationEngine.update`, whose events go to
  `OverlayController.handle`: notice (nearest dog alert, ears up), stare (that dog walks to
  x = 0 and sits staring), bark (all dogs, again every 6 s), close (optional: close tab, or hide
  the app), relaxed (all happy). Error -1743 means Automation was refused; we wait 60 s before
  asking that browser again and show a hint in the menu.
- **Quiet mode** only silences `SoundPlayer`; dogs still react. Sounds: `sounds.bark` in
  pet.json names a file in `Resources/Sounds/`; a missing file is silent.
- **Other dogs.** `DogContext.others`, `.resting` and `.moving` carry what the other dogs do. Dogs keep
  `DogBehavior.gap` (0.8 m): walk targets avoid them, a walking dog stops short of a dog ahead, one of two that
  are too close steps aside, visits end in a sniff or play bow, and friendly dogs may lie down next to a resting one.
- **Breed shapes** (pet.json): `shape` (always-on joint turns: Golden ear fold and hanging
  tail), `sizes` (joint size factors: Corgi ears 1.35, tail 0.45), `stretch` (whole body).
- **Optional looks.** `playBow` and `eat` states fall back to `idle` on pets that lack them
  (`DogController.show`). Treats use the model's Eating clip.
- **Cursor awareness.** A dog looks at a near cursor by chance (`curiosity`: Golden 0.4, Corgi 0.15, Shiba 0), then not
  again for 30 to 90 s. Hovering gets a look from all but the Shiba. Looking lasts 4 to 9 s. `DogContext.cursorX` is
  set while the cursor is low on the dog's screen; affectionate dogs may walk to it.
- **Menu status.** `AppModel.refresh` builds the watcher status line and today's numbers; the
  watcher calls `onChange` on escalation steps, when a break ends, and once a minute.
- **Personality** (pet.json): sleepiness, curiosity, affection (walks to the cursor and friends, gains more from
  petting), bounce (trot), drama (bark size). How the day is spent is in `habits`, see Behavior.
- **Focus and greeting.** `AppModel` runs `FocusTimer`; dogs get `.nap` (lie, then sleep until
  `.wake`) and a `.greet` at the end. `WatcherController.checkReturn` uses
  `CGEventSource.secondsSinceLastEventType` (no permission) and greets after 10 minutes away.
- **Toolchain limit.** The Command Line Tools have no SwiftUI macro plugin, so `@State` does not
  compile here. Views keep editable text in `TextBuffer` objects owned by `AppModel`.
- **Test switches.** `DF_FAKE_DISTRACTION=1` plays the escalation with short timings (no stats,
  nothing closed). `DF_SNAPSHOT_PETS=shiba,golden,corgi` and
  `DF_SNAPSHOT_STATES=idle,sit+look,happy+hearts,dragged,playBow,eat` render check sheets.
- **Signing.** `scripts/bundle.sh` signs with a keychain identity named "Desktop Friends Dev"
  when it exists (it does not need to be trusted) (so macOS keeps the Automation permission across rebuilds), else ad hoc.
  `scripts/make-cert.sh` makes that identity (the owner runs it, once).

- **Owner options (2026-12-29).** Menu and Settings: show or hide each dog (`settings.pets`),
  dog size per screen (`screenSizes`, by screen name; each strip has its own `pointsPerMeter`),
  walking between screens on or off (`walksBetweenScreens`; carrying by hand always works), and
  the watcher switch. A screen without its own size uses `dogSize`.
- **Drop.** The owner found the old shake after landing too fast and chaotic. A dropped dog falls
  slower than real (6 m/s2, at most 2.6 m/s), bends its legs (`land`) and stands up again.

## Measurements (one dog, laptop screen, release build, `make measure`)

| Case | RealityKit (M0 spike) | Own Metal renderer |
|---|---|---|
| Walking, 30 fps | 10.1% CPU, 501 MB | 2.0% CPU, 176 MB |
| Walking, 60 fps | 15.8%, 506 MB | 4.1%, 181 MB |
| Idle, 15 fps | 5.2%, 501 MB | 1.1%, 177 MB |
| Resting, drawing paused | 0.1%, 223 MB | 0.0%, 34 MB |

Three dogs (M4, `make measure`): walking 3.0% CPU, idle 1.7%, sitting 1.8%, lying 1.5%,
sleeping 1.0%, 179 MB. Budget: idle under 2%, walking under 8%, under 200 MB.

M1, one dog per state: walking (30 fps) 2.4% CPU, idle and sitting (15 fps)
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

- M3: blocked time and slips are counted only in work hours and never during a break. The
  allowlist also wins over a blocked app. Barking repeats every 6 s past the bark step.
- M4: Golden and Corgi reuse the Shiba model: colors, a `shape` recipe (ear fold) and a
  `stretch` (long and low) instead of real mesh edits.
- M5: settings, stats and watcher lists are JSON files in
  `~/Library/Application Support/DesktopFriends/` (settings.json, stats.json).

## Known rough edges

- Barks are CC0 Freesound previews, set to one loudness with `tools/normalize_sound.py`.
- Owner tested on 2026-12-29: barks, petting, dragging, a real browser distraction. Not tested
  by the owner yet: dogs walking between displays.
- Treats and balls are plain colored balls; nothing is carried.
- Settings lists are plain text, one entry per line (plus a menu to add a running app).
- Opening the Settings window adds memory while it is open (not measured against the budget).
- Idle with three dogs is 1.7% of the 2% budget. If it grows, drop idle to 12 fps.
