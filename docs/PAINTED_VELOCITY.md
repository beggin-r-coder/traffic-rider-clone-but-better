# PAINTED VELOCITY — the Painted, Comic and Manga art styles

Four art styles, switched in **Settings → Graphics → Art style** (applies from the next run; the garage updates at once):

| Style | What it is |
|---|---|
| Original | the photographic look, unchanged |
| Painted | painted light, skies and grade (sections 1–6) |
| **Comic** (default from 0.6.0) | Painted plus a screen-space ink pass: outlines, flat colour, halftone, hatching (section 7) |
| Manga | the same ink pass in black ink on paper: screentone, hatching, solid blacks; tail lights keep their red |

Saves from before 0.6.0 move to Comic once (`art_v` in the save file); after that the player's choice is kept. Original is still there and unchanged.

![Comic (top) and Manga (bottom)](painted/comic_manga.jpg)

![Original (top) and Painted (bottom), same seed and moment](painted/compare_sunset.jpg)

![Painted: golden sunset, day, night, rain](painted/painted_times.jpg)

## 1. What was there before (Phase 0 audit)

Measured at v0.4.5 (commit `3a606be`, the baseline for this work):

- Rendering: Godot 4.7.2, Mobile renderer (Compatibility as fallback). There's one sun DirectionalLight3D with 1–4 shadow cascades depending on the preset. Ambient light and reflections come from the sky; tonemapping is ACES, with glow, depth fog and depth of field in the distance.
- Skies: 22 Poly Haven CC0 photo panoramas, catalogued in `assets/skies/polyhaven/skies.json` by time of day. `SkyLibrary.analyze()` derives the sun, fog and backdrop colours from the image.
- Materials: 16 lit custom spatial shaders (road, terrain, impostor trees, rider suit, car body, bike paint, city buildings and more), none with its own `light()`. There are also many StandardMaterial3D surfaces from imported models (bike parts, props, guard rails, cars).
- Load: forest scenes draw about 480–570 draw calls and 330k triangles; city scenes about 590–700 draw calls and 620–920k triangles (shadow passes included). Trees are depth impostors in MultiMeshes per chunk.
- There were already radial speed lines (`shaders/speed_lines.gdshader`) and a speed blur.

## 2. How it is built

```
Game.art_style (0 Original / 1 Painted, saved; --style=painted|original)
 ├─ SkyLibrary.dir()           → assets/skies/painted/ instead of assets/skies/polyhaven/
 ├─ GameWorld._build_environment
 │   ├─ PaintedStyle.tune_sky()          no HDR boost on painted whites; dimmer sky reflections
 │   ├─ PaintedStyle.grade_environment() 3D LUT split-tone, palette ambient, AgX tonemap
 │   ├─ PaintedStyle.apply_globals()     painted light globals for the time of day
 │   └─ PaintedStyle.tune_backdrop()     layered blue/violet distant ranges
 ├─ PaintedStyle node (Painted runs only)  converts materials as nodes enter the tree
 │   ├─ ShaderMaterial → its generated copy in visuals/shaders/painted/ (swapped in place, recorded)
 │   └─ StandardMaterial3D → painted_std stand-in (per-instance override; the mesh resource is untouched)
 ├─ PaintedStyle.restore_all() (Original runs)  puts back every shared material a Painted run changed
 └─ Hud: speed_lines → visuals/shaders/speed_streaks_painted.gdshader
```

**The original game stays as it was.**
- No original shader's behaviour changes. Painted-only code in `shaders/road.gdshader` sits inside `#ifdef PAINTED`, and only the generated copies define `PAINTED`.
- The sky shader's new `radiance_scale` defaults to 1.0, which leaves the image unchanged.
- No asset is modified. The Original path never creates a PaintedStyle node.
- Gameplay is the same. Autotests with the same seed give identical speeds, crashes and scores in both styles (see §5).

### 2.1 Painted light model — `visuals/shaders/painted_light.gdshaderinc`
A custom `light()` added to the end of every converted shader. Godot still supplies ambient light, reflections, fog and shadows.
- **Bands for the sun or moon**:
  - The mid band starts exactly at the terminator, with no wrap light, so surfaces facing away stay in shadow. The light band starts at N·L 0.5.
  - The edge softness (`pv_band_soft`) is crisp by day and almost smooth at night.
  - A gentle value fall-off inside the bands means a slope the sun only grazes is never much brighter than plain Lambert. Without it, HDR and glow on the Mobile renderer blew such slopes out to white.
