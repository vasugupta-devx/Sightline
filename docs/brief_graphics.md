# Brief — graphics-and-maps-artist (Godot renderer, arenas, grid_cover mod)

Workspace root: `C:\Users\Vasu1\OneDrive\Documents\Aimlabs`. Godot is **not** installed here: you cannot run it.
Write careful, conventional Godot 4.3 GDScript / .tscn / .gdshader. No third-party downloads. No TODOs — every file complete.

## Ownership (only these paths)
`godot/renderer/`, `godot/maps/`, `godot/mods/grid_cover/`, `godot/mods/mod_loader.gd`.
Never touch `godot/project.godot`, `godot/main.gd`, `godot/ui/`, `godot/autoload/`, `content/`, `crates/`.

## Clean-room + budget
100% original procedural geometry + shaders. No image/model/audio files, no trademarked names. Allowed map ids:
`tac_site_a`, `long_lane_arena`, `cqb_duel_box`, `vertical_arena`. BoxMesh/PlaneMesh/CylinderMesh/SphereMesh/QuadMesh,
ShaderMaterial, MultiMeshInstance3D only. Install budget is < 350 MB so zero large assets.

## Conventions
- Godot 4.3 Forward+. `res://` = `godot/` folder. Window 1920x1080, stretch `canvas_items`.
- Every `class_name` MUST start with `OTL`. World: +Y up, player spawns near origin looking toward -Z, units = meters.
- GDScript 4 only: tabs for indentation, `new()` / `instantiate()`, `.connect(callable)`, `create_tween()`, typed where easy.
- Shaders: `shader_type spatial` / `sky`. Only safe render_mode flags (`unshaded`, `cull_back`). No external textures — procedural from world position / UV / TIME.

## Arena ids and ranges (main.gd calls `OTLMapLoader.load_map(map_id)` and adds the returned Node3D)
- `tac_site_a` — bombsite-entry greybox, ~24 x 16 m: corners, cubbies, raised "heaven" platform ~3.2 m with ramp, site marker, sightlines ≤ ~25 m.
- `long_lane_arena` — FLAGSHIP arena for Drill #21: clean sightline from spawn (z≈0) to z≈-70; lane ~14 m wide, walls ~7 m tall, emissive distance markers every 10 m, backstop wall at z≈-72, a couple of cover blocks near spawn. Targets appear near y 1.4–2.2, x in [-5, 5].
- `cqb_duel_box` — ~16 x 16 m tight room: corners, doorways, ramp, crates; sightlines < 12 m.
- `vertical_arena` — multi-tier ~30 x 30 m: ground, mid platform ~3 m, top platform ~6 m, connected by ramps/bridges.
Each arena: `extends Node3D`, builds geometry in `_ready()`, StaticBody3D + BoxShape3D colliders for floor/walls/major blocks, a MultiMeshInstance3D detail layer (floor tiles or studs), `func get_spawn_transform() -> Transform3D`.

