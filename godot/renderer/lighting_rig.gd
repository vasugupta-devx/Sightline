class_name OTLLightingRig
extends Node3D

# Open Tactical Lab — 3-point esports lighting rig.
# Builds in _ready():
#   * key   DirectionalLight3D (warm, 4-split cascaded shadows, energy 1.65, ~48 deg elevation)
#   * fill  DirectionalLight3D (cool skylight bounce, no shadows, energy 0.36)
#   * rim   DirectionalLight3D (warm back/kicker edge light, no shadows, ~0.4 energy)
#   * world_env  OTLWorldEnv child (sky shader, AgX, SSAO, SSR, bloom, fog, volumetric shafts)
#
# Wiring:  add one OTLLightingRig per 3D scene (main.gd owns it, arenas never add their own).
#          Call set_shadow_distance() per arena: compact arenas 45 m, long_lane_arena 90 m.

const SUN_DIR := Vector3(0.45, 0.62, 0.35)
const FILL_DIR := Vector3(-0.60, 0.45, -0.55)

const KEY_COLOR_DEFAULT := Color(1.0, 0.90, 0.78, 1.0)
const KEY_ENERGY := 1.65
const KEY_SHADOW_MAX_DISTANCE := 45.0
const KEY_SHADOW_BLUR := 1.1
# Cascaded shadow maps (PSSM 4 splits): split fractions of the shadow distance. The tight
# first cascade (~3.6 m at 45 m reach) keeps contact shadows crisp right at the player,
# the last cascade reaches the full arena shadow distance. Two-split mode (Performance
# preset) keeps the old single 0.28 split; ShaderPrewarm/both modes share the same bias.
const KEY_SHADOW_SPLITS := 4
const SHADOW_4_SPLIT_1 := 0.08
const SHADOW_4_SPLIT_2 := 0.22
const SHADOW_4_SPLIT_3 := 0.50
const SHADOW_2_SPLIT_1 := 0.28

const FILL_COLOR := Color(0.80, 0.86, 0.96, 1.0)
const FILL_ENERGY := 0.36

# Rim / kicker: cool-warm edge light from the far end of the arena (opposite the key's
# azimuth) that separates silhouettes from the walls without flattening the key/fill
# contrast. No shadows; its energy scales with the backdrop's key light.
const RIM_DIR := Vector3(0.12, 0.30, -0.94)
const RIM_COLOR := Color(1.0, 0.88, 0.76, 1.0)
const RIM_ENERGY := 0.40
# Volumetric fog light contribution of the key light (god-ray shafts in OTLWorldEnv fog).
const KEY_VOLUMETRIC_ENERGY := 1.9

# Dynamic reflections: one box-projected ReflectionProbe per arena, captured when the
# arena / backdrop changes (6 faces into the shared 256 px atlas, nothing per frame),
# layered under the environment's screen-space reflections for live reflections on metal
# panels, lacquered trim and target balls.
const PROBE_INTENSITY := 0.9
const PROBE_BLEND_DISTANCE := 1.5
const PROBE_MARGIN := 2.0

var key_light: DirectionalLight3D = null
var fill_light: DirectionalLight3D = null
var rim_light: DirectionalLight3D = null
var world_env: OTLWorldEnv = null
var reflection_probe: ReflectionProbe = null
var _probe_center: Vector3 = Vector3.ZERO
var _probe_size: Vector3 = Vector3(40.0, 20.0, 40.0)
var _probe_capture: Vector3 = Vector3(0.0, 1.65, 0.0)
var _probe_fitted: bool = false
# Reflection probe toggle (Graphics presets; off = Performance). The probe node only exists
# while enabled and fitted; re-enabling re-captures once from the stored bounds.
var reflections_enabled: bool = true

# Active arena profile (shadow reach + base fog density) and backdrop mood. The two compose:
# final fog density = arena profile density * backdrop fog scale (see _apply_fog()).
var _arena_map_id: String = ""
var _backdrop_key: String = OTLWorldEnv.DEFAULT_BACKDROP
var _shadow_splits: int = KEY_SHADOW_SPLITS


func _ready() -> void:
	_ensure_rig()


