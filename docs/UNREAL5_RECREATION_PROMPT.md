# Prompt: recreate "Throttle Rush" in Unreal Engine 5 (Android-first)

Paste everything below the line into a Claude Code session running on the Mac that has Unreal
Engine 5 installed and this Godot repository checked out (branch `claude/sharp-lovelace-gzsh1k`).

---

You are the lead engineer porting **Throttle Rush**, a Traffic Rider-style motorcycle game, from
Godot 4.7 to **Unreal Engine 5** (5.4 or newer, whatever is installed on this Mac). The Godot
project in this repository is the **source of truth** for every mechanic, number and behaviour.
Before you build any system, read the matching Godot script listed below and reproduce its
behaviour, constants and edge cases — do not invent a "generic" version. Where this prompt and the
code disagree, the code wins; tell me about the difference.

The goal is the same game, recreated faithfully, looking and feeling like a PC game while still
running smoothly on mid-range and low-end Android phones. Mobile is the only shipping platform.

## 0. Ground rules

- Work in a new folder next to the Godot project: `../ThrottleRushUE/` (its own git repo, branch
  `main`; commit after every working milestone with clear messages). Never modify the Godot project
  except to read it.
- C++ for all core systems (physics, road, traffic, rider IK driver, scoring, save, perf), with
  thin Blueprint subclasses only for tuning values, UI layout (UMG) and content wiring. Every
  tunable constant is a `UPROPERTY(EditAnywhere)` on a data asset (`UDataAsset`) so it can be
  tweaked without recompiling.
- Target: Android (ARM64, Vulkan with OpenGL ES 3.2 fallback), Mobile renderer
  (forward shading). Desktop (Mac) is the development/preview target only. Do not rely on Lumen,
  Nanite, virtual shadow maps or hardware ray tracing for the shipped look — they don't run on most
  phones. You may add them behind a "PC preview" scalability profile for trailers.
- Performance budget on a mid-range phone (e.g. Snapdragon 7-series / Mali-G68 class):
  60 fps steady, ≤ 300 draw calls / ≤ 350k triangles in view on Medium, ≤ 1.5 GB RAM, APK/AAB
  base ≤ 200 MB. Low-end (Adreno 610 / Mali-G52 class): 30–45 fps on Low with no missing
  gameplay elements. Measure with `stat unit`, `stat rhi`, `stat scenerendering`, Unreal Insights
  and Android GPU Inspector; keep a perf log per milestone.
