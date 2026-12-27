# Open Tactical Lab — arenas, maps and mods

Everything in this folder is procedural greybox geometry built from Godot primitive meshes (`BoxMesh`, `CylinderMesh`, `SphereMesh`, `PlaneMesh`, `QuadMesh`) and `ShaderMaterial`s from `renderer/shaders/`. There are **no textures, `.glb`, `.tres` or binary assets** anywhere in `maps/`, `renderer/` or `mods/`.

World convention: **+Y up**, spawn near the origin looking toward **−Z**, units in metres. Every arena `extends Node3D`, builds itself in `_ready()` → `_build()`, and exposes `get_spawn_transform() -> Transform3D` and `get_map_id() -> String`.

## Files

| File | `class_name` | Role |
| --- | --- | --- |
| `map_materials.gd` | `OTLMapMaterials` | Cached material factory (`surface`, `lane`, `target`) and primitive builders (`box`, `multimesh`) |
| `map_loader.gd` | `OTLMapLoader` | `load_map(map_id)`, `map_ids()`, `has_map(map_id)` |
| `tac_site_a.gd` | `OTLMapTacSiteA` | Bombsite greybox (`tac_site_a`) |
| `long_lane_arena.gd` | `OTLMapLongLaneArena` | 80 m flagship lane (`long_lane_arena`) |
| `cqb_duel_box.gd` | `OTLMapCqbDuelBox` | Close-quarters duel room (`cqb_duel_box`) |
| `vertical_arena.gd` | `OTLMapVerticalArena` | Three-tier verticality arena (`vertical_arena`) |
| `default_arena.gd` | `OTLMapDefaultArena` | Built-in flat fallback (`default`) used when a map id is unknown |

Mods live in `godot/mods/`:

| File | `class_name` | Role |
| --- | --- | --- |
| `mod_loader.gd` | `OTLModLoader` | Lazy loader: `load_mod(mod_id, parent)`, `is_loaded(mod_id)` |
| `grid_cover/mod.gd` | `OTLGridCoverMod` | `grid_cover` mod (Drill #12): grid-snapped walls / ramps / cones |
| `grid_cover/grid_cover.tscn` | — | Optional scene wrapper around `mod.gd` |
| `grid_cover/README.md` | — | Mod API and placement rules |

## Loading an arena

```gdscript
var arena: Node3D = OTLMapLoader.load_map(map_id)   # knows tac_site_a, long_lane_arena, cqb_duel_box, vertical_arena
add_child(arena)                                    # _ready() builds the geometry (colliders included)
var spawn_xf: Transform3D = arena.get_spawn_transform()
```

* `OTLMapLoader.map_ids()` returns `["tac_site_a", "long_lane_arena", "cqb_duel_box", "vertical_arena"]`.
* `OTLMapLoader.has_map(id)` is `true` for those four ids.
* An unknown id pushes a warning and returns `OTLMapDefaultArena` (map id `default`), so the game always has a floor.
* The loader does **not** call `get_spawn_transform()` or `get_map_id()` for you — the returned value is statically typed `Node3D`.

## Arenas at a glance

| Map id | Interior (X × Z) | Wall height | Spawn (`get_spawn_transform().origin`) | Theme |
| --- | --- | --- | --- | --- |
| `tac_site_a` | 24.0 × 26.5 m — x ∈ [−12, +12], z ∈ [−17.5, +9] | 6 m | (0, 0, 0), looking −Z | Bombsite greybox: open site floor, heaven platform, side cubbies |
| `long_lane_arena` | 16.0 × 80.0 m — x ∈ [−8, +8], z ∈ [−72, +8] | 7 m (backstop 8 m) | (0, 0, 0), looking −Z | Flagship long-range lane, 72 m sightline |
| `cqb_duel_box` | 17.2 × 20.0 m — x ∈ [−8.6, +8.6], z ∈ [−10, +10] | 5 m | (0, 0, 0), identity basis | Tight duel room: corner pylons, crates, raised rear deck |
| `vertical_arena` | 29.2 × 29.6 m — x ∈ [−14.6, +14.6], z ∈ [−15, +14.6] | 10 m | **(0, 0, 6)**, looking −Z | Three tiers: ground 0 m, balconies 3 m, gantries 6 m |
| `default` (fallback) | 24.0 × 16.0 m — x ∈ [−12, +12], z ∈ [−13, +3] | 4 m | (0, 0, 0), looking −Z | Flat fallback with range markers |

### `tac_site_a` — bombsite greybox

* **Open site floor** — the entire volume x ∈ [−12, 12], z ∈ [−17.5, −7.0] is kept free of solids from the floor up, so every drill target (the engine scatters targets out to x ≈ ±11.2, y 0.2–3.6, z down to −16.8) stays visible from the whole player area.
* **Entry area / spawn** — z −6.5 … +9 around the spawn at (0, 0, 0).
* **Heaven** — platform top at y = 3.2 m, x ∈ [−12, −7.4], z ∈ [3.2, 9.0] (SW corner behind the spawn), solid base below, slim non-colliding hand rails on its two open edges. A 2.4 m wide ramp (x −9.8 … −7.4) climbs from the floor at z = −1.4 to the platform edge at z = 3.2 (rise 3.2, run 4.6, ≈ 34.8°).
* **Cubbies** — four 2.8 m tall stub walls proud of the side walls (x ±9.5 … ±12.0) at z −7.2 … −6.6 and z −2.5 … −1.9, forming two side alcoves per side. They sit outside the spawn→target fan, so they never shadow the site from the spawn point.
* **Site marker** — amber perimeter square (7.0 × 5.8 m) and centre cross centred on `get_site_center()` = (0, 0, −11.5), plus soft corner brackets.
* **Spawn paint** — cyan start line behind the spawn and two short amber entry ticks.
* **Longest sightline** — 26.5 m front-to-back (17.5 m from the spawn to the front wall).
* **Detail layer** — `FloorPlateLayer` MultiMeshInstance3D: 1.15 m matte-grid plates on a 1.25 m pitch (19 × 21 grid, skipping the heaven footprint and cubby stubs).

### `long_lane_arena` - flagship lane (Drills #19, #20 and #21)

* **Lane** — interior x ∈ [−8, +8] (16 m wide), rear wall inner face z = +8, backstop inner face z = −72 → an unobstructed **72 m** sightline from the spawn at (0, 0, 0).
* **Walls** — 7 m tall side walls with kick plates and an upper trim band; 8 m tall backstop with a darker lower panel, amber range strip at y = 3.4 and two brushed-metal buttress ribs.
* **Distance markers** — emissive amber cross-lane floor strips and wall plaques every 10 m at z = −10, −20 … −70. Continuous cyan guide lines at x = ±7.0, centre dashes on a 2.6 m pitch, cyan start line at z = 0.6.
* **Cover** — two low cover blocks near the spawn (metal crate at x 2.5, z −3.4, top 1.28 m including its lid; concrete barrier at x −2.6, z −4.0, top 0.90 m). Both sit below the 1.4–2.2 m target band, and sightlines from the 1.6 m eye to the lower edge of the nearest drill targets (Drill 19 at z = −12, Drill 21 at z ≤ −35) pass over them. Pilasters (0.30 m deep, inner face at |x| = 7.7) stand on both walls every 10 m; nothing else is inside the lane.
* **Targets** — the engine's `long_range_tap_reset` places targets 35–58 m away at y = 1.65 ± 0.25 with |x| up to 7.0 (plus radius), and `moving_target_projectile_lead` sweeps z = −12 at |x| ≤ 5 + radius; the 8.0 m half-width clears both with margin even under the largest preset radius scale.
* **Detail layer** — `FloorTileLayer` MultiMeshInstance3D: 1.4 m matte-grid tiles on a 1.5 m pitch, 11 columns (x −7.5 … +7.5) × 51 rows (z +6.5 … −68.5).

### `cqb_duel_box` — close-quarters duel room

* **Footprint** — x ∈ [−8.6, +8.6], z ∈ [−10, +10], walls 5 m tall, spawn (0, 0, 0).
* **Corner pylons** — 2.0 × 2.0 m blocks, 3.6 m tall, in all four corners (x ±6.6 … ±8.6, z ±8.0 … ±10.0) with kick bases, metal bands, trim caps and an amber corner pip.
* **Wall buttresses** — colliding 0.35 m proud × 0.5 m wide × 3.4 m tall stubs on both side walls at z = −2.6 and z = +3.4.
* **Crates** — tops ≤ 1.05 m: metal crate at (−4.4, 0.6), concrete crate at (4.6, 1.2), front side crates at (±6.7, −6.4), low barrier at (0.4, 3.4).
* **Raised rear deck + ramp** — deck top y = 0.9 m, x ∈ [−6.6, 6.6], z ∈ [8.2, 10.0], with a 2.4 m wide ramp (thickness 0.24 m) climbing from the floor at z = 5.2 to the deck edge at z = 8.2 (run 3.0, ≈ 16.7°). Two small deck crates (top 1.65 m) at x = ±5.5, z = 9.5.
* **Doorways** — flush, non-colliding door frames (jambs, lintel, dark panel, amber header strip, cyan threshold, amber pips) on the front wall (z = −10, on the floor), the rear wall (z = +10, standing on the deck) and both side walls at z = 0.
* **Spawn / floor paint** — cyan 1.6 m spawn frame, amber centre dashes toward the front wall, amber range line at z = −8.6, short amber ticks on the r = 7.0 m ring.
* **Clear volumes** — the engine places targets relative to the spawn at (0, 0, 0) at y ≈ 1.6: the Drill 09 ring (r 6.64–7.36 m, any direction) passes over only floor paint and the low ramp/deck (≤ 0.91 m), and the Drill 11 arc behind the spawn (r 8.6–9.4 m) passes over the rear deck (top 0.9 m, below the 1.2 m target bottoms). The Drill 14/17 scatter box (x ±5.4, z −9.4 … −3.6, y 0.6–2.3) is completely free of solids — the nearest blocks are the front side crates (inner faces at |x| = 5.9). All floor-level cover is ≤ 1.08 m; the only taller blocks are the deck crates (top 1.65 m at r ≈ 11 m).
* **Open floor** — diagonal between opposite corner pylons ≈ 23 m; typical engagement lines across the crates are 5–10 m.
* **Detail layer** — `FloorPlateLayer` MultiMeshInstance3D: 1.15 m matte-grid plates on a 1.25 m pitch; plates under the pylons and the rear deck are skipped.

### `vertical_arena` — three-tier verticality arena (Drill #15)

* **Footprint** — x ∈ [−14.6, +14.6], z ∈ [−15, +14.6], walls 10 m tall. **Spawn at (0, 0, 6)** (Drill 15's `player_spawn`), looking −Z.
* **Ground tier (y = 0)** — full floor. The central canyon x ∈ [−9.8, 9.8] is open to the sky for its entire length so targets anywhere in x ±9, y 1.2–6.5, z −14 … −2 (world) are unobstructed.
* **Mid balconies (y = 3.0)** — solid blocks x ±9.8 … ±14.6, z −14.6 … 14.4 (4.8 m wide, 29 m long) with metal decks, a dark band at 1.5 m, amber edge lights, a cyan safe-walk line and non-colliding guard rails (0.9 m) on the canyon side. The rail has a gap at z 10.45 … 13.15 where the ground ramp lands.
* **Top gantries (y = 6.0)** — slabs x ±9.8 … ±14.6, z −14.6 … +6.5, 0.45 m thick, on four 0.45 m columns per side standing on the mid balcony (the slab underside sits at y = 5.55, giving 2.55 m of headroom above the 3.0 m deck). Guard rails on the canyon side and at the open south end, with a gap for the ramp landing.
* **Ground → Mid ramps** — 2.4 m wide at z = 11.8 (south end): foot at |x| = 5.0 (y 0) climbing to |x| = 9.8 (y 3.0), run 4.8 m, ≈ 32°, with metal slab, dark curbs, cyan foot line and two support posts.
* **Mid → Top ramps** — 2.4 m wide at |x| = 12.2: foot on the balcony at z = 12.4 (y 3.0) climbing toward −Z to z = 6.5 (y 6.0), run 5.9 m, ≈ 27°, landing flush with the gantry's south edge, with cyan foot and landing lines and support posts.
* **Ground cover** — low blocks only (tops ≤ 0.65 m) in the canyon at z ≥ −0.95: two 2.2 × 0.6 m blocks at (±3.8, 1.4) and a 2.8 × 0.65 m metal block at (0, −0.5). Nothing solid inside the drill target volume x ±9.5, y 0.7–7.0, z −14.5 … −1.5.
* **Spawn paint** — cyan 2.0 m frame around (0, 0, 6), cyan centre guide, amber start line at z = −1.6.
* **Detail layer** — `FloorPlateLayer` MultiMeshInstance3D: 1.6 m matte-grid plates on a 1.8 m pitch across the ground tier (plates under the balconies skipped).

### `default` — built-in fallback

Flat 24 × 16 m greybox (x ∈ [−12, 12], z ∈ [−13, +3], walls 4 m) with range markers, a centre guide, a cyan start line and a 15 × 10 MultiMesh floor-plate layer. Returned by `OTLMapLoader.load_map()` for any unknown id.

## Drill → map table

Source of truth: `content/drills/*.toml` (21 drills). `player_spawn` is relative to the arena's `get_spawn_transform()`; all drills look toward −Z (yaw 0, pitch 0).

| # | Drill id | Map | `mod_required` | `player_spawn` | `bounds_min` → `bounds_max` |
| --- | --- | --- | --- | --- | --- |
| 01 | `01_static_grid_acquisition` | `tac_site_a` | — | (0, 0, 0) | (−11, 0, −13) → (11, 3.2, 8) |
| 02 | `02_micro_flick_head_line` | `tac_site_a` | — | (0, 0, 0) | (−11, 0, −13.5) → (11, 3.2, 8) |
| 03 | `03_smooth_linear_tracking` | `tac_site_a` | — | (0, 0, 0) | (−12, 0, −14) → (12, 3.2, 9) |
| 04 | `04_reactive_strafe_tracking` | `tac_site_a` | — | (0, 0, 0) | (−12, 0, −14) → (12, 3.2, 9) |
| 05 | `05_multi_target_switching` | `tac_site_a` | — | (0, 0, 0) | (−11, 0, −17) → (11, 3.2, 8) |
| 06 | `06_angle_hold_reaction` | `tac_site_a` | — | (0, 0, 0) | (−11, 0, −15) → (11, 3.2, 8) |
| 07 | `07_pre_aim_pathing` | `tac_site_a` | — | (0, 0, 0) | (−12, 0, −13) → (12, 3.2, 8) |
| 08 | `08_peek_cover_discipline` | `tac_site_a` | — | (0, 0, 0) | (−11, 0, −13) → (11, 3.2, 8) |
| 09 | `09_spatial_audio_to_angle` | `cqb_duel_box` | — | (0, 0, 0) | (−7, 0, −7) → (7, 2, 7) |
| 10 | `10_outnumbered_isolation` | `tac_site_a` | — | (0, 0, 0) | (−11, 0, −13) → (11, 3.2, 8) |
| 11 | `11_utility_flash_turn_react` | `cqb_duel_box` | — | (0, 0, 0) | (−7, 0, −7) → (7, 2, 7) |
| 12 | `12_rapid_cover_build_edit` | `tac_site_a` | **`grid_cover`** | (0, 0, 0) | (−11, 0, −16) → (11, 3.2, 8) |
| 13 | `13_camera_offset_peek_advantage` | `tac_site_a` | — | (0, 0, 0) | (−11, 0, −14) → (11, 3.2, 8) |
| 14 | `14_close_quarters_burst_confirm` | `cqb_duel_box` | — | (0, 0, 0) | (−7, 0, −9) → (7, 2, 7) |
| 15 | `15_verticality_high_ground_retake` | `vertical_arena` | — | **(0, 0, 6)** | (−14, 0, −14) → (14, 7, 14) |
| 16 | `16_zone_third_party_rotation` | `tac_site_a` | — | (0, 0, 0) | (−12, 0, −15) → (12, 3.2, 8) |
| 17 | `17_velocity_gate_counter_strafe` | `cqb_duel_box` | — | (0, 0, 0) | (−7, 0, −9) → (7, 2, 7) |
| 18 | `18_recoil_trace` | `tac_site_a` | — | (0, 0, 0) | (−11, 0, −12) → (11, 3.2, 8) |
| 19 | `19_moving_target_projectile_lead` | `long_lane_arena` | — | (0, 0, 0) | (−6.5, 0, −4) → (6.5, 2, 5) |
| 20 | `20_cold_start_diagnostic_gauntlet` | `long_lane_arena` | — | (0, 0, 0) | (−7.5, 0, −48) → (7.5, 4, 7) |
| 21 | `21_long_range_tap_reset` (flagship) | `long_lane_arena` | — | (0, 0, 0) | (−6.5, 0, −5) → (6.5, 2, 5) |

Per-map summary: `tac_site_a` serves Drills 01–08, 10, 12, 13, 16, 18 (14 drills); `cqb_duel_box` serves 09, 11, 14, 17; `vertical_arena` serves 15; `long_lane_arena` serves 19, 20 and 21. Drill 12 is the only drill with `mod_required = "grid_cover"`; every other drill needs no mod.

Player bounds are movement clamps in the engine and are allowed to sit slightly outside or inside the arena's collider walls; the arena colliders (floor, walls, major blocks) stop the player at the real inner faces.

## Drill target volumes vs. arena geometry

The engine (`crates/sim_core/src/engine.rs`) computes target positions relative to `player_spawn` and renders them regardless of walls, so each arena was laid out around the real TOML parameters:

| Map | Target envelope (relative to spawn) | Guarantee |
| --- | --- | --- |
| `tac_site_a` | x ∈ [−11.2, 11.2], y ∈ [0.2, 3.6], z ∈ [−16.8, −7.0] | Bombsite floor z ≤ −7.0 is completely free of solids; the front wall sits at z = −17.5 |
| `long_lane_arena` | y ∈ [1.0, 2.3], z ∈ [−58.3, −7], x ∈ [−7.7, 7.7] (worst case: Drill 21 in the largest preset radius; Drill 20 mini-rounds z −10 … −46, x ±6) | 16 m lane (±8.0), only low cover near the spawn |
| `cqb_duel_box` | ring r ∈ [6.6, 7.4] any direction at y 1.6 (Drill 09); arc r ≈ 9 behind the spawn (Drill 11); box x ±5.4, z −9.4 … −3.6, y 0.6–2.3 (Drills 14/17) | Ring r 6.64–7.36 and arc r 8.6–9.4 pass only over geometry ≤ 0.91 m; the scatter box x ±5.4, z −9.4 … −3.6 is solid-free; room 17.2 × 20.0 m |
| `vertical_arena` | x ∈ [−9.5, 9.5], y ∈ [0.7, 7.0], z ∈ [−14.5, −1.5] (Drill 15, spawn at z = 6) | Central canyon x ±9.8 is open to the sky; ground cover ≤ 0.65 m only at z ≥ −0.95 |

### Resolved content mismatch — Drill 20 "LongTap" mini-round

The graphics review flagged that `20_cold_start_diagnostic_gauntlet.toml` ran on `tac_site_a` (front wall at z = −17.5) while its sixth mini-round (`MiniKind::LongTap` in `engine.rs`, `pick_gauntlet_pos`) places its single target at **z = −32 … −46**, x ∈ [−6, 6], y = 1.6 relative to the spawn at (0, 0, 0) — i.e. behind that wall.

**Fix (content only):** Drill 20 now declares `map = "long_lane_arena"` (interior x ±8, z −72 … +8) with `bounds_min = [-7.5, 0.0, -48.0]`, `bounds_max = [7.5, 4.0, 7.0]`. Every gauntlet mini-round fits the lane: Grid 5×3 at z = −11 (x ±4.4), Flick at z = −10 (x ±5), Track bounce at z = −11 (x ±5), Peek at z −12 … −9.5 (x ±2.5 … 5.5), Gate scatter box x ±5, y 1.0–2.2, z −12 … −7, LongTap at z −32 … −46 (x ±6). The lane's low cover near the spawn tops out at 1.28 m, below the 1.4–2.2 m target band, so all six rounds are visible from the spawn. The bombsite stays brief-faithful at 24 × 26.5 m and no engine code changed.

## Mods

`grid_cover` is loaded lazily and never referenced at startup:

```gdscript
var cover: Node = OTLModLoader.load_mod("grid_cover", arena)   # null for unknown ids
if OTLModLoader.is_loaded("grid_cover"):
	cover.toggle_edit()
	cover.set_kind("wall")            # "wall" | "ramp" | "cone"
	cover.place_at_aim(camera)        # 4 m ahead (or the camera's hit point), snapped to 0.5 m
	cover.undo_last()
	cover.reset_edits()
	print(cover.get_edit_count())     # 0..40
```

`OTLModLoader.load_mod(mod_id, parent)` only calls `load("res://mods/%s/mod.gd" % mod_id)` when invoked for a safe id (lowercase letters, digits, underscores, ≤ 64 chars); it returns `null` and warns for unknown ids. `OTLModLoader.known_mod_ids()` returns `["grid_cover"]`. See `mods/grid_cover/README.md` for the full mod API and piece dimensions.

## Conventions used by every arena

* Tabs for indentation; `new()` / `instantiate()`; `.connect(callable)`; `create_tween()` only where needed (none in the arenas).
* Geometry: `OTLMapMaterials.box(parent, size, pos, material, collide, prefix)` adds a `BoxMesh` `MeshInstance3D` and, when `collide` is true, a child `StaticBody3D` ("Body") → `CollisionShape3D` ("Shape") → `BoxShape3D`. Floor, perimeter walls, tiers, ramps and major blocks always collide; rails, trims, strips and paint do not.
* Materials: `OTLMapMaterials.surface(pattern, color, roughness, metallic, grid_scale)` (pattern 0 concrete, 1 brushed metal, 2 matte grid, 3 dark trim), `OTLMapMaterials.lane(color, energy)` for emissive markers, `OTLMapMaterials.target(rim_color)` for target-rim decoration. All are cached `ShaderMaterial`s.
* Each arena has exactly one `MultiMeshInstance3D` detail layer (`FloorPlateLayer` / `FloorTileLayer`) with shadow casting off.
* Meshes used: `BoxMesh` for everything solid; `CylinderMesh` in the mod's cone; `SphereMesh`/`CylinderMesh` in the target visuals (`renderer/target_visual.gd`). No `CapsuleMesh`, no `TorusMesh`, no image textures.
* All `class_name`s start with `OTL`.
