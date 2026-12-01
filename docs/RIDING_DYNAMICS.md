# Riding dynamics: implementation record

## 1. Audit (existing project)

| Area | Finding | Decision |
|---|---|---|
| Engine | Godot 4.7.2, Mobile renderer (Vulkan), GL Compatibility fallback | kept |
| Bike physics | Kinematic simulation in road (Frenet) coordinates in `scripts/rider.gd`: `s` along the road, `d` across, heading `psi`, speed `v`; lean dynamics with path curvature `k = g tan(lean) / v^2`; steering assist; engine with RPM and auto gearbox. No RigidBody / Jolt. Fixed 60 Hz sub-steps in `game_world.gd`. | **Extended, not replaced.** The endless procedural highway, traffic, scoring and autopilot all work in road coordinates. A Jolt rigid-body bike would replace every working system for a different kind of game. Instead the longitudinal side is now force based (tyres, loads, aero) and the visual chassis is driven by those forces. |
| Rider | Fully procedural IK on a 32-bone rig (`scripts/rider_model.gd`), no AnimationTree or clips. Bodywork clearance maps per bike. | extended |
| Bike models | R1 (glTF), H2 + ZX-6R (FBX). Wheels split into spinning pivots, brake/clutch levers cut out and pivoting. Handlebars, forks and swingarm were **merged** into the body meshes (R1/H2) or not pivoted (ZX-6R). | separated in-engine (section 7) |
| Camera | Cockpit (bike framing, not head-locked) and follow chase camera in `rider.gd` | extended |
| Input | Tilt / touch buttons / keyboard via `hud.gd`; throttle/brake ramps | kept |

## 2. Architecture

Data flow per physics step (60 Hz, fixed): input -> `Rider.simulate()`:
1. `_engine()`: RPM / gear, then `_tyres_and_forces()` (loads, tyre ellipses, drive, brakes, aero) -> `accel`, `v`.
2. `_steering()`: lean controller (eased lean command, damped roll spring with roll-rate and
   roll-acceleration limits) -> `lean`, path `curvature`.

Per render frame: `Rider.update_visuals()`:
1. Rider model pose (`RiderModel.update_pose`) from the inputs and the physics state (speed, accel,
   lean, road curvature ahead).
2. Suspension spring-dampers driven by the axle loads -> chassis pitch / heave, wheel travel.
3. Chassis lean = combined lean - hang-off offset; visual sway spring.
4. Telemetry snapshot (`Rider.telemetry`), consumed by the HUD overlay and tests.
5. Cameras.

The rider feeds back into physics through two defined channels: the **tuck weight -> drag area**
and the **hang-off shift -> chassis lean** (combined centre of mass). Nothing else writes physics
state from the animation side.

### Key models

- **Load transfer:** `Fz_front = m g f0 - m a h / L`, `Fz_rear = m g (1 - f0) + m a h / L`
  (`a` = longitudinal accel, smoothed 40 ms; `h` = `com_height`; `L` = measured wheelbase).
  Applied once (no extra artificial pitch on top).
- **Tyres:** lateral force split by load; each tyre's longitudinal force is limited by a friction
  ellipse `Fx_max = mu Fz sqrt(1 - (Fy / mu Fz)^2)` with progressive saturation (`slip_softness`).
  Grip usage and slip indicators per tyre. Locked front slides at 0.8 mu.
- **Brakes:** command split front/rear (`brake_front_share`); rear also carries engine braking.
  Assisted/Advanced: ABS and traction control (lerp towards just under the limit by preset
  strength). Assisted: rear-lift mitigation (decel capped at the tip-over point
  `g (1 - f0) L / h`). Simulation: no assists; a locked front while leaned, or exceeding the
  grip ellipse, crashes (low-side).
- **Aero:** `F = 0.5 rho CdA v^2`, CdA blended upright -> crouch -> tuck from the rider pose.
- **Suspension:** per axle `x'' = w^2 (x_target - x) - 2 zeta w x'`, `w = sqrt(k / m_axle)`,
  `x_target = (Fz - Fz_static) / k` + road texture; front wheel rises into the fender, chassis
  pitches by the travel difference over the wheelbase. Stoppie only when the rear load reaches 0.
- **Hang-off:** chassis lean offset `atan(m_rider * shift / (m_total * h))` (~3-4 deg at full
  hang-off).
- **Countersteer:** handlebar angle estimate = kinematic `atan(L k)` + a term opposite to roll
  acceleration at speed (telemetry; see limitations for visuals).