- **Brush-broken terminator**: a tileable brush texture (`assets/visuals/textures/brushes/pv_brush.png`, made by `tools/paint_brush.py`) shifts where light turns to shadow, like a brush edge, and adds slight value variation inside lit areas.
- **Coloured shadow fill**: the sun's shadow side picks up a palette colour (violet or blue) instead of grey.
- **Shaped highlight**: a band-edged highlight whose size follows roughness. Metal tints it with its own albedo.
  - Only glossy surfaces get it (roughness under about 0.5: paint, chrome, visors). On foliage and asphalt a flat highlight read as cream patches.
  - The half vector is computed safely: looking straight into the sun made the trees in line with it render black (NaN).
- **Rim light** on silhouettes, strongest when looking towards the sun. It's for the bike, rider, cars and props only; environment shaders define `PV_NO_RIM`, because a big slope seen at a grazing angle counted as all silhouette.
- **Foliage translucency** (`BACKLIGHT`, written by the tree and grass shaders) works as in Godot's own model.
- Lamps and headlights keep a smooth falloff; bands apply to the sun and moon only.
- All controls are global shader uniforms (`project.godot [shader_globals]`: `pv_light_tint`, `pv_shadow_tint`, `pv_band_soft`, `pv_brush`, `pv_brush_scale`, `pv_rim`, `pv_spec`, `pv_brush_tex`, `pv_debug`). `PaintedStyle.PALETTES` sets them per time of day.

### 2.2 Shader variants — `tools/gen_painted_shaders.py`
- Copies every lit spatial shader in `shaders/` (16 of them) to `visuals/shaders/painted/`, adding `#define PAINTED` and the light include. Unshaded, additive and transparent shaders are skipped.
- **Re-run it after editing any shader in `shaders/`.**
- It also writes the `painted_std_*` variants (cull back, front or none, with or without alpha scissor) of `visuals/shaders/painted_std.gdshaderinc`.
- painted_std covers albedo colour and texture, vertex colour, roughness, metallic and specular (with textures and channels, ORM included), normal map, AO, UV1 scale and offset, and alpha scissor.

### 2.3 Material conversion — `scripts/visuals/painted_style.gd`
- A node is converted on the frame after it enters the tree, so its own script has already set its materials. Shadow-only proxies are skipped.
- StandardMaterial3D is converted only when painted_std reproduces every feature it uses. These keep their original material:
  - **emissive** materials (brake disc glow and lamps, which scripts animate),
  - transparent, unshaded and billboard materials,
  - materials using triplanar, detail, clearcoat, rim, subsurface or similar features.
- `--pvdump` prints a summary. Coast, day, R1: 139 conversions; 16 shared shaders swapped; 62 StandardMaterials converted. Skipped: 10 emissive, 7 transparent, 7 advanced feature, 1 unshaded.

### 2.4 Painted skies — `tools/paint_sky.py`
![The five painted skies](painted/skies.jpg)
- Five original illustrated panoramas: day, golden hour, sunset, blue-hour night and overcast/rain. Each is 4096×1066, in the same equirectangular upper-sky layout as the photo skies.
- Cumulus are built from merged puffs with billow puffs along the rim. Each heap is shaded in three tones (lavender shadow, peach mid, cream light), with a warm rim towards the sun, a flat darker base and haze near the horizon.
- They also carry brushed cirrus streaks, a painted sun glow and disc, stars and moon at night, and a banded cloud deck for overcast.
- Sun positions are known exactly, so the sun light lines up with the painted sun.

