class_name OTLLightingRig
extends Node3D

# Open Tactical Lab — 3-point esports lighting rig.
# Builds in _ready():
#   * key   DirectionalLight3D (warm, 2-split shadows, energy 1.65, ~48 deg elevation)
#   * fill  DirectionalLight3D (cool skylight bounce, no shadows, energy 0.40)
#   * world_env  OTLWorldEnv child (sky shader, ACES, SSAO, bloom, fog)
#
# Wiring:  add one OTLLightingRig per 3D scene (main.gd owns it, arenas never add their own).
#          Call set_shadow_distance() per arena: compact arenas 45 m, long_lane_arena 90 m.

const SUN_DIR := Vector3(0.45, 0.62, 0.35)
const FILL_DIR := Vector3(-0.60, 0.45, -0.55)

const KEY_COLOR_DEFAULT := Color(1.0, 0.90, 0.78, 1.0)
const KEY_ENERGY := 1.65
const KEY_SHADOW_MAX_DISTANCE := 45.0
const KEY_SHADOW_BLUR := 1.1

const FILL_COLOR := Color(0.80, 0.86, 0.96, 1.0)
const FILL_ENERGY := 0.36

var key_light: DirectionalLight3D = null
var fill_light: DirectionalLight3D = null
var world_env: OTLWorldEnv = null

# Active arena profile (shadow reach + base fog density) and backdrop mood. The two compose:
# final fog density = arena profile density * backdrop fog scale (see _apply_fog()).
var _arena_map_id: String = ""
var _backdrop_key: String = OTLWorldEnv.DEFAULT_BACKDROP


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
	key_light.shadow_enabled = true
	# 2 cascades: half the shadow passes of 4 splits, sharp enough at 45 m for compact arenas.
	key_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	key_light.directional_shadow_max_distance = KEY_SHADOW_MAX_DISTANCE
	key_light.directional_shadow_split_1 = 0.28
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
	fill_light.shadow_enabled = false
	fill_light.transform = Transform3D(Basis.looking_at(-FILL_DIR.normalized(), Vector3.UP), Vector3.ZERO)
	add_child(fill_light)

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


# Per-arena shadow reach: 45 m keeps the two cascades tight in compact arenas; the long lane
# asks for ~90 m so distant walls and pillars still cast grounded shadows.
func set_shadow_distance(distance: float) -> void:
	_ensure_rig()
	key_light.directional_shadow_max_distance = clampf(distance, 10.0, 200.0)


func get_shadow_distance() -> float:
	_ensure_rig()
	return key_light.directional_shadow_max_distance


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
	key_light.light_color = b["key"]
	key_light.light_energy = maxf(float(b["key_energy"]), 0.0)
	fill_light.light_color = b["fill"]
	fill_light.light_energy = maxf(float(b["fill_energy"]), 0.0)
	_apply_fog()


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


func get_world_env() -> OTLWorldEnv:
	_ensure_rig()
	return world_env