- **Leg dangle:** phase machine (inactive, preparing, foot release, extension, hold, retraction,
  peg reacquire) on measured deceleration, speed, corner ahead and lean; hysteresis, cooldown,
  rider-style frequency; cancels on brake release, corner-direction change or deep lean.
- **Rider clearance:** baked bodywork maps; torso lean search rejects poses inside the tank;
  elbows/knees use a continuous bisection + spring (no snapping).
- **Rider leads the bike:** the body is driven by the lean target (`Rider._lean_goal` ->
  `RiderModel.lean_intent`), not the current lean, plus an anticipation term while the bike is
  still behind (strong on turn-in and flicks, gentle when picking the bike up). Butt slides onto
  the inside cheek, spine rolls in, chest turns to face the corner, head leads; the outside arm
  extends over the tank (shoulder held back, elbow up), the inside elbow bends and drops.
  `pose_test --leadseq`: weight shift half way 0.23 s after the input, bike lean half way 0.68 s.
- **Knee hinge:** after the leg IK, thigh and shin are rolled about their own axes so the
  kneecap faces out of the bend (no twisted calf / pinched knee). `--armseq` also reports the max
  shin rotation per frame (with a forced dangle in the sequence).
- **Smoothed rider mesh:** one level of Loop subdivision (`scripts/mesh_subdiv.gd`, baked by
  `scenes/rider_smooth_bake.tscn` to `assets/rider2/smooth_Biker.res`): 8.8k -> 35k triangles,
  skin weights merged, UV seams kept, normals smoothed across seams. Per-part finishes from a
  baked vertex-colour mask (`shaders/rider_suit.gdshader`): clear-coated helmet, satin leather,
  duller gloves. `--nosmooth` uses the original mesh. The bake also widens the knee and elbow
  weight blends (Laplacian smoothing of the child-bone share near the joint), so deep bends are
  round instead of pointed.
- **Routes** (`Game.route`, menu ROUTE, `--route=forest|city|coast|desert|snow`): `scripts/route_kit.gd`
  builds per-chunk scenery: City (procedural buildings, `shaders/building.gdshader` with floors,
  windows, glass, lit windows / shop fronts at night, skyline row), Coast (sea at a fixed level,
  `shaders/sea.gdshader` with wave normals, sky reflection and shore foam; embankment, beach, rocky
  slopes with trees), Desert (dunes, Poly Haven rocks / boulders / dead quiver trees / dry branches
  reduced by `scripts/tools/env_bake.gd`, stratified sandstone buttes on the horizon).
  Terrain on the open routes uses `shaders/terrain_tex.gdshader` (Poly Haven ground textures as
  brightness detail over the zone palette, tri-planar rock on slopes; texture means read from the
  1x1 mip). Extra detail: textured facades + rooftop units and street trees (city), power poles
  with sagging wires and dry grass (desert), beach grass, denser trees and surf rocks (coast), and
  overhead green sign gantries every 900 m on every route.
  Biome assets (Poly Haven, CC0): Desert = Namaqualand collection (boulders, rock piles, stones,
  cliff; gravelly sand / dry rocky ground / rock face textures); Coast = Smugglers' Cove (rock
  stacks, reefs, sea cliff; coastal ground / sand-rock textures); Snow = snow field / snow
  textures, rock face, firs, rocks with a snow-cap shader (`shaders/rock_snow.gdshader`),
  snowbanks, and snowfall (`scripts/snowfall.gd`) when the weather is on.
- **City kit:** buildings from two CC-BY Sketchfab scenes (credits in `assets/city/LICENSE.txt`),
  split per building by `scripts/tools/city_kit_bake.gd` (`--dump`, bake, `--merge`), textures by
  `tools/city_prep.py` (brands / faces replaced with generated art), one surface + auto LODs per
  building, `shaders/city_kit.gdshader` (texture arrays, neon/screen emission, lit windows at
  night, curtain-wall grid on untextured walls, wet look). `RouteKit._city_kit` places a front row
  and a tower row with neon fascia strips and blade signs.
- **Road:** sweepers with 150-280 m eased entries/exits (curvature smoothstepped, no kinks),
  radius 900 -> 380 m with distance, more S-bends, shorter straights. `Road.force_straight` for tests.