- Licensing: only use assets already in this repo (check each folder's licence file) or new
  CC0/royalty-free assets; record every asset and licence in `Credits.md`. The city kit is CC-BY
  ("Cyberpunk City" and "city" by golukumar) — keep the credit in the in-game credits screen.
  Don't use copyrighted music. The two bike models are real brands (Yamaha R1, Kawasaki ZX-6R):
  keep them for development, but add a data-driven way to swap in fictional bikes and hide brand
  decals, because public releases must not show real trademarks.
- Work in the phases below. **Stop and show me results (screenshots, a short video and perf
  numbers) at the end of each phase** before continuing.

## 1. Read the source first (map of the Godot project)

Read these before writing code, and keep a `PORTING_NOTES.md` that maps each Godot file to its
UE5 classes and lists every constant you carried over:

| Godot file | What it is |
|---|---|
| `scripts/game.gd` | Global state autoload: modes, routes, time of day, rain, settings, save/load (`user://save.cfg`), cash, upgrades, owned bikes, bike-id remapping, first-launch quality detection, dev flags |
| `scripts/game_world.gd` | One run: countdown → riding → crashed → over; fixed 60 Hz sub-steps; scoring, near misses, combos, streak bonuses; slow-motion crashes; environment/sky/fog/lights per time of day and route; autopilot test driver; perf probe |
| `scripts/rider.gd` | The bike's physics (Frenet road coordinates), gearbox (auto + manual with rev-matching), tyres, brakes, ABS/traction assists, suspension dive/squat, lean dynamics, crash detection, knee-scrape, cameras (first person / helmet / chase) and dash feed |
| `scripts/riding_config.gd` + `config/riding_default.tres` | All physics/rider/camera tuning values and the three handling presets |
| `scripts/rider_model.gd` | Procedural IK rider on the 32-bone Biker rig: hang-off, tuck, leading into turns, knee out, braking leg dangle, micro-movements ("life layer"), elbow/knee clearance maps, wrist twist distribution, first-person arm copy |
| `scripts/bike_visual.gd`, `scripts/bike_parts.gd`, `scripts/bike_defs.gd` | Bike models, part rigging (steering, fork, swingarm, wheels), paint, wet look, brake-disc glow, exhaust flame, working mirrors, dash, contact points per bike |
| `scripts/dash_display.gd`, `scripts/cluster_zx6r.gd` | Live instrument clusters (R1 TFT overlay, ZX-6R analog tach + LCD + warning panel) |
| `scripts/road.gd`, `scripts/route_kit.gd`, `scripts/vegetation.gd`, `scripts/props.gd`, `scripts/street_lights.gd` | Endless procedural road, terrain, scatter and the five routes |
| `scripts/traffic.gd`, `scripts/car_factory.gd`, `scripts/car_pack.gd` | Traffic spawning, lane AI, lights, horns, near-miss detection |
| `scripts/rain.gd`, `scripts/drop_sim.gd`, `scripts/snowfall.gd` | Rain, splashes, spray, planar wet-road reflection, visor drops, snow |
| `scripts/race_fx.gd` | Tyre smoke (flipbook), skid marks, sparks |
| `scripts/bike_audio.gd` | Engine audio (recorded on/off-load banks + synthesis fallback), pops/crackles, wind, tyre roar, scrape, rain, reverb per route |
| `scripts/hud.gd`, `scripts/hud_gauge.gd` | In-run HUD, touch pedals, chase-cam gauge, pause, game over |
| `scripts/main_menu.gd`, `scripts/menu_icon.gd` | Main menu, settings, garage (bike select, paint, upgrades) |
| `scripts/perf_governor.gd`, `scripts/haptics.gd` | Dynamic resolution, auto quality, perf overlay; vibration |
| `shaders/*.gdshader` | Road (wet, puddles, ripples, light streaks), terrain, sky, sea, city kit, building, exhaust flame (ray-marched), rain, visor, speed blur, rider suit, rock snow, mirror, etc. |
| `scripts/tools/*.gd`, `tools/*.py` | Offline bakers (city kit, env scans, impostors, rider mesh smoothing) and the pose / handling test harnesses |

Use the Godot test harnesses as references: run the Godot project with flags like
`--autotest --until=20 --seed=5 --route=city --time=night --rain=1` and
`res://scenes/pose_test.tscn -- --posetest=DIR --states=cruise,lean,kneedown,brake --views=...`
to capture reference screenshots and logs, and reproduce the same scenes in UE5 for side-by-side
comparison.

## 2. Project setup (Phase 1)

- UE5 C++ project `ThrottleRush`, Mobile/Tablet template, Scalable, no starter content.
- Plugins: Enhanced Input, CommonUI (optional), Niagara, MetaSounds, Control Rig + Full Body IK,
  Procedural Content Generation (PCG) framework, Android platform. Disable everything else you
  don't use (smaller APK).
- Android: SDK/NDK per Epic's docs for this UE version; package ARM64 only; Vulkan + ES3.1;
  ASTC texture compression; landscape only; immersive mode; `VIBRATE` permission; min SDK 26.
  Version name/code start at `1.0.0` / `100`.
- Scalability: create `DefaultDeviceProfiles.ini` / `AndroidScalability.ini` with **Low / Medium
  / High** tiers mirroring Godot's (see §14), plus device-profile matching by GPU family.
- Folder layout: `Source/ThrottleRush/{Core,Physics,Rider,Bike,Road,Traffic,Weather,FX,Audio,UI,Save,Perf}`,
  `Content/{Bikes,Rider,Routes,Traffic,FX,Audio,UI,Materials,Data}`.
- Deliverable: empty level runs on the Mac and on an Android phone; a C++ `ATRGameMode`,
  `UTRGameInstance` (global state like `game.gd`), `UTRSaveGame`.

## 3. Global state, modes and save (from `game.gd`)

- Modes: **One-Way**, **Two-Way** (oncoming traffic on the left half; riding there pays ×2),
  **Time Trial** (countdown timer; near misses add +1 s).
- Routes: **Forest, City, Coast, Desert, Snow**. Time of day: **Day, Sunset, Night, Cloudy**.
  Rain toggle (Snow route uses snowfall instead).
- Views: **First person** (helmet cam, optional visor frame) and **Chase**.
- Steering: **Tilt** (accelerometer, recentring, sensitivity) and **Touch** (left/right arrows).
- Settings (all persisted): steering mode, tilt sensitivity, button sensitivity, steering assist,
  handling preset (Assisted / Advanced / Simulation), manual gears, view, cockpit height/forward,
  look-down pitch, chase height/forward, FOV, helmet view, camera effects strength, motion blur,
  distance blur, graphics tier, auto graphics, dynamic resolution, frame-rate cap
  (30/60/90/120), performance overlay, vibration, volume, debug telemetry.
- Progress: best score per mode, best distance, cash, owned bikes, selected bike, paint per bike,
  upgrades `{engine, brakes, handling}` levels 0–5 with cost
  `round(400 × (level+1)^1.7 / 10) × 10`. Earned cash per run = `score / 25 + near_misses × 5`.
  Keep a `bTestUnlimitedCash` debug switch (the Godot build currently has it on).
- Save as `USaveGame` with a version number; store bikes by **id** (not index) like the Godot
  `bike_ids` remap.
- First launch: pick the graphics tier from the GPU name (same regex families as
  `Game.detect_quality()`), then let the perf governor refine it.
- Dev command-line flags equivalent to the Godot ones (`-autotest`, `-seed=`, `-route=`,
  `-time=`, `-rain`, `-bike=`, `-view=`, `-quality=`, `-manual`, `-steering=`, `-shot=`,
  `-perfprobe`) for automated testing.

## 4. Bike physics (from `rider.gd` + `riding_config.gd`) — Phase 2

Recreate the **kinematic Frenet model**, not Chaos Vehicles (Chaos is built for 4-wheel cars and
handles two-wheel balance badly). The bike's state is road coordinates: distance along the road
`s`, lateral offset `d`, heading relative to the road `psi`, speed `v`, lean angle, pitch,
wheelie angle, suspension travel. Integrate at a fixed **60 Hz** with sub-steps (accumulator),
independent of frame rate.

- Bikes (from `bike_defs.gd`):
  - R1: mass 285 kg (incl. 80 kg rider), power 128 kW, CdA 0.29, redline 14,000, idle 1,300,
    gear top speeds (m/s) 41 / 53 / 62 / 70 / 77.5 / 84.5, max lean 54°, handling 1.0. Price 0.
  - ZX-6R: 272 kg, 92 kW, CdA 0.28, redline 16,000, idle 1,400, gears 37 / 48 / 56 / 63 / 69 /
    74, max lean 56°, handling 1.12. Price 9,000.
  - Keep the whole per-bike table (contact points for grips, levers, pegs, seat, mirror camera,
    posture, exhaust/disc materials, part names) as a `UTRBikeDef` data asset.
- Power: a power curve over normalised rpm (`0.32 + 0.68·smoothstep(0.18, 0.88, x) − 0.15·smoothstep(0.96, 1.02, x)`),
  traction-limited at the rear tyre; aero drag `½ρ·CdA·v²` with CdA blending upright 0.46 → crouch
  0.36 → tuck 0.27 by rider posture; rolling resistance.
- Tyres: peak μ 1.15 dry, × 0.72 in rain; progressive saturation (slip softness 0.18); combined
  lean/brake grip budget; front/rear brake split 72/28; front-slip and rear-slip indicators drive
  ABS, traction control, skid marks, smoke, sounds and the dash lamps.
- Brakes: tap scrubs speed, hold stops hard (input ramp: brake bites at 35 % instantly then builds
  at 2.6/s; throttle rolls on at 9/s and off at 14/s).
- Lean: steering input → target lean (with steering assist that auto-leans through road curves
  when enabled); lean rate and max lean scale with speed and the handling upgrade; lateral
  acceleration limit ~7.5 m/s² equivalent; the bike counter-steers smoothly (no jitter).
- Suspension: front 26,000 N/m, damping ratio 0.55, travel 0.11 m; fork dive under braking, squat
  under power, visible on the model.
- Gearbox:
  - Automatic by default.
  - Manual option with UP / DOWN buttons (keyboard E / Q, gamepad shoulders). Rev-matching:
    a downshift is a "match" if the throttle was blipped in the last 0.45 s or the rpm jump is
    < 4 % of redline → "REV MATCH +100" and a light haptic. Otherwise a rough downshift: rear
    chirp/slide, speed snatch, "ROUGH DOWNSHIFT". Refuse downshifts that would exceed 1.04 ×
    redline ("TOO FAST FOR GEAR n"). Rev limiter bounces off redline with fuel cut.
  - The autopilot keeps auto shifts even when manual is on.
- Handling presets: same physics, different assist strength (ABS, traction control, slide assist,
  steering assist): Assisted / Advanced / Simulation.
- Upgrades: engine (+power, +top speed), brakes (shorter stopping), handling (quicker lean,
  tighter lines) — multipliers as in the Godot code.
- Crashes: hitting a car (bounding boxes: bike half-length 1.02 m, half-width 0.36 m), the
  guard rail, or losing grip. Crash → slow motion 0.25× easing back to 1×, rider ragdoll,
  bike sliding with sparks, 320 ms strong vibration, "CRASHED", quick RETRY button, game-over
  panel after ~2.2 s.
- Wheelies exist in code but are disabled (`WHEELIES_ENABLED = false`); keep the code path, off.

Verify against Godot by running the same scripted inputs (straight-line acceleration 0–100–200
km/h times, top speed per gear, braking distance from 200 km/h, steady-state lean at a given
curvature) and matching within ±5 %.

## 5. Road, terrain and routes (from `road.gd`, `route_kit.gd`) — Phase 3

- Endless procedural road: centre-line samples every 2 m, generated in **40 m chunks**, 640 m
  ahead and 80 m behind the player (stream with pooled actors, never spawn/destroy per frame).
  4 lanes × 3.6 m (half-width 7.2 m), 1.8 m shoulder, guard rails at 9.25 m, terrain 260 m wide.
  Smooth, frequent sweeping curves and gentle elevation (see the curvature/elevation noise in
  `road.gd`), deterministic from the run seed.
- Road surface material (port `shaders/road.gdshader`): Poly Haven Asphalt 02 (CC0) with two
  scales blended by noise to hide tiling, worn tyre tracks, oil drip line, lighter shoulder,
  concrete gutter, anti-aliased lane markings (dashes 4 m on / 8 m off, solid edges, yellow double
  centre line in Two-Way) with paint wear.
- Build roads as procedural mesh (`UProceduralMeshComponent` → convert to static mesh per chunk,
  or `UDynamicMeshComponent`), merged per chunk to keep draw calls low.
- Routes:
  - **Forest**: hills, ditch, dense trees (impostors in the distance, see `vegetation.gd`),
    undergrowth, grass, a dark forest wall behind the trees so there are no gaps.
  - **City**: street wall of buildings from the CC-BY city kit (pre-merged per building, one
    material with texture arrays, tint/emission per vertex), panels closing open sides, neon blade
    signs, lit windows at night, sign gantries over the road, brighter night lighting.
  - **Coast**: sea plane with a sea shader, Smugglers' Cove rock stacks, reefs and occasional sea
    cliffs (Poly Haven scans).
  - **Desert**: Namaqualand scans (boulders, rock piles, stones, cliffs, quiver trees, dry
    branches), mesas, dry grass, power poles. One-sided scans (the cliff) must face the road.
  - **Snow**: snowy fir forest, snow-capped rock outcrops (top-facing snow blend), snowfall.
  - Shared: street lights every 40 m (alternating sides, on at night/rain), power poles, sign
    gantries, terrain material per route (luminance-ratio detail texturing).
- Use **PCG** or C++ scatter into **Hierarchical Instanced Static Meshes** per chunk; every
  scatter mesh needs LODs (the Godot desert drew 2.3 M triangles until LODs were added) and
  cull distances (small clutter ~90 m, large rocks ~600 m).
- Skies: HDR panoramas per time of day from `assets/` (check `sky_library.gd`), sun direction
  matched to each panorama, a night sky, sunset sky; exponential height fog tuned per route.

## 6. Traffic (from `traffic.gd`, `car_factory.gd`, `car_pack.gd`) — Phase 3

- Cars, vans and trucks (mix 7:1:1) from the user's car pack in the repo; random paints; working
  head/tail lights and brake lights at night/rain; lamp flares.
- Spawn 220–480 m ahead in lanes; lane speeds, occasional lane changes, braking for cars ahead;
  oncoming lane traffic in Two-Way. Pool all cars.
- Near miss: lateral clearance < 1.3 m while passing (close call < 0.45 m); ordinary close pass
  < 2.8 m (whoosh, keeps a combo alive). Cars honk when cut up or when you ride in an oncoming
  car's lane.
- Mirror the Godot logic for passes, horns and crash detection exactly.

## 7. Scoring (from `game_world.gd`)

- Score accrues only above 100 km/h. "100+ KM/H TO SCORE" hint when slower.
- Near miss: 300 × speed factor (v/27.8 clamped 0.8–2.6) × 1.6 if close × 2 if oncoming ×
  combo. Combo +1 per near miss within a 4 s window, max ×10, with a draining combo bar.
- Streak bonuses: HIGH SPEED (> 200 km/h), ONCOMING (Two-Way, riding on the left above 100
  km/h), WHEELIE (disabled) — live label "+points" while active.
- Popups ("NEAR MISS +x", "CLOSE CALL", "ONCOMING CLOSE CALL"), FOV kick, whoosh, random horn,
  haptic pulse. Game over: score, distance, top speed, near misses, cash earned, best-score flag.

## 8. Rider (from `rider_model.gd`) — Phase 4

The Godot rider is fully procedural IK on a 32-bone "Biker" rig. Recreate it with **Control Rig +
Full Body IK** driven from C++ each frame (Animation Blueprint with a Control Rig node; pass
inputs as variables). Behaviours to reproduce:

- Hands locked to the grips (per-bike grip/lever contact points); fingers wrapped on the grip and
  never through it (the hand may follow the forearm by at most 20° from its grip orientation);
  wrist twist distributed along the arm (forearm/hand 55 %, upper arm 25 %) so wrists never
  "chew gum"; brake lever fingers move with the brake.
- Feet on the pegs; braking **leg dangle** (inside leg swings out at > 90 km/h with ≥ 5 m/s²
  deceleration, 3 s cooldown, 85 % chance).
- Body positions by speed and lean: sit-up, crouch, full **tuck** behind the screen (after 0.45 s
  steady throttle above 34 m/s), **hang-off** into turns (pelvis 0.15 m off the seat, upper body
  and head into the turn, outside elbow extended, inside elbow dropped), knee out with the knee
  slider touching the road at full lean (sparks + scrape sound + haptic ticks when within 0.10 m).
- **Leading into turns**: the rider shifts before the bike leans (lean intent / anticipation).
- Knees and elbows must not clip the tank/fairing (clearance maps per bike) and never look pointy
  (kneecap rotation follows the bend).
- "Life layer": subtle breathing, head bob from bumps, micro-adjustments, settling on the seat
  spring.
- Per-bike posture (R1 aggressive crouch; ZX-6R slightly different reach).
- Crash: switch to a **physics ragdoll** (Physics Asset + physical animation blend-in) instead of a
  scripted tumble.
- Smooth, subdivided rider mesh with per-part materials (helmet clearcoat, leather suit, gloves).
- First person: a separate arm/forearm mesh copy for the cockpit view whose sleeve extends back
  past the elbow so no hollow ends are visible when leaning.

## 9. Bike visuals (from `bike_visual.gd`) — Phase 4

- Rigged parts: steering assembly + fork (turns with steering), fork compression, swingarm
  pivoting with rear suspension, spinning wheels, brake levers moving.
- Paint options per bike (hue shift or swatches), garage paint picker.
- Wet look in rain (darker, glossier), brake-disc glow after hard braking.
- **Exhaust flame**: volumetric-looking flame anchored at the silencer outlet on overrun pops and
  downshift blips (Niagara mesh/sprite with a ray-marched or layered-noise material; must not look
  flat or cartoonish).
- **Working rear-view mirrors**: a low-res `USceneCaptureComponent2D` (e.g. 512×160) rendering
  behind the bike into a render target shown on the mirror glass (horizontally flipped per side);
  every frame on High, every 2nd frame on Medium, every 4th frame in chase view; skip the bike's
  own layer.
- Live dashboards (from `dash_display.gd`, `cluster_zx6r.gd`): R1 TFT overlay (speed, rpm bar,
  gear, mode, clock); ZX-6R full cluster — analog tach (0–4k compressed, red from 16k), gear
  window + clock, LCD (trip, odometer, 7-segment speed, fuel bar, mode line), amber shift lamp,
  and the left warning panel (blinking indicator on lane changes, KTRC, ABS, HI beam, N,
  start-up bulb check, coolant and lean-angle mini gauges). Use a UMG widget rendered to a render
  target, redrawn only when values change.

## 10. Cameras (from `rider.gd`)

- First person / helmet cam: follows the rider's head (tuck behind the screen, hang-off, looks
  through the turn), adjustable height/forward/pitch/FOV, optional helmet visor frame overlay,
  visor rain drops in rain.
