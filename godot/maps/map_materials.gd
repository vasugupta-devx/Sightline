class_name OTLMapMaterials
extends RefCounted

# Open Tactical Lab - shared, cached material factory + primitive builders for arenas.
# Every material is a ShaderMaterial using one of the renderer shaders; the only texture
# assets are the four generated surface albedo tiles under res://assets/textures/ (one per
# surface pattern), sampled in world space by surface_pbr.gdshader. Targets (target_rim.gdshader)
# are texture-free analytic spheres.
#
# Caches are keyed by the full uniform set, so calling surface() with the same arguments
# from every arena returns the same ShaderMaterial instance.

const SURFACE_SHADER: Shader = preload("res://renderer/shaders/surface_pbr.gdshader")
const LANE_SHADER: Shader = preload("res://renderer/shaders/lane_marker.gdshader")
const RIM_SHADER: Shader = preload("res://renderer/shaders/target_rim.gdshader")

const DEFAULT_LINE_COLOR := Color(0.06, 0.07, 0.09, 1.0)
const DEFAULT_LINE_STRENGTH := 0.6

# Generated albedo tile per surface pattern (0 concrete, 1 brushed metal, 2 floor plate, 3 trim).
const SURFACE_TEXTURES: PackedStringArray = [
	"res://assets/textures/concrete_albedo.jpg",
	"res://assets/textures/metal_albedo.jpg",
	"res://assets/textures/floor_albedo.jpg",
	"res://assets/textures/trim_albedo.jpg",
]
# World-space size of one texture tile (metres), albedo detail strength and height relief.
# Concrete uses a 3.2 m tile because its rust streaks / stains are distinctive and would
# otherwise visibly repeat every 2 m; the shader's macro tone clouds hide the rest.
const SURFACE_TEX_TILE_M: PackedFloat32Array = [3.2, 1.6, 2.0, 1.0]
const SURFACE_TEX_STRENGTH: PackedFloat32Array = [1.0, 0.9, 0.85, 0.85]
# Metallic patterns keep a low texture relief / roughness modulation so their sharp
# specular highlights never turn the grain into white glitter.
const SURFACE_TEX_RELIEF: PackedFloat32Array = [1.0, 0.5, 0.7, 0.45]
const SURFACE_TEX_ROUGH: PackedFloat32Array = [0.5, 0.22, 0.4, 0.3]
# Parallax occlusion mapping per surface pattern: relief height (metres at full relief) and
# luminance-to-height contrast (the tiles' luminance spread is narrow, so each pattern is
# widened to a 0..1 height field). Concrete gets the deepest pores; metals stay shallow.
const SURFACE_POM_DEPTH: PackedFloat32Array = [0.024, 0.008, 0.012, 0.006]
const SURFACE_POM_CONTRAST: PackedFloat32Array = [3.5, 9.0, 8.0, 12.0]
const SURFACE_POM_LAYERS_DEFAULT: int = 6
# Clearcoat flake lacquer per surface pattern (0 = plain PBR): sharp second specular lobe
# for brushed metal panels and dark trim, with sparse tilted flake glints.
const SURFACE_CLEARCOAT: PackedFloat32Array = [0.0, 0.6, 0.0, 0.45]
const SURFACE_FLAKE: PackedFloat32Array = [0.0, 0.55, 0.0, 0.12]

static var _surface_cache: Dictionary = {}
static var _lane_cache: Dictionary = {}
static var _rim_cache: Dictionary = {}
static var _surface_tex_cache: Dictionary = {}
static var _pom_layers: int = SURFACE_POM_LAYERS_DEFAULT
static var _pom_strength: float = 1.0
static var _serial: int = 0
static var _unit_box: BoxMesh = null