- **Tyre smoke:** lit, soft (proximity-faded) particles with a baked 8x8 wispy-puff flipbook
  (`tools/gen_smoke_flipbook.py` -> `assets/fx/smoke_flipbook.png`); grows, rotates, fades,
  left behind in world space.
- **Exhaust flames:** volumetric, ray-marched in a box (`shaders/exhaust_flame.gdshader`: turbulent
  3D noise in a cone, pipe-sized at the lip, blue core -> white/yellow -> orange tips), anchored in
  the silencer outlet measured from the mesh (`BikeVisual._fit_outlet`: principal axis of the
  silencer tail, outlet-ring plane as fallback; `--exlog` prints it), orange light on big pops.
- **Natural "life" layer:** small continuous drifts (gaze, elbows, knees, seat), wind buffeting at
  speed, and occasional actions (mirror check, dash glance, elbow relax, foot re-placed on the
  peg, seat shuffle, neck stretch, knee off the tank). Seat weight shift onto the inside cheek as
  the bike tips (under-damped spring). Fades out under hard braking, deep hang-off and leg dangle.
  `--nolife` disables it.
- **First person arms:** forearms aimed at a point just outside the bottom screen corners so the
  sleeve never shows its open end.

## 3. Tuning

`res://config/riding_default.tres` (`RidingConfig`, editable in the inspector): rider mass, CoM
height and front share, air density, CdA upright/crouch/tuck, tyre mu front/rear, wet grip,
slip softness, brake split, suspension rates/damping/travel, hang-off shift, tuck entry, leg-dangle
speed/decel/cooldown/frequency, knee-scrape height, handling preset, camera effects.
Per bike (`scripts/bike_defs.gd`): mass, power, CdA scale, gearing, redline, lean limit, handling,
contact points, posture.
In game (Settings): Handling (Assisted / Advanced / Simulation), Camera effects, Debug telemetry.

## 4. Test results (headless, this environment)

`godot --headless --path . -- --fresh --nosave --handlingtest` (R1):

| Test | Result |
|---|---|
| 0-100 / 0-200 km/h | 3.80 s / 9.08 s |
| Top speed tucked / forced upright (straight test road) | 314.0 / 283.1 km/h (CdA 0.270 / 0.360) |
| 100-0 km/h (all presets) | 39.3 m, 2.88 s, peak 1.16 g, front load 2621 N, rear 175 N, fork 50 mm |
| Full brake at 40 deg lean, 90 km/h | 0.82 g at full lean (ellipse), Assisted stays up; Simulation 0.75 g and low-sides (front lock while leaned) |
| NaN / inf | 0 |

Other automated checks:
- `scenes/pose_test.tscn --armseq`: elbow step per frame during a 10 s acceleration + lean,
  before -> after: R1 5.7 -> 1.4 cm, H2 5.8 -> 0.6 cm, ZX-6R 6.9 -> 0.5 cm; jump frames 23-52 -> 0-1.
- `--clearance`: torso/arms/legs vs bodywork in 7 states per bike: all within ~2 cm of the surface
  or outside; corrective torso lift 0 (was up to 0.9 rad).
- `--legtest`: full dangle sequence and early-release cancellation (phase log).
- `--brakeseq`: max fingertip step during a brake press 0.7-1.5 cm (was 6.6-8 cm).
- Frame-rate independence: autotest at 30 / 60 / 120 fps: position at 10 s within 2 m, speed
  within 2 km/h.
- Autotest rides (all bikes, day/night/rain): no script errors.

Not measured here: real-device performance (the sandbox renders on a software rasteriser; the
Vulkan mobile renderer could not run in it). Profile on a phone.

## 5. Manual test guide

Turn on **Settings -> Debug telemetry** (or F3 / `--telemetry`).
- **Tuck:** hold the throttle on a straight above ~120 km/h: `tuck` rises to ~1 after ~0.5 s,
  CdA drops to ~0.27, top speed goes up.
- **Braking posture / load transfer:** brake hard from 150 km/h: `brake` posture rises, `load F`
  climbs to ~2600 N, `R` falls, front suspension compresses ~50 mm.
- **Leg dangle:** brake hard (>0.55) above 90 km/h with a bend coming: `leg:` cycles through the
  phases; release the brake early to see it cancel.
- **Hang-off / knee:** lean past ~25 deg: `hang` rises, `chassis` lean is a few degrees less than
  `act`; past ~45 deg the knee touches down (`knee DOWN`, sparks).