## Deliverables — `godot/renderer/`
1. `shaders/surface_pbr.gdshader` (spatial): world-space procedural PBR. `uniform int pattern` (0 poured concrete w/ speckle + form lines, 1 brushed metal streaks, 2 matte grid with thin lines, 3 dark trim panel), `uniform vec3 base_color`, `roughness`, `metallic`, `grid_scale`, `vec3 line_color`, `float line_strength`. `varying vec3 world_pos` set in `vertex()` from `MODEL_MATRIX`; hash/value-noise helpers inside. Outputs ALBEDO / ROUGHNESS / METALLIC (+ subtle AO darkening optional).
2. `shaders/lane_marker.gdshader` (spatial): emissive strip, `uniform vec3 color`, `energy`, `pulse_speed`; EMISSION = color*energy*(0.65+0.35*sin(TIME*pulse_speed + UV.x*6.2831)).
3. `shaders/target_rim.gdshader` (spatial): `body_color`, `rim_color` (#FFB020 amber default), `rim_power` 2.5, `rim_strength` 2.2, `flash` 0..1 (additive emissive), `ghost` 0/1 (ALPHA 0.35 + stronger emission when >0.5). Rim = pow(1-clamp(dot(NORMAL,VIEW),0,1), rim_power). ROUGHNESS 0.55.
4. `shaders/sky_procedural.gdshader` (sky): gradient zenith→horizon→ground + sun disc glow + faint procedural cloud noise; uniforms `top_color`, `horizon_color`, `ground_color`, `sun_color`, `sun_energy`, `sun_dir`.
5. `shaders/shader_prewarm.gdshader` (spatial, unshaded): trivial warm-up material.
6. `world_env.gd` — `class_name OTLWorldEnv extends WorldEnvironment`: `_ready()` builds `Environment` in code: BG_SKY + `Sky` with ShaderMaterial(sky_procedural), `tonemap_mode = Environment.TONE_MAPPER_ACES`, `tonemap_exposure = 1.0`, `ssao_enabled = true`, `ssao_radius = 1.2`, `ssao_intensity = 2.0`, `glow_enabled = true`, `glow_intensity = 0.35`, `glow_bloom = 0.05`, `glow_hdr_threshold = 1.1`, `fog_enabled = true`, `fog_light_color` dark slate, `fog_density = 0.004`, `fog_sky_affect = 0.2`, `ambient_light_source = Environment.AMBIENT_SOURCE_SKY`, `adjustment_enabled = true`. Verify property names are real Godot 4.3 Environment properties.
7. `lighting_rig.gd` — `class_name OTLLightingRig extends Node3D`: `_ready()` builds DirectionalLight3D key (`shadow_enabled = true`, `directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS`, `directional_shadow_max_distance = 90.0`, `shadow_blur = 1.2`, energy 1.6, angled down ~50°), cool fill DirectionalLight3D (`shadow_enabled = false`, lower energy), and adds OTLWorldEnv as child. `func set_key_color(c: Color)`.
8. `target_visual.gd` — `class_name OTLTargetVisual extends Node3D`: body capsule/sphere + head sphere + base ring, all ShaderMaterial(target_rim). `func configure(radius_m: float, axis_tag: int)`, `func apply_view(center: Vector3, radius_m: float, hp_ratio: float, visible_now: bool, highlighted: bool, from_audio_cue: bool)`, `func trigger_hit_flash()`, `func ping()`.
9. `target_renderer.gd` — `class_name OTLTargetRenderer extends Node3D`: pool of 48 OTLTargetVisual; `func sync(flat: PackedFloat32Array, dt: float)` reads stride-10 floats per target `[id, x, y, z, radius_m, hp, max_hp, visible, axis_tag, flags]` (flags bit0 = from_audio_cue, bit1 = highlighted); hides unused slots; triggers hit flash when a slot's hp drops vs last frame (convert ids/ranges from float to int safely); `func clear_all()`.
10. `shader_prewarm.gd` + `shader_prewarm.tscn`: on `_ready` build a SubViewport (64x64, `render_target_update_mode = SubViewport.UPDATE_ALWAYS`) with Camera3D + one MeshInstance3D per shader family; count ~5 frames in `_process`; `signal warmup_finished`; then `queue_free()`. (A simpler variant: dummy meshes placed far below the main camera works too, but still emit `warmup_finished` after the frames.) The .tscn root node runs the script.

## Deliverables — `godot/maps/`
- `map_materials.gd` — `class_name OTLMapMaterials`: `static func surface(pattern: int, base_color: Color, roughness: float, metallic: float, grid_scale: float = 1.0) -> ShaderMaterial` (cached), `static func lane(color: Color, energy: float = 2.5) -> ShaderMaterial`, `static func target(rim_color: Color) -> ShaderMaterial`, `static func box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material, collide: bool, name_prefix: String = "Box") -> MeshInstance3D` (BoxMesh, material_override, optional StaticBody3D + BoxShape3D). `preload("res://renderer/shaders/...")` with exact paths.
- `tac_site_a.gd` (`OTLMapTacSiteA`), `long_lane_arena.gd` (`OTLMapLongLaneArena`), `cqb_duel_box.gd` (`OTLMapCqbDuelBox`), `vertical_arena.gd` (`OTLMapVerticalArena`) — `extends Node3D`, `_ready()` → `_build()`, `get_spawn_transform()`.
- `map_loader.gd` — `class_name OTLMapLoader`: `static func load_map(map_id: String) -> Node3D` (unknown → push_warning + built-in flat default arena), `static func map_ids() -> Array`.
- `README.md` — arena dimensions + drills using each.

## Deliverables — `godot/mods/`
- `mod_loader.gd` — `class_name OTLModLoader`: `static func is_loaded(mod_id: String) -> bool`, `static func load_mod(mod_id: String, parent: Node) -> Node`; lazily `load("res://mods/%s/mod.gd" % mod_id)` ONLY when called (nothing under mods/ is referenced at startup). Unknown → null.
- `grid_cover/mod.gd` — `class_name OTLGridCoverMod extends Node3D`: `toggle_edit() -> bool`, `set_kind(kind: String)` ("wall" 2.4x2.4x0.3 | "ramp" 2.4x0.45x2.4 tilted ~0.3 rad | "cone" CylinderMesh r 0.45 h 0.9), `place_at_aim(cam: Camera3D, max_distance: float = 12.0) -> bool` (place 4 m ahead of the camera, snapped to a 0.5 m grid, with collision), `undo_last() -> bool`, `reset_edits()`, `get_edit_count() -> int`, `get_edit_mode() -> bool`, `signal edits_changed(count: int)`, cap 40 pieces, matte-grid shader pieces.
- `grid_cover/README.md`; optional `grid_cover/grid_cover.tscn`.

## Finish
Reply with: files created; Godot APIs you were unsure about; exact wiring notes for `main.gd` (classes, methods, paths, preloads).