### 2.5 Grade, palette and atmosphere
- **Colour grade**: a 16³ 3D LUT built at run start, applied by Environment's own colour correction (part of the existing tonemap pass, so no extra screen pass). It gives violet or blue shadows, warm highlights, slightly lifted coloured blacks and richer mid saturation.
- **Tonemapper**: AgX, because ACES shifts painted hues. For tuning, `--pv_tm=linear|filmic|aces|agx` and `--pv_exp=X` are available.
- **Ambient**: 70% palette colour and 30% sky, so shadows stay deep and coloured instead of washed out by the bright pastel sky.
- **Sky reflections** are dimmed to 55% (`radiance_scale`); the extra HDR sun boost on white clouds is turned off.
- **Distant ranges** use layered saturated blues by day and violets at sunset and night.
- **Road** (painted copy only): a flat, cool asphalt colour keeping 22% of the scanned grain, softer normals and no crack detail fighting the art.

### 2.6 Illustrated speed streaks — `visuals/shaders/speed_streaks_painted.gdshader`
![Speed streaks at full strength](painted/speed_streaks.jpg)
- Crisp tapered wedges like inked anime speed lines, mostly warm-white with a few cool strokes, densest at the screen edges.
- The HUD drives them exactly like the old lines: they start at 170 km/h and reach full strength at 280 km/h.

## 3. Debug switches
| Flag | Effect |
|---|---|
| `--style=painted` / `--style=original` | override the saved art style |
| `--pv_off` | Painted skies, grade and palette, but standard shading (to judge the light model alone) |
| `--pvdump` | print what was converted and why things were skipped |
| `--pv_tm=agx\|linear\|filmic\|aces`, `--pv_exp=X` | tonemapper and exposure for tuning |
| `--pv_rim=X --pv_spec=X --pv_brush=X --pv_soft=X --pv_fill=X` | override the painted light settings |
| `--pv_debug=1\|2\|3` | sun/moon attenuation (shadows) only / plain N·L only / no lamp light |

## 4. Status: implemented, tested, deferred

**Implemented and checked on screenshots** (Compatibility renderer at 1280×720 for coast day, sunset, night and rain in chase and cockpit views, plus Mobile renderer):
- painted skies (5),
- painted light model on all 16 lit shaders plus StandardMaterial3D,
- palettes per time of day,
- LUT grade, AgX and palette ambient,
- painted road,
- painted backdrop ranges,
- illustrated speed streaks,
- the Art style setting (saved) and its flags.

**Regression tests**: autotests (40 s) on forest, city at night, coast in rain, desert at sunset and snow, on both bikes, in both styles: no script errors. With the same seed both styles produce the same speeds, crashes and scores.

**Mobile (Vulkan) renderer**: rendered on this machine (software Vulkan) at sunset and day on the coast. It matches the Compatibility renderer after the fixes in §2.1, which came from comparing the two.

![Painted on the Mobile renderer: sunset, day](painted/mobile_renderer.jpg)

**Not yet tested**:
- **On a real phone.**
- **Per-pixel GPU cost on a phone.** The software renderer here runs at 1–2 fps, so frame times can't be measured. `light()` adds one texture read and some ALU per lit pixel per light. Check with the in-game performance overlay on a device before making Painted the default.
- **Shader compile hitches** the first time each painted variant appears. The existing shader warm-up doesn't cover the painted copies yet.

**Deferred**:
- Selective outlines for Painted (Comic and Manga have screen-space outlines; see section 7).
- Slow cloud drift.
- Per-biome palettes (forest, city, desert, snow currently use the time-of-day palette).
- Painted versions of the terrain, rock and vegetation textures (they still use the photo textures, under painted light and grade).
- Painted wet-road reflections.
- Neon city-in-the-rain palette (the rainy night city in the references).

**Asset needs for the next steps**: hand-painted (or generated) tileable textures for grass, rock and cliff, sand and snow at 512–1024 px with matching normals; a stylised foliage atlas for the impostor baker; optionally a few cloud cards for parallax.

## 5. Measurements (Compatibility renderer, coast, sunset, High preset, auto quality off, 6 s windows)
| Style | draw calls (avg / max) | triangles |
|---|---|---|
| Original | 492 / 565, 528 / 615, 515 / 612 | 529k–578k |
| Painted | 513 / 610, 571 / 686, 472 / 560 | 543k–617k |

Draw calls and triangles are the same within run-to-run noise: traffic placement varies, and Original's own windows differ by about 7%. Material conversion reuses one painted material per source material, so batching is unchanged. **No performance gain is claimed, and the per-pixel cost on a phone is unmeasured.**