- Chase cam: adjustable height/forward, smooth follow with lean following.
- Camera effects (scaled by the "Camera effects" setting): high-speed shake/buzz, FOV kicks on
  near misses and acceleration, shift jolt, head lag, pitch with braking/acceleration.

## 11. Weather and effects — Phase 5

- **Rain** (from `rain.gd` + road shader): falling streaks (GPU Niagara, count by tier
  700 / 1800 / 3200), road splashes, tyre spray, visor drop simulation in first person, darker
  soaked asphalt, puddles from domain-warped noise (more in the wheel ruts), rain ripples in
  puddles, and a **planar wet-road reflection**: a scene capture mirrored about the road plane at
  ½ (High) or ⅓ (Medium) resolution, excluding grass/undergrowth, low LODs, ≤ 400 m, sampled in
  the road material with water Fresnel, vertical streak blur, and long light trails from lamps,
  headlights and neon. Off on Low (fallback to roughness + reflection captures). Lower grip,
  lights on, rain audio.
- **Snow**: snowfall particles, less grip, no wet mirror.
- Tyre smoke (flipbook sprites with soft/proximity fade), skid marks (decals or instanced quads),
  knee and crash sparks, speed lines, screen-side motion blur at speed (post-process mask on the
  screen edges so the road ahead stays sharp), optional distance blur (depth of field far down the
  road). Every effect has a Settings toggle or tier scaling.