func _ensure_rig() -> void:
	if key_light != null and is_instance_valid(key_light):
		return

	key_light = DirectionalLight3D.new()
	key_light.name = "KeyLight"
	key_light.light_color = KEY_COLOR_DEFAULT
	key_light.light_energy = KEY_ENERGY
	key_light.light_specular = 0.65
	key_light.light_volumetric_fog_energy = KEY_VOLUMETRIC_ENERGY
	key_light.shadow_enabled = true
	# 4 cascaded splits by default (see set_shadow_splits for the per-preset switch).
	key_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	key_light.directional_shadow_max_distance = KEY_SHADOW_MAX_DISTANCE
	key_light.directional_shadow_split_1 = SHADOW_4_SPLIT_1
	key_light.directional_shadow_split_2 = SHADOW_4_SPLIT_2
	key_light.directional_shadow_split_3 = SHADOW_4_SPLIT_3
	key_light.directional_shadow_blend_splits = true
	key_light.shadow_blur = KEY_SHADOW_BLUR
	key_light.shadow_bias = 0.06
	key_light.shadow_normal_bias = 1.5
	key_light.light_angular_distance = 0.5
	# A DirectionalLight3D shines along its local -Z, so aim -Z along -SUN_DIR.
	key_light.transform = Transform3D(Basis.looking_at(-SUN_DIR.normalized(), Vector3.UP), Vector3.ZERO)
	add_child(key_light)

	fill_light = DirectionalLight3D.new()
	fill_light.name = "FillLight"
	fill_light.light_color = FILL_COLOR
	fill_light.light_energy = FILL_ENERGY
	fill_light.light_specular = 0.0
	fill_light.light_volumetric_fog_energy = 0.0
	fill_light.shadow_enabled = false
	fill_light.transform = Transform3D(Basis.looking_at(-FILL_DIR.normalized(), Vector3.UP), Vector3.ZERO)
	add_child(fill_light)

	rim_light = DirectionalLight3D.new()
	rim_light.name = "RimLight"
	rim_light.light_color = RIM_COLOR
	rim_light.light_energy = RIM_ENERGY
	rim_light.light_specular = 0.35
	rim_light.light_volumetric_fog_energy = 0.0
	rim_light.shadow_enabled = false
	rim_light.transform = Transform3D(Basis.looking_at(-RIM_DIR.normalized(), Vector3.UP), Vector3.ZERO)
	add_child(rim_light)

	world_env = OTLWorldEnv.new()
	world_env.name = "WorldEnv"
	add_child(world_env)


# Changes the key light colour and keeps the sky's sun colour in sync.
func set_key_color(c: Color) -> void:
	_ensure_rig()
	key_light.light_color = c
	if world_env != null:
		world_env.set_sun_color(c)


# Adjusts key light energy (e.g. dimmer ambience for a night preset).
func set_key_energy(energy: float) -> void:
	_ensure_rig()
	key_light.light_energy = maxf(energy, 0.0)


# Adjusts fill light energy.
func set_fill_energy(energy: float) -> void:
	_ensure_rig()
	fill_light.light_energy = maxf(energy, 0.0)


# Shadow cascade count for the key light: 4 = PSSM 4 splits (crisp contact + far reach),
# 2 = PSSM 2 splits (half the shadow passes; Performance preset). Split fractions are
# relative to the shadow distance, so every arena profile keeps the same cascade layout.
func set_shadow_splits(splits: int) -> void:
	_ensure_rig()
	if splits >= 4:
		_shadow_splits = 4
		key_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
		key_light.directional_shadow_split_1 = SHADOW_4_SPLIT_1
		key_light.directional_shadow_split_2 = SHADOW_4_SPLIT_2
		key_light.directional_shadow_split_3 = SHADOW_4_SPLIT_3
	else:
		_shadow_splits = 2
		key_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		key_light.directional_shadow_split_1 = SHADOW_2_SPLIT_1


func get_shadow_splits() -> int:
	return _shadow_splits


# Per-arena shadow reach: 45 m keeps the cascades tight in compact arenas; the long lane
# asks for ~90 m so distant walls and pillars still cast grounded shadows.
func set_shadow_distance(distance: float) -> void:
	_ensure_rig()
	key_light.directional_shadow_max_distance = clampf(distance, 10.0, 200.0)


func get_shadow_distance() -> float:
	_ensure_rig()
	return key_light.directional_shadow_max_distance


# Fits the reflection probe around an arena (bounds from every visible MeshInstance3D
# under it; arenas are batched, so that is a handful of nodes). capture_at is the world
# point the cubemap is rendered from (default: eye height above the arena centre).
func fit_reflection_probe(arena: Node3D, capture_at: Vector3 = Vector3.INF) -> void:
	_ensure_rig()
	if arena == null:
		return
	var acc: Array[AABB] = []
	_collect_mesh_aabbs(arena, arena.global_transform.affine_inverse(), acc)
	if acc.is_empty():
		return
	var box: AABB = acc[0]
	for i in range(1, acc.size()):
		box = box.merge(acc[i])
	box = arena.global_transform * box
	var center: Vector3 = box.get_center()
	_probe_center = center
	_probe_size = box.size + Vector3.ONE * PROBE_MARGIN * 2.0
	var eye: Vector3 = capture_at if capture_at.is_finite() else Vector3(center.x, box.position.y + 1.65, center.z)
	_probe_capture = eye
	_probe_fitted = true
	_spawn_reflection_probe()


func _collect_mesh_aabbs(node: Node, inv_root: Transform3D, acc: Array[AABB]) -> void:
	for child in node.get_children():
		var c: Node = child
		if c is MeshInstance3D:
			var mi: MeshInstance3D = c
			if mi.mesh != null and mi.visible:
				acc.append((inv_root * mi.global_transform) * mi.get_aabb())
		if c.get_child_count() > 0:
			_collect_mesh_aabbs(c, inv_root, acc)