## 6. Files
- `tools/paint_sky.py`, `tools/paint_brush.py`, `tools/gen_painted_shaders.py` — generators (deterministic seeds)
- `assets/skies/painted/` — painted skies and catalogue
- `assets/visuals/textures/brushes/pv_brush.png` — brush texture
- `visuals/shaders/painted_light.gdshaderinc`, `painted_std.gdshaderinc`, `speed_streaks_painted.gdshader`
- `visuals/shaders/painted/` — generated copies (do not edit)
- `scripts/visuals/painted_style.gd` — the controller
- `visuals/shaders/comic_post.gdshader`, `visuals/shaders/comic_2d.gdshader`, `scripts/visuals/comic_post.gd` — Comic and Manga ink pass
- Changed: `scripts/game.gd` (setting), `scripts/sky_library.gd` (catalogue per style), `scripts/game_world.gd` (hooks), `scripts/hud.gd` (streaks), `scripts/main_menu.gd` (setting row), `shaders/road.gdshader` (`#ifdef PAINTED` only), `shaders/sky_panorama.gdshader` (`radiance_scale`, default 1), `project.godot` (shader globals), `export_presets.cfg` (catalogue include)

## 7. Comic and Manga — the ink pass

`visuals/shaders/comic_post.gdshader`, placed by `scripts/visuals/comic_post.gd` (`ComicPost.attach(camera)`).

**How it works**
- A full-screen quad, parented to the camera, reads the rendered frame (`hint_screen_texture`) and depth (`hint_depth_texture`).
- It is drawn first in the transparent pass (render priority −128), so rain, lens flares and glass still draw on top.
- It sits on its own render layer (`1 << 19`); the mirror camera and the wet-road reflection camera leave that layer out.
- **Outlines**: depth jumps (silhouettes, the horizon) plus strong value edges, thinning with distance.
- **Flat colour**: luminance posterised into 5 steps, hue kept per pixel. Comic lifts the darks a little and split-tones them (teal shadows, warm lights).
- **Printing**: halftone dots in the mid-darks, diagonal hatching and cross-hatching in the deep shadows, light paper grain.
- **Manga**: paper white above about 76 % value, screentone dots sized by value, hatching, solid ink in the deepest shadows. Strongly saturated reds (tail lights, speedo) keep their colour.
- **Menu**: the home-screen key art uses a 2D version (`visuals/shaders/comic_2d.gdshader`); the garage showroom uses the same 3D pass.

**Colour pipeline (measured, not assumed)**
- The screen texture is the frame *before* tonemapping: linear HDR on Mobile, and sRGB-encoded (clamped) on Compatibility. If the environment's tonemapper ran again over the inked image, paper would turn grey and ink would wash out.
- So while the pass is active the pass applies the engine's own AgX curve itself (copied from Godot 4.7.2's `tonemap.glsl`: allenwp curve, same contrast, white and exposure), and the environment is switched to Linear at exposure 1. The original settings are kept in metadata and restored when the pass goes away.
- With the ink off (`--ink=0`), the frame matches the un-inked frame on both renderers: sky and cloud samples within 1–3 of 255, mean difference 4/255 on Mobile.
- Manga turns off the colour grade LUT, which would tint the paper.

![Mobile (Vulkan) renderer: Comic and Manga, coast at sunset](painted/comic_manga_mobile.jpg)

![Garage showroom: Comic and Manga](painted/comic_manga_garage.jpg)

**Debug flags**

| Flag | Effect |
|---|---|
| `--style=comic` / `--style=manga` | override the saved art style |
| `--ink=X` | ink strength (0 = pass-through, to check colour fidelity) |
| `--noink` | Comic/Manga without the ink pass |

Two more checks used while building the pass: `--ink=-0.5` shows a tone-threshold mask, and `--ink=-9.4` outputs a constant level of 0.4.

**Tests**
- Autotests (20 s, coast, seed 7) in Original, Painted, Comic and Manga: identical speeds, near-misses and scores, and no script errors.
- Screenshots: Compatibility renderer for coast, desert, forest, snow and city at day, sunset and night, in chase and cockpit views, plus the menu and garage. Mobile renderer for coast at day and sunset.
- Draw calls (coast, 6 s windows): Painted 422 / 450, Comic 422 / 452. The pass adds one draw.