- Night: street lights, car lights, neon; City at night brighter ambient (×2.6) and exposure
  (×1.25).

## 12. Audio (from `bike_audio.gd`) — Phase 5

- Engine: the recorded inline-4 on-load / off-load loop banks in `assets/audio/engine_real/`
  (keep their licence) crossfaded and pitched by rpm in **MetaSounds**, mapped per bike
  (`audio_rpm` factor), load-dependent low-pass; synthesis fallback.
- Overrun pops/crackles on throttle-off and downshift blips (synced to the flame), shift sounds,
  rev limiter, wind that grows with speed and buffets above ~250 km/h, tyre roar (hiss in rain),
  knee/crash scrape, rain bed, horns, pass whooshes, crash, bonus sound.
- Space: reverb sized per route (tight slap-back in the city, softer in forest/snow, near-dry in
  the desert) plus a short burst when passing close to a car; off on Low.
- Traffic: optional quiet engine drones with Doppler for the nearest 2 cars.

## 13. UI (from `hud.gd`, `hud_gauge.gd`, `main_menu.gd`) — Phase 6

Use UMG (CommonUI optional), Inter font family (in `assets/fonts/`, OFL licence), red accent, dark
glass panels, fully responsive (safe areas, 16:9 to 21:9 phones).

- **HUD**: score + distance + mode (top left), mode info / combo / combo bar (top centre), streak
  label, popups, big centre messages (countdown 3-2-1, CRASHED), pause button, quick RETRY.