# (Re)creates the probe in the tree: a fresh node with UPDATE_ONCE captures the current
# sky, lights and geometry once on the next rendered frame, then costs nothing.
func _spawn_reflection_probe() -> void:
	if reflection_probe != null and is_instance_valid(reflection_probe):
		remove_child(reflection_probe)
		reflection_probe.queue_free()
		reflection_probe = null
	if not reflections_enabled:
		return
	var probe := ReflectionProbe.new()
	probe.name = "ReflectionProbe"
	probe.size = _probe_size
	probe.position = _probe_center
	probe.origin_offset = _probe_capture - _probe_center
	# Spherical projection (not box): the probe sits at eye height inside the arena, and box
	# projection stretched bright floor emissives into a noisy band on dark trim at grazing
	# angles. Cheaper too (~6% vs ~12% in tac_site_a back-to-back A/B).
	probe.box_projection = false
	probe.interior = false
	probe.enable_shadows = false
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	probe.intensity = PROBE_INTENSITY
	probe.blend_distance = PROBE_BLEND_DISTANCE
	probe.max_distance = maxf(_probe_size.length(), 50.0)
	probe.ambient_mode = ReflectionProbe.AMBIENT_DISABLED
	add_child(probe)
	reflection_probe = probe


func get_reflection_probe() -> ReflectionProbe:
	return reflection_probe


# Graphics preset hook: disables/re-enables the arena reflection probe.
func set_reflections_enabled(enabled: bool) -> void:
	_ensure_rig()
	reflections_enabled = enabled
	if enabled:
		if _probe_fitted:
			_spawn_reflection_probe()
	else:
		_spawn_reflection_probe()


func is_reflections_enabled() -> bool:
	return reflections_enabled


# Extra depth haze for long sightlines (call with 0.0 for compact arenas / default).
func set_fog_density(density: float) -> void:
	_ensure_rig()
	world_env.set_fog_density(density)


# Per-map lighting profiles: shadow reach (m) + depth-fog density. `apply_arena_profile` is the
# single place main.gd and the preview tool read them from.
const ARENA_PROFILES := {
	"long_lane_arena": {"shadow_distance": 90.0, "fog_density": 0.0030},
	"tac_site_a": {"shadow_distance": 50.0, "fog_density": 0.0022},
	"cqb_duel_box": {"shadow_distance": 40.0, "fog_density": 0.0020},
	"vertical_arena": {"shadow_distance": 60.0, "fog_density": 0.0022},
}
const ARENA_PROFILE_DEFAULT := {"shadow_distance": 45.0, "fog_density": 0.0022}


# Applies the per-map profile (unknown / empty id restores the defaults).
func apply_arena_profile(map_id: String) -> void:
	_ensure_rig()
	_arena_map_id = map_id if ARENA_PROFILES.has(map_id) else ""
	var profile: Dictionary = ARENA_PROFILES.get(_arena_map_id, ARENA_PROFILE_DEFAULT)
	set_shadow_distance(float(profile.get("shadow_distance", KEY_SHADOW_MAX_DISTANCE)))
	_apply_fog()


# Applies a backdrop mood (OTLWorldEnv.BACKDROPS): sky colours / clouds / stars / horizon
# scenery, fog colour, ambient light, exposure and the key + fill lights. The sun direction is
# fixed, so geometry lighting direction and shadows stay identical across backdrops; only
# colour, energy and haze mood change. Unknown keys fall back to the default backdrop.
func apply_backdrop(key: String) -> void:
	_ensure_rig()
	world_env.apply_backdrop(key)
	_backdrop_key = world_env.get_backdrop()
	var b: Dictionary = OTLWorldEnv.BACKDROPS[_backdrop_key]
	var key_energy: float = maxf(float(b["key_energy"]), 0.0)
	key_light.light_color = b["key"]
	key_light.light_energy = key_energy
	key_light.light_volumetric_fog_energy = KEY_VOLUMETRIC_ENERGY * clampf(key_energy / 1.65, 0.45, 1.35)
	fill_light.light_color = b["fill"]
	fill_light.light_energy = maxf(float(b["fill_energy"]), 0.0)
	rim_light.light_color = b["key"]
	rim_light.light_energy = key_energy * 0.24
	_apply_fog()
	# Re-capture the reflection probe with the new sky / light mood (no-op before the first arena).
	if reflection_probe != null and is_instance_valid(reflection_probe):
		_spawn_reflection_probe()


func get_backdrop() -> String:
	return _backdrop_key


func get_arena_map_id() -> String:
	return _arena_map_id


# Final fog density = arena profile density (0.0022 default) * backdrop fog scale.
func _apply_fog() -> void:
	var profile: Dictionary = ARENA_PROFILES.get(_arena_map_id, ARENA_PROFILE_DEFAULT)
	var base_density: float = float(profile.get("fog_density", 0.0022))
	set_fog_density(base_density * world_env.get_fog_scale())


func get_key_light() -> DirectionalLight3D:
	_ensure_rig()
	return key_light


func get_fill_light() -> DirectionalLight3D:
	_ensure_rig()
	return fill_light


func get_rim_light() -> DirectionalLight3D:
	_ensure_rig()
	return rim_light


func get_world_env() -> OTLWorldEnv:
	_ensure_rig()
	return world_env