- **Grip sharing:** brake while leaned: `grip use F` approaches 1. In Simulation, braking hard at
  deep lean locks the front and crashes.
- **Chicanes:** rapid left-right: lean, hang and head transition smoothly through neutral.

## 6. Status

| Feature | Status |
|---|---|
| Progressive, speed-dependent lean; equilibrium lean from lateral demand | complete (existing controller, tuned) |
| Countersteer | complete: handlebar-angle estimate drives the steering assembly (bars, yoke, forks, front wheel) about the steering axis; the hands follow |
| Tyre grip ellipse, progressive saturation, lock, traction/ABS assists | complete (longitudinal force model; lateral grip as a limit + crash in Simulation) |
| Load transfer, front/rear loads | complete |
| Suspension front/rear, load driven, road input | complete: fork lowers + front wheel slide along the fork axis, swingarm + rear wheel pivot at the swingarm bolt; rear shock body/shaft not separately animated |
| Aero drag from tuck | complete |
| Engine torque curve, gears, engine braking, shift cut | existing, now force based; manual gearbox option (Settings > Controls > Gearbox, HUD UP/DOWN buttons, E/Q keys): rev limiter, downshift rev-matching (blip within 0.45 s = smooth + bonus; no blip = rear chirp/slide and a speed snatch), over-rev downshifts refused. `--handlingtest --geartest` |
| Wheelie | disabled by request (`Rider.WHEELIES_ENABLED`); stoppie from rear load |
| Rider tuck / brake posture / hang-off / knee / head / chicane transitions | complete (springs, staggered, interruptible) |
| Leg dangle phase machine | complete |
| Hand IK on grips, levers, finger wrap | complete; hands follow the handlebar rotation |
| Foot IK on pegs, foot-down at stop, gear toe flick | complete; rear-brake foot movement not animated (no rear brake input) |
| Knee scrape from real knee position | complete |
| Hang-off -> chassis lean (combined CoM) | complete |
| Telemetry snapshot + debug overlay | complete (text overlay; no 3D force-vector visualisation yet) |
| Handling presets | complete (same physics, assist strength) |
| Camera effects scaling | complete |
| Crash: preserves pose/velocity, rider thrown with flailing/limp pose, reset | existing |
| Rigid-body / Jolt bike, airborne physics, kerbs | not applicable to this kinematic highway game (no kerbs/jumps on the road) |
| Opponent riders / animation LOD | not applicable (traffic only) |

## 7. Mechanical parts (separated in-engine, like Blender's "Separate by Loose Parts")

The source models stay untouched. `scripts/bike_parts.gd` splits every body mesh into connected
triangle islands (vertices welded by position, union-find), classifies them, and the result is
baked once per bike to `assets/bikes/parts_<id>.res`:

- **Steering assembly:** islands whose vertices lie within a radius of the steering axis (front
  hub -> top yoke), widening to the grips at the top, with forward/back limits so the
  frame-mounted dash and fairing stay put. Split into "upper" (bars, yoke, stanchions: rotate)
  and "lower" (fork lowers, calipers, fender: rotate and slide along the axis).
- **Swingarm:** the long main island(s) ending at the rear axle plus small hardware enclosed by
  them; pivot at their front end.
- **ZX-6R:** uses its named meshes (BikeDefs `parts.steer_meshes` / `swing_meshes`).

At load `BikeVisual._rig_parts()` cuts those triangles into nodes `SteerPivot` (on the axis) ->
`ForkSlider`, and `Swingarm` (at the pivot), and reparents the wheels and levers. Driven by
`set_steer(steer_angle)`, `set_front_compression(susp_front)`, `set_rear_compression(susp_rear)`.
Rebake: `godot --path . res://scenes/part_islands.tscn -- --islands=<id> --bake --nopartsrig`
(without `--bake` it renders a red/green overlay for checking). `--nopartsrig` disables the rig.

Remaining limitations:
- Rear shock body/shaft are not separated (small, mostly hidden; they stay with the frame).
- ZX-6R fork is a single mesh, so stanchions and lowers slide together.
- Steering angle at speed is small (real countersteer is a few degrees), so it reads mostly at low
  speed.
- **Rider rig:** mitten hands (two finger bones), no toe bones.

## 8. Next steps

1. Rear brake as a separate input (touch control) for trail-braking with the rear.
2. Profile on a real Android device; drop clearance bisection iterations (7 -> 4) if needed.
3. 3D debug drawing of loads/forces (the telemetry already carries the values).