- **Chase-cam gauge** (bottom, left of centre so the bike stays visible): 260° rev arc filling
  white → amber → red at the redline with a glowing marker, ticks per bike redline, outer speed
  ring, big digital speed, KM/H, lean angle (orange when the knee is down), gear box that flashes
  as a shift light, throttle and brake bars. Hidden in first person.
- **Touch controls**: gas (right) and brake pedals drawn as tapered pedal plates on a hinge, with
  an input fill rising with actual throttle/brake, press-down animation, coloured glow (green gas,
  red brake), flashing ABS chip; double-chevron steering arrows (touch mode); SHIFT + / SHIFT −
  buttons above them with the gear number (manual mode). Layout differs for Tilt vs Touch
  steering exactly as in `_layout_controls()`.
- Pause menu (resume, restart, camera tuning live preview, settings, quit), game-over panel.
- Debug telemetry overlay and performance overlay (fps, frame time, 3D resolution %, tier, draw
  calls).
- **Main menu**: background image (`assets/ui/menu_bg.jpg`), play setup (mode, route, time,
  rain), settings with tabs (Controls, Camera, Gameplay, Graphics & Sound — every setting in §3),
  **Garage**: 3D turntable showroom, bike select/buy, paint, upgrades with prices, cash display.
- Gamepad support everywhere: right trigger throttle, left trigger brake, left stick steer,
  shoulders shift, start pause, Y change view; rumble.