**Cost, not measured on a phone**: one screen copy, one depth read, and per pixel 5 colour taps, 5 depth taps and a few dozen ALU ops. Check with the in-game performance overlay on a device. If it is too heavy for low-end phones, Painted or Original is one setting away.

**Known limits**
- Outlines come from depth and value only (no normals on the Compatibility renderer), so creases inside one surface are not inked.
- Dots and hatching are screen-aligned (classic print), so they don't slide with the world.
- Effects drawn after the pass (rain, flares) are not tonemapped while it is active. They are clamped to white and still look right in the screenshots.

## Brush UI (0.7.0)

The menus and HUD use a red / black / cream brush-ink look that fits the Comic and Manga styles.

- **Kit**: `scripts/ui/brush_ui.gd` (`BrushUI`) has the colours, fonts (Permanent Marker for titles, Bangers for numbers), stroke style boxes, labels and buttons. `tools/paint_ui.py` generates the stroke, splatter, slash, halftone and edge-burst textures in `assets/ui/brush/`.
- **Home**: brush logo, a red RIDE stroke, ink GARAGE and SETTINGS strokes, and cash and gem pills. Comic and Manga use pre-rendered key art (`assets/ui/menu_bg_comic.jpg`, `menu_bg_manga.jpg`).
- **Mode select** (testing): RIDE opens it. Pick One-Way, Two-Way or Time Trial, then cycle route, time, weather, camera and style, and press RIDE.
- **HUD**: brush score plate, an xN combo box with a timer bar, `BrushSpeedo` (slanted rev segments, big speed, gear box), NEAR PASS! / PERFECT PASS! splashes, and a red speed burst at the screen edges above about 190 km/h.
- **Results**: RIDE COMPLETE screen with the score, NEW RECORD, top speed, near passes, distance, best and earnings, plus RIDE AGAIN and MAIN MENU.
- **Feel**: the ink pass is more saturated, the camera FOV opens wider at top speed, speed streaks start at 135 km/h, and there is a little extra high-speed shake. Handling and scoring are unchanged (autotests match across styles).

Dev flags: `--menu --modes --shot=` shows mode select, `--fakepass=T` fires a combo splash, and `--overshot=PATH` with `--autotest --crashat=2` shows the results screen.

## 3D roadside trees (0.7.1)

Near trees are real 3D meshes; the baked impostors now only fill the distance.

- **Assets**: `tools/paint_foliage.py` cuts leaves and twigs out of Poly Haven (CC0) leaf sheets and composes a 2048 px foliage atlas: fir branch sprays, broadleaf clumps, feathery fronds, a fir crown, a bush clump, and a tiling bark cell.
- **Trees**: `scripts/tree_gen.gd` (`TreeGen`) generates firs (whorls of drooping sprays plus a crossed crown), young firs, broadleaves, coastal trees (forked trunk, several canopy lobes) and bush-trees. Each is 230-660 triangles, made at load in a few milliseconds. Foliage normals point out of the canopy volume, so a tree shades as one mass. Each impostor species maps to a generator and a scale.
- **Shader**: `shaders/tree.gdshader` uses one surface and one material per tree group (bark has negative UVs and tiles in its own atlas cell). It does alpha-cut foliage with mip coverage boost, wind sway and flutter, per-tree colour variation, backlight, and frost on the snow route (an `instance uniform`). Per-vertex data lives in UV2 because vertex colours don't reach MultiMesh instances reliably on the Compatibility renderer.
- **Range**: 3D within 75 m (Medium) or 140 m (High/Ultra); Low keeps impostors only. The switch is per 40 m chunk via visibility ranges with a 6 m margin. `--trees3d=N` overrides the range.
- **Budget**: about 10 draw calls per chunk (5 generators x 2 variants). Roughly 150-200k triangles in view at High on the forest route. This was estimated from the counts, not measured on a phone.
- **Grade**: in Comic, the road's Painted asphalt is now neutral charcoal and the shadow LUT and ambient are mostly neutral, so the road no longer turns blue.
