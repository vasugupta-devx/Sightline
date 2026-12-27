class_name OTLTargetVisual
extends Node3D

# Open Tactical Lab — one rendered training target.
# ONE camera-facing QuadMesh ("Orb") whose target_rim.gdshader ray-traces ONE smooth ball
# analytically per pixel. No tessellated spheres, no base disc, no head orb, no texture:
# every target is 1 draw call / 4 triangles, the silhouette is a mathematically perfect
# circle at any distance and the edge is anti-aliased in the shader.
#
# Local layout (after scaling by radius r) — must match the simulation hit volume:
#   ball  radius r, centred on this node (sim: one ray_sphere; the upper cap above
#         HEAD_ZONE_FRAC * r is the headshot zone, the rest is the body)
#
# Hit readability: Fresnel rim glow + a crisp silhouette outline whose colour preset is
# selectable in Settings ([targets] outline = cyan|magenta|yellow|red|off). ping() drives
# an expanding ring that travels over the ball's surface (instance uniform ping_x).

const RIM_HIGHLIGHT := Color(1.0, 0.86, 0.52, 1.0)

const OUTLINE_DEFAULT := "cyan"
# Colours are pre-multiplied into emission by `outline_strength`; width is the NdotV band.
const OUTLINE_PRESETS: Dictionary = {
	"cyan": Color(0.22, 0.83, 0.95, 1.0),
	"magenta": Color(0.98, 0.30, 0.78, 1.0),
	"yellow": Color(1.0, 0.90, 0.25, 1.0),
	"red": Color(1.0, 0.27, 0.24, 1.0),
}
const OUTLINE_ORDER: Array[String] = ["cyan", "magenta", "yellow", "red", "off"]
# Outline look: width is the NdotV band, strength the emission multiplier.
const OUTLINE_BODY_WIDTH := 0.30
const OUTLINE_BODY_STRENGTH := 2.9

# Per-axis ball colours (axis_tag % size). The ball carries the axis colour.
const AXIS_RING_COLORS: Array[Color] = [
	Color(1.0, 0.69, 0.125, 1.0),   # 0 amber
	Color(0.22, 0.83, 0.95, 1.0),   # 1 cyan
	Color(0.95, 0.36, 0.72, 1.0),   # 2 magenta
	Color(0.24, 0.86, 0.59, 1.0),   # 3 lime
	Color(0.70, 0.56, 1.0, 1.0),    # 4 violet
	Color(1.0, 0.45, 0.38, 1.0),    # 5 coral
]

const FLASH_DECAY_PER_SEC := 5.0
const PING_DECAY_PER_SEC := 2.2

# One shared unit quad for every target in the game (scaled per target by 2r).
static var _unit_quad: QuadMesh = null

# Active outline preset ("cyan" | "magenta" | "yellow" | "red" | "off"), shared by every target.
static var outline_preset: String = OUTLINE_DEFAULT

var target_radius: float = 0.35
var axis_tag: int = 0

var _built: bool = false
var _orb: MeshInstance3D = null
var _mat: ShaderMaterial = null
var _flash: float = 0.0
var _ping: float = 0.0
var _highlighted: bool = false
var _ghost: bool = false
var _hp_ratio: float = 1.0
var _view_visible: bool = false

# Dirty-check cache (avoids re-writing instance uniforms every frame).
var _applied_valid: bool = false
var _last_body_col: Color = Color.BLACK
var _last_rim_col: Color = Color.BLACK
var _last_rim_pow: float = -1.0
var _last_rim_str: float = -1.0
var _last_ghost: float = -1.0
var _last_outline_on: bool = false
var _last_outline_col: Color = Color.BLACK
var _last_ping_x: float = -9.0


# Selects the silhouette outline preset. Unknown names fall back to the default preset.
static func set_outline_preset(preset: String) -> void:
	var p: String = preset.strip_edges().to_lower()
	if p == "off" or OUTLINE_PRESETS.has(p):
		outline_preset = p
	else:
		outline_preset = OUTLINE_DEFAULT


static func get_outline_preset() -> String:
	return outline_preset


static func get_outline_options() -> Array[String]:
	return OUTLINE_ORDER.duplicate()


func _ready() -> void:
	_ensure_built()
	set_process(false)


# radius_m: body hit-sphere radius in metres. axis_tag: accent colour index for the orb.
func configure(radius_m: float, axis_tag_id: int) -> void:
	_ensure_built()
	target_radius = clampf(radius_m, 0.05, 3.0)
	axis_tag = axis_tag_id
	_apply_scale()
	_apply_materials()


func apply_view(center: Vector3, radius_m: float, hp_ratio: float, visible_now: bool, highlighted: bool, from_audio_cue: bool) -> void:
	_ensure_built()
	if not visible_now:
		visible = false
		_view_visible = false
		return
	visible = true
	_view_visible = true
	position = center
	_highlighted = highlighted
	_ghost = from_audio_cue
	_hp_ratio = clampf(hp_ratio, 0.0, 1.0)
	var r: float = clampf(radius_m, 0.05, 3.0)
	if absf(r - target_radius) > 0.0005:
		target_radius = r
		_apply_scale()
	_apply_materials()