- Haptics (respect the Vibration setting, rate-limited): near miss, close call, crash, shifts, rev
  match, rough downshift, limiter, knee scrape ticks, ABS pulses. Android vibration via a small
  JNI/UPL helper if the engine's force-feedback API doesn't reach the phone motor.

## 14. Performance system (from `perf_governor.gd`) — throughout, finalised in Phase 7

- Tiers: Low (3D 50–75 %, no MSAA, no shadows on scatter, no wet mirror, fewer particles, shorter
  draw distances), Medium (55–90 %, 2× MSAA, mirrors every 2nd frame), High (62–100 %, 4×
  MSAA). Map to `r.MobileContentScaleFactor` / `r.ScreenPercentage`, shadow, particle and
  draw-distance CVars.
- Dynamic resolution: react within ~0.6 s when frame time > 110 % of budget (step −6 %), recover
  slowly after 3 s below 82 % (+3 %); upscale with the mobile upscaler (or FSR1 if available);
  UI always native. If still over budget at the minimum for 2 s: drop mirrors/wet reflection to
  half rate.
- Auto graphics: after each run (≥ 20 s), move the tier down if resolution headroom < 25 %, up if
  always at max and frame time < 70 % of budget; manual tier choice disables auto.
- Frame-rate cap setting 30/60/90/120 (request the display refresh rate on Android).
- No hitches: PSO precaching / bundled PSO cache collected from a full playthrough of every route,
  time of day and weather; pre-create all FX before the countdown ends.