# Geometry batcher: collects axis-aligned (and arbitrary-transform) boxes into one merged
# ArrayMesh per (material, cast_shadow) bucket and one StaticBody3D with many shape children.
# Arenas do `var b := OTLMapMaterials.begin_batch(self)` ... `b.flush()`.
class Batch:
	static var _serial: int = 0

	var parent: Node3D
	var _box: BoxMesh
	var _keys: Array[int] = []
	var _slots: Dictionary = {}
	var _colliders: Array = []

	func _init(p_parent: Node3D, p_box: BoxMesh) -> void:
		parent = p_parent
		_box = p_box

	# Axis-aligned box centred on `pos`.
	func add(size: Vector3, pos: Vector3, mat: Material, collide: bool = false, cast_shadow: bool = true) -> void:
		add_xf(size, Transform3D(Basis.IDENTITY, pos), mat, collide, cast_shadow)

	# Box with an arbitrary transform: local box of `size` centred at the transform origin.
	func add_xf(size: Vector3, xf: Transform3D, mat: Material, collide: bool = false, cast_shadow: bool = true) -> void:
		var key: int = mat.get_instance_id() * 2 + (1 if cast_shadow else 0)
		var slot: Dictionary = _slots.get(key, {})
		if slot.is_empty():
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			slot = {"mat": mat, "shadow": cast_shadow, "st": st}
			_slots[key] = slot
			_keys.append(key)
		var surface: SurfaceTool = slot["st"]
		surface.append_from(_box, 0, Transform3D(xf.basis * Basis.IDENTITY.scaled(size), xf.origin))
		if collide:
			_colliders.append([size, xf])

	# Commits every bucket as one MeshInstance3D and the queued colliders as one StaticBody3D.
	func flush() -> void:
		for key in _keys:
			var slot: Dictionary = _slots[key]
			var st: SurfaceTool = slot["st"]
			var mesh: ArrayMesh = st.commit()
			_serial += 1
			var mi := MeshInstance3D.new()
			mi.name = "Batch_%d" % _serial
			mi.mesh = mesh
			mi.material_override = slot["mat"]
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if bool(slot["shadow"]) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			parent.add_child(mi)
		_slots.clear()
		_keys.clear()
		if not _colliders.is_empty():
			var body := StaticBody3D.new()
			body.name = "Colliders"
			parent.add_child(body)
			for c in _colliders:
				var shape := CollisionShape3D.new()
				var box_shape := BoxShape3D.new()
				box_shape.size = c[0]
				shape.shape = box_shape
				shape.transform = c[1]
				body.add_child(shape)
			_colliders.clear()


# Starts a geometry batch whose merged meshes and colliders are added to `parent` on flush().
static func begin_batch(parent: Node3D) -> Batch:
	if _unit_box == null:
		_unit_box = BoxMesh.new()
		_unit_box.size = Vector3.ONE
	return Batch.new(parent, _unit_box)


# Invisible occlusion-culling box (slightly inset from the visible geometry so edges never over-cull).
static func occluder_box(parent: Node3D, size: Vector3, pos: Vector3, node_name: String = "Occluder") -> OccluderInstance3D:
	var occ := BoxOccluder3D.new()
	occ.size = Vector3(maxf(size.x - 0.1, 0.05), maxf(size.y - 0.1, 0.05), maxf(size.z - 0.1, 0.05))
	var inst := OccluderInstance3D.new()
	inst.name = node_name
	inst.occluder = occ
	inst.position = pos
	parent.add_child(inst)
	return inst


# Cached PBR surface material: generated albedo tile + procedural world-grid structure.
#   pattern      0 concrete | 1 brushed metal | 2 matte grid | 3 dark trim panel
#   grid_scale   grid cell size is 1.0 / grid_scale metres
static func surface(pattern: int, base_color: Color, roughness: float, metallic: float, grid_scale: float = 1.0) -> ShaderMaterial:
	var p: int = clampi(pattern, 0, 3)
	var key: String = "%d|%s|%.3f|%.3f|%.3f" % [p, base_color.to_html(true), roughness, metallic, grid_scale]
	if _surface_cache.has(key):
		return _surface_cache[key]
	var mat := ShaderMaterial.new()
	mat.shader = SURFACE_SHADER
	mat.set_shader_parameter("pattern", p)
	mat.set_shader_parameter("base_color", base_color)
	mat.set_shader_parameter("roughness", clampf(roughness, 0.0, 1.0))
	mat.set_shader_parameter("metallic", clampf(metallic, 0.0, 1.0))
	mat.set_shader_parameter("grid_scale", maxf(grid_scale, 0.05))
	mat.set_shader_parameter("line_color", DEFAULT_LINE_COLOR)
	mat.set_shader_parameter("line_strength", DEFAULT_LINE_STRENGTH)
	apply_surface_texture(mat, p)
	_surface_cache[key] = mat
	return mat


# Cached generated albedo tile for a surface pattern.
static func surface_texture(pattern: int) -> Texture2D:
	var p: int = clampi(pattern, 0, 3)
	if _surface_tex_cache.has(p):
		return _surface_tex_cache[p]
	var tex: Texture2D = load(SURFACE_TEXTURES[p]) as Texture2D
	_surface_tex_cache[p] = tex
	return tex


# Writes the generated albedo tile + its world-space look constants onto a surface material.
# Used by surface() and by OTLShaderPrewarm so the warm-up probes carry the same textures.
static func apply_surface_texture(mat: ShaderMaterial, pattern: int) -> void:
	var p: int = clampi(pattern, 0, 3)
	mat.set_shader_parameter("surface_tex", surface_texture(p))
	mat.set_shader_parameter("tex_tile_m", SURFACE_TEX_TILE_M[p])
	mat.set_shader_parameter("tex_strength", SURFACE_TEX_STRENGTH[p])
	mat.set_shader_parameter("tex_relief", SURFACE_TEX_RELIEF[p])
	mat.set_shader_parameter("tex_rough", SURFACE_TEX_ROUGH[p])
	mat.set_shader_parameter("pom_depth", SURFACE_POM_DEPTH[p])
	mat.set_shader_parameter("pom_contrast", SURFACE_POM_CONTRAST[p])
	mat.set_shader_parameter("pom_layers", _pom_layers)
	mat.set_shader_parameter("pom_strength", _pom_strength)
	mat.set_shader_parameter("clearcoat", SURFACE_CLEARCOAT[p])
	mat.set_shader_parameter("flake_strength", SURFACE_FLAKE[p])