# Brief additive white-hot emissive pulse on the orb (decays in _process).
func trigger_hit_flash() -> void:
	if not _built:
		_ensure_built()
	_flash = 1.0
	_orb.set_instance_shader_parameter("flash", 1.0)
	if is_inside_tree():
		set_process(true)


# Expanding surface ring on the orb (target became highlighted / acquired).
func ping() -> void:
	if not _built:
		_ensure_built()
	_ping = 1.0
	_apply_ping()
	if is_inside_tree():
		set_process(true)


func get_hp_ratio() -> float:
	return _hp_ratio


func is_ghost() -> bool:
	return _ghost


func _process(delta: float) -> void:
	var active: bool = false
	if _flash > 0.0:
		_flash = maxf(_flash - delta * FLASH_DECAY_PER_SEC, 0.0)
		_orb.set_instance_shader_parameter("flash", _flash)
		active = active or _flash > 0.0
	if _ping > 0.0:
		_ping = maxf(_ping - delta * PING_DECAY_PER_SEC, 0.0)
		_apply_ping()
		active = active or _ping > 0.0
	if not active:
		set_process(false)


func _ensure_built() -> void:
	if _built:
		return
	_built = true

	# One shared material and one shared unit quad for every target in the game.
	_mat = OTLMapMaterials.target()
	if _unit_quad == null:
		_unit_quad = QuadMesh.new()
		_unit_quad.size = Vector2(1.0, 1.0)

	_orb = MeshInstance3D.new()
	_orb.name = "Orb"
	_orb.mesh = _unit_quad
	_orb.material_override = _mat
	_orb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_orb.extra_cull_margin = 0.05
	add_child(_orb)

	_apply_scale()
	_apply_materials()


func _apply_scale() -> void:
	if not _built:
		return
	# The shader reads the radius from the model matrix: scale = 2r => radius r.
	var s: float = target_radius * 2.0
	_orb.scale = Vector3(s, s, s)
	_orb.position = Vector3.ZERO


func _apply_ping() -> void:
	if not _built:
		return
	# ping decays 1 -> 0; ping_x = 1 - 2 * ping sweeps the ring centre from NdotV = -1 to +1.
	var ping_x: float = 1.0 - 2.0 * _ping
	if absf(ping_x - _last_ping_x) < 0.0005 and _ping > 0.0:
		return
	_last_ping_x = ping_x
	_orb.set_instance_shader_parameter("ping_x", ping_x)


func _apply_materials() -> void:
	if not _built:
		return
	var hp: float = clampf(_hp_ratio, 0.0, 1.0)
	var idx: int = absi(axis_tag) % AXIS_RING_COLORS.size()
	var axis_col: Color = AXIS_RING_COLORS[idx]
	# Ball colour = axis colour; damaged targets drop toward a dull, desaturated version.
	var body_col: Color = axis_col.darkened(0.52).lerp(axis_col, hp)
	var rim_col: Color = axis_col.lightened(0.30)
	var rim_pow: float = 3.6
	var rim_str: float = 0.85
	if _highlighted:
		body_col = axis_col.lightened(0.28)
		rim_col = RIM_HIGHLIGHT
		rim_pow = 2.8
		rim_str = 1.5
	var ghost_val: float = 1.0 if _ghost else 0.0

	var outline_on: bool = outline_preset != "off" and OUTLINE_PRESETS.has(outline_preset)
	var outline_col: Color = OUTLINE_PRESETS[outline_preset] if outline_on else Color(0.0, 0.0, 0.0, 1.0)
	var body_outline: float = OUTLINE_BODY_STRENGTH if outline_on else 0.0

	# Skip the instance-uniform writes when nothing that affects the look has changed.
	if _applied_valid and body_col == _last_body_col and rim_col == _last_rim_col and rim_pow == _last_rim_pow and rim_str == _last_rim_str and ghost_val == _last_ghost and outline_on == _last_outline_on and outline_col == _last_outline_col:
		return
	_applied_valid = true
	_last_body_col = body_col
	_last_rim_col = rim_col
	_last_rim_pow = rim_pow
	_last_rim_str = rim_str
	_last_ghost = ghost_val
	_last_outline_on = outline_on
	_last_outline_col = outline_col

	# Single smooth-ball look; every value is a per-instance uniform on the shared material.
	_orb.set_instance_shader_parameter("body_color", body_col)
	_orb.set_instance_shader_parameter("rim_color", rim_col)
	_orb.set_instance_shader_parameter("rim_power", rim_pow)
	_orb.set_instance_shader_parameter("rim_strength", rim_str)
	_orb.set_instance_shader_parameter("flash", _flash)
	_orb.set_instance_shader_parameter("ghost", ghost_val)
	_orb.set_instance_shader_parameter("outline_color", outline_col)
	_orb.set_instance_shader_parameter("outline_width", OUTLINE_BODY_WIDTH)
	_orb.set_instance_shader_parameter("outline_strength", body_outline)