- Merge static meshes per chunk; instanced scatter with LODs and cull distances; texture streaming
  pool sized for 2–3 GB phones; ASTC; audio compressed (OGG/ADPCM).
- Thermal: hold a steady frame rate rather than spiking; test 15-minute sessions.

## 15. Testing and verification — every phase

- Port the Godot **autopilot** (`game_world.gd` `_autopilot`): it rides lanes, overtakes and
  logs `[autotest]` lines; run it headless on device or Mac for regression (no script errors,
  plausible speeds, crash counts, near misses).
- Port the **pose test** idea: a map that poses the rider in fixed states (cruise, lean, knee down,
  brake, dangle, tuck) and captures fixed camera views, to compare hands, wrists, knees and clipping
  against the Godot reference shots.
- Handling test: scripted inputs → compare acceleration, top speed per gear, braking distance and
  lean with the Godot numbers (±5 %).
- Perf: a `-perfprobe` mode logging draw calls, primitives, frame time per route/time/weather;
  keep a table in `PERF.md` and compare with the budgets.
- On-device checks on at least one mid-range and one low-end Android phone.

## 16. Phase plan and checkpoints

1. Project setup, global state, save, menus skeleton, Android build running on a phone.
2. Bike physics + road (forest only) + chase/first-person cameras + basic HUD → ride feels the
   same as Godot (side-by-side video).
3. All five routes, traffic, scoring, modes, garage + upgrades.
4. Rider Control Rig (all behaviours), bike part rigging, mirrors, both dashboards.
5. Weather (rain mirror, snow), effects, full audio.
6. Final UI (gauge, pedals, menus, settings), haptics, gamepad.
7. Performance pass: tiers, dynamic resolution, auto graphics, PSO cache, APK/AAB size, on-device
   numbers on low-end and mid-range phones.
8. Polish and parity review: go through every item in this prompt and `PORTING_NOTES.md`, list
   anything that differs from the Godot game, and fix it or explain why.

At each checkpoint give me: what was built, screenshots/video from the Mac and from the phone,
perf numbers, known issues, and what's next.