# Graphics-quality hook for parallax occlusion mapping: march layers (1 = off) and
# strength for every cached and future surface material, applied live to built arenas.
static func set_pom_quality(layers: int, strength: float = 1.0) -> void:
	_pom_layers = clampi(layers, 1, 16)
	_pom_strength = clampf(strength, 0.0, 1.0)
	for m in _surface_cache.values():
		var sm: ShaderMaterial = m as ShaderMaterial
		if sm != null:
			sm.set_shader_parameter("pom_layers", _pom_layers)
			sm.set_shader_parameter("pom_strength", _pom_strength)


static func get_pom_layers() -> int:
	return _pom_layers


static func get_pom_strength() -> float:
	return _pom_strength


# Cached pulsing emissive lane / distance marker material.
static func lane(color: Color, energy: float = 2.5) -> ShaderMaterial:
	var key: String = "%s|%.3f" % [color.to_html(true), energy]
	if _lane_cache.has(key):
		return _lane_cache[key]
	var mat := ShaderMaterial.new()
	mat.shader = LANE_SHADER
	mat.set_shader_parameter("color", color)
	mat.set_shader_parameter("energy", maxf(energy, 0.0))
	mat.set_shader_parameter("pulse_speed", 2.0)
	_lane_cache[key] = mat
	return mat


# Shared target_rim material. Every uniform of target_rim.gdshader is an `instance uniform`,
# so all targets (OTLTargetVisual parts and decorative target boards) share this single
# material and drive their own look with set_instance_shader_parameter() — see
# apply_target() below. Zero material duplication, zero shader recompiles per target.
static func target() -> ShaderMaterial:
	if _rim_cache.has("target"):
		return _rim_cache["target"]
	var mat := ShaderMaterial.new()
	mat.shader = RIM_SHADER
	_rim_cache["target"] = mat
	return mat


# Writes the per-instance look for one target part. `mi` must use OTLMapMaterials.target()
# as its material_override (or be a child whose material is that shared material).
static func apply_target(mi: GeometryInstance3D, body_col: Color, rim_col: Color, rim_pow: float, rim_str: float, flash: float = 0.0, ghost: float = 0.0, outline_col: Color = Color(0.22, 0.83, 0.95, 1.0), outline_width: float = 0.34, outline_strength: float = 0.0) -> void:
	mi.set_instance_shader_parameter("body_color", body_col)
	mi.set_instance_shader_parameter("rim_color", rim_col)
	mi.set_instance_shader_parameter("rim_power", rim_pow)
	mi.set_instance_shader_parameter("rim_strength", rim_str)
	mi.set_instance_shader_parameter("flash", flash)
	mi.set_instance_shader_parameter("ghost", ghost)
	mi.set_instance_shader_parameter("outline_color", outline_col)
	mi.set_instance_shader_parameter("outline_width", outline_width)
	mi.set_instance_shader_parameter("outline_strength", outline_strength)


# Adds a BoxMesh MeshInstance3D to `parent`. When `collide` is true a StaticBody3D +
# BoxShape3D (child of the mesh instance, so it follows its transform) is added as well.
# Returns the MeshInstance3D.
static func box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material, collide: bool, name_prefix: String = "Box") -> MeshInstance3D:
	_serial += 1
	var mi := MeshInstance3D.new()
	mi.name = "%s_%d" % [name_prefix, _serial]
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.position = pos
	if mat != null:
		mi.material_override = mat
	parent.add_child(mi)
	if collide:
		var body := StaticBody3D.new()
		body.name = "Body"
		var shape := CollisionShape3D.new()
		shape.name = "Shape"
		var box_shape := BoxShape3D.new()
		box_shape.size = size
		shape.shape = box_shape
		body.add_child(shape)
		mi.add_child(body)
	return mi


# Builds a MultiMeshInstance3D detail layer from an array of Transform3D.
static func multimesh(parent: Node3D, mesh: Mesh, mat: Material, transforms: Array[Transform3D], node_name: String = "DetailLayer", cast_shadow: bool = false) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in transforms.size():
		mm.set_instance_transform(i, transforms[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	if mat != null:
		mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mmi)
	return mmi


# Drops cached materials (only useful for tests / editor reloads; arenas work without it).
static func clear_cache() -> void:
	_surface_cache.clear()
	_lane_cache.clear()
	_rim_cache.clear()
	_surface_tex_cache.clear()
