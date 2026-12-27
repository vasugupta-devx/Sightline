class_name OTLShaderPrewarm
extends Node

# Open Tactical Lab — shader warm-up.
# Instantiate res://renderer/shader_prewarm.tscn (e.g. from main.gd or the boot scene). On
# _ready() it builds a private 64x64 SubViewport with its own World3D, a Camera3D and one
# MeshInstance3D per shader family, lets it render for a handful of frames so the Forward+
# pipeline cache compiles every variant while a loading label can still be on screen, then
# emits warmup_finished and frees itself.
#
#   var prewarm: Node = preload("res://renderer/shader_prewarm.tscn").instantiate()
#   add_child(prewarm)
#   prewarm.warmup_finished.connect(_on_warmup_finished)

signal warmup_finished

const FRAMES_REQUIRED: int = 6
const VIEWPORT_SIZE: Vector2i = Vector2i(64, 64)

const SURFACE_SHADER: Shader = preload("res://renderer/shaders/surface_pbr.gdshader")
const LANE_SHADER: Shader = preload("res://renderer/shaders/lane_marker.gdshader")
const RIM_SHADER: Shader = preload("res://renderer/shaders/target_rim.gdshader")
const SKY_SHADER: Shader = preload("res://renderer/shaders/sky_procedural.gdshader")
const PREWARM_SHADER: Shader = preload("res://renderer/shaders/shader_prewarm.gdshader")
const VFX_SHADER: Shader = preload("res://renderer/shaders/vfx_additive.gdshader")

var _frames: int = 0
var _done: bool = false
var _viewport: SubViewport = null


func _ready() -> void:
	_build_stage()
	set_process(true)


func _process(_delta: float) -> void:
	if _done:
		return
	_frames += 1
	if _frames >= FRAMES_REQUIRED:
		_finish()


func _finish() -> void:
	if _done:
		return
	_done = true
	set_process(false)
	warmup_finished.emit()
	queue_free()


func _build_stage() -> void:
	_viewport = SubViewport.new()
	_viewport.name = "PrewarmViewport"
	_viewport.size = VIEWPORT_SIZE
	_viewport.own_world_3d = true
	_viewport.transparent_bg = false
	_viewport.handle_input_locally = false
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_viewport)

	var cam := Camera3D.new()
	cam.name = "PrewarmCamera"
	cam.fov = 60.0
	cam.near = 0.05
	cam.far = 40.0
	cam.position = Vector3(0.0, 0.0, 3.6)
	cam.current = true
	cam.environment = _build_environment()
	_viewport.add_child(cam)

	# One shared primitive mesh keeps the warm-up cheap; each probe differs only by material.
	var box := BoxMesh.new()
	box.size = Vector3(0.55, 0.55, 0.55)

	# Every arena material family uses one of these shaders, so warming the families below
	# compiles all Forward+ pipelines the arenas, targets and VFX pools will ever ask for.
	var probes: Array = []
	# Four surface_pbr pattern branches (concrete / brushed metal / matte grid / trim panel).
	probes.append(_surface_material(0, Color(0.30, 0.32, 0.35), 0.86, 0.0, 1.0, Color(0.07, 0.08, 0.10), 0.6))
	probes.append(_surface_material(1, Color(0.40, 0.42, 0.46), 0.36, 0.85, 1.0, Color(0.07, 0.08, 0.10), 0.5))
	probes.append(_surface_material(2, Color(0.09, 0.10, 0.12), 0.92, 0.0, 2.0, Color(1.0, 0.69, 0.125), 0.6))
	probes.append(_surface_material(3, Color(0.11, 0.13, 0.16), 0.48, 0.35, 1.0, Color(0.03, 0.04, 0.05), 0.8))
	# Emissive lane marker (pulsing).
	probes.append(_lane_material())
	# Target rim: solid with outline, then ghost + mid flash with outline. All rim uniforms are
	# `instance uniform`s, so one shared material covers both probes.
	var rim_mat: ShaderMaterial = _rim_material()
	probes.append(rim_mat)
	probes.append(rim_mat)
	# Pooled additive VFX: solid (tracer / spark streaks) and ring (hit / headshot ring flash).
	probes.append(_vfx_material(0.0))
	probes.append(_vfx_material(1.0))
	# Unshaded trivial warm-up material.
	probes.append(_prewarm_material())

	# Targets are analytic sphere impostors on a unit quad (OTLTargetVisual's orb mesh).
	var rim_quad := QuadMesh.new()
	rim_quad.size = Vector2(1.0, 1.0)

	for i in probes.size():
		var mat: Material = probes[i]
		var col: int = i % 4
		var row: int = int(floor(float(i) / 4.0))
		var probe := MeshInstance3D.new()
		probe.name = "Probe%02d" % i
		probe.mesh = box
		probe.material_override = mat
		probe.position = Vector3((float(col) - 1.5) * 0.85, (0.5 - float(row)) * 0.85, 0.0)
		# Rotate so both top and side faces (different planar projections) are sampled.
		probe.rotation_degrees = Vector3(18.0 + float(i) * 9.0, 24.0 + float(i) * 17.0, 0.0)
		if i == 5 or i == 6:
			# Target orb probes: quad scaled by 2r (r = 0.3 m) like a real target.
			probe.mesh = rim_quad
			probe.scale = Vector3.ONE * 0.6
			probe.rotation_degrees = Vector3.ZERO
			_apply_rim_instance(probe, i == 6)
		elif i == 7 or i == 8:
			_apply_vfx_instance(probe, i == 8)
		_viewport.add_child(probe)

	# MultiMeshInstance3D probe: the spark pool draws through one MultiMesh, which is a
	# separate Forward+ pipeline from a plain MeshInstance3D. Warming it here keeps the
	# first shot of a drill from hitting a compile hitch.
	var spark_mm := MultiMesh.new()
	spark_mm.transform_format = MultiMesh.TRANSFORM_3D
	var spark_mesh := BoxMesh.new()
	spark_mesh.size = Vector3(0.03, 0.03, 0.14)
	spark_mm.mesh = spark_mesh
	spark_mm.instance_count = 4
	for i in 4:
		spark_mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(-0.45 + 0.3 * float(i), -0.9, 0.0)))
	var mm_probe := MultiMeshInstance3D.new()
	mm_probe.name = "ProbeMultiMesh"
	mm_probe.multimesh = spark_mm
	mm_probe.material_override = _vfx_material(0.0)
	mm_probe.set_instance_shader_parameter("tint", Color(1.0, 0.70, 0.32, 1.0))
	mm_probe.set_instance_shader_parameter("fade", 1.0)
	mm_probe.set_instance_shader_parameter("intensity", 3.2)
	_viewport.add_child(mm_probe)

	# Bench ring quad probe (billboard ring material on a QuadMesh).
	var ring_probe := MeshInstance3D.new()
	ring_probe.name = "ProbeRingQuad"
	var quad := QuadMesh.new()
	quad.size = Vector2(0.6, 0.6)
	ring_probe.mesh = quad
	ring_probe.material_override = _vfx_material(1.0)
	ring_probe.position = Vector3(0.6, -0.9, 0.0)
	ring_probe.set_instance_shader_parameter("tint", Color(1.0, 0.56, 0.22, 1.0))
	ring_probe.set_instance_shader_parameter("fade", 0.8)
	ring_probe.set_instance_shader_parameter("intensity", 2.8)
	_viewport.add_child(ring_probe)


# Mirrors OTLWorldEnv exactly so every Environment feature is compiled during boot.
func _build_environment() -> Environment:
	var mat := ShaderMaterial.new()
	mat.shader = SKY_SHADER
	mat.set_shader_parameter("top_color", OTLWorldEnv.TOP_COLOR)
	mat.set_shader_parameter("horizon_color", OTLWorldEnv.HORIZON_COLOR)
	mat.set_shader_parameter("ground_color", OTLWorldEnv.GROUND_COLOR)
	mat.set_shader_parameter("sun_color", OTLWorldEnv.SUN_COLOR)
	mat.set_shader_parameter("sun_energy", OTLWorldEnv.SUN_ENERGY)
	mat.set_shader_parameter("sun_dir", OTLWorldEnv.SUN_DIR.normalized())
	mat.set_shader_parameter("cloud_amount", OTLWorldEnv.CLOUD_AMOUNT)
	mat.set_shader_parameter("cloud_scale", OTLWorldEnv.CLOUD_SCALE)
	mat.set_shader_parameter("cloud_speed", OTLWorldEnv.CLOUD_SPEED)
	# Backdrop extras (dusk defaults = the first entry of OTLWorldEnv.BACKDROPS).
	var b: Dictionary = OTLWorldEnv.BACKDROPS[OTLWorldEnv.DEFAULT_BACKDROP]
	mat.set_shader_parameter("star_intensity", float(b["stars"]))
	mat.set_shader_parameter("scenery_style", int(b["style"]))
	mat.set_shader_parameter("scenery_color", b["near"])
	mat.set_shader_parameter("scenery_far_color", b["far"])
	mat.set_shader_parameter("scenery_height", float(b["height"]))
	mat.set_shader_parameter("scenery_lights", float(b["lights"]))
	mat.set_shader_parameter("ray_strength", float(b.get("rays", 0.0)))

	var sky := Sky.new()
	sky.sky_material = mat
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	sky.radiance_size = Sky.RADIANCE_SIZE_32

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_color = OTLWorldEnv.AMBIENT_COLOR
	env.ambient_light_energy = OTLWorldEnv.AMBIENT_ENERGY
	env.ambient_light_sky_contribution = OTLWorldEnv.AMBIENT_SKY_CONTRIBUTION
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = OTLWorldEnv.TONEMAP_MODE
	env.tonemap_exposure = OTLWorldEnv.TONEMAP_EXPOSURE
	env.tonemap_white = OTLWorldEnv.TONEMAP_WHITE
	# Mirror the WorldEnvironment features so their pipelines compile here as well.
	env.glow_enabled = true
	env.glow_intensity = OTLWorldEnv.GLOW_INTENSITY
	env.glow_bloom = OTLWorldEnv.GLOW_BLOOM
	env.glow_hdr_threshold = OTLWorldEnv.GLOW_HDR_THRESHOLD
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	for i in OTLWorldEnv.GLOW_LEVELS.size():
		env.set_glow_level(i, OTLWorldEnv.GLOW_LEVELS[i])
	env.ssao_enabled = true
	env.ssao_radius = OTLWorldEnv.SSAO_RADIUS
	env.ssao_intensity = OTLWorldEnv.SSAO_INTENSITY
	env.ssao_power = OTLWorldEnv.SSAO_POWER
	env.ssil_enabled = true
	env.ssil_radius = OTLWorldEnv.SSIL_RADIUS
	env.ssil_intensity = OTLWorldEnv.SSIL_INTENSITY
	env.fog_enabled = true
	env.fog_light_color = OTLWorldEnv.FOG_LIGHT_COLOR
	env.fog_density = OTLWorldEnv.FOG_DENSITY
	env.fog_sky_affect = OTLWorldEnv.FOG_SKY_AFFECT
	env.fog_sun_scatter = OTLWorldEnv.FOG_SUN_SCATTER
	env.ssr_enabled = true
	env.ssr_max_steps = OTLWorldEnv.SSR_MAX_STEPS
	env.ssr_fade_in = OTLWorldEnv.SSR_FADE_IN
	env.ssr_fade_out = OTLWorldEnv.SSR_FADE_OUT
	env.ssr_depth_tolerance = OTLWorldEnv.SSR_DEPTH_TOLERANCE
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = OTLWorldEnv.VOLUMETRIC_FOG_DENSITY
	env.volumetric_fog_albedo = OTLWorldEnv._fog_albedo(OTLWorldEnv.FOG_LIGHT_COLOR)
	env.volumetric_fog_anisotropy = OTLWorldEnv.VOLUMETRIC_FOG_ANISOTROPY
	env.volumetric_fog_length = OTLWorldEnv.VOLUMETRIC_FOG_LENGTH
	env.volumetric_fog_detail_spread = OTLWorldEnv.VOLUMETRIC_FOG_DETAIL_SPREAD
	env.volumetric_fog_ambient_inject = OTLWorldEnv.VOLUMETRIC_FOG_AMBIENT_INJECT
	env.volumetric_fog_gi_inject = OTLWorldEnv.VOLUMETRIC_FOG_GI_INJECT
	env.volumetric_fog_sky_affect = OTLWorldEnv.VOLUMETRIC_FOG_SKY_AFFECT
	env.volumetric_fog_temporal_reprojection_enabled = true
	env.volumetric_fog_temporal_reprojection_amount = OTLWorldEnv.VOLUMETRIC_FOG_TEMPORAL_AMOUNT
	env.adjustment_enabled = true
	env.adjustment_brightness = OTLWorldEnv.ADJ_BRIGHTNESS
	env.adjustment_contrast = OTLWorldEnv.ADJ_CONTRAST
	env.adjustment_saturation = OTLWorldEnv.ADJ_SATURATION
	return env


func _surface_material(pattern: int, base_color: Color, rough: float, metal: float, grid_scale: float, line_color: Color, line_strength: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = SURFACE_SHADER
	mat.set_shader_parameter("pattern", pattern)
	mat.set_shader_parameter("base_color", base_color)
	mat.set_shader_parameter("roughness", rough)
	mat.set_shader_parameter("metallic", metal)
	mat.set_shader_parameter("grid_scale", grid_scale)
	mat.set_shader_parameter("line_color", line_color)
	mat.set_shader_parameter("line_strength", line_strength)
	# Same generated albedo tile the arenas use, so texture sampling is warmed here too.
	OTLMapMaterials.apply_surface_texture(mat, pattern)
	return mat


func _lane_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = LANE_SHADER
	mat.set_shader_parameter("color", Color(1.0, 0.69, 0.125, 1.0))
	mat.set_shader_parameter("energy", 2.5)
	mat.set_shader_parameter("pulse_speed", 2.0)
	return mat


# One shared rim material: every look parameter is an instance uniform driven per probe.
func _rim_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = RIM_SHADER
	return mat


func _apply_rim_instance(probe: MeshInstance3D, ghost: bool) -> void:
	probe.set_instance_shader_parameter("body_color", Color(0.20, 0.23, 0.28, 1.0))
	probe.set_instance_shader_parameter("rim_color", Color(1.0, 0.69, 0.125, 1.0))
	probe.set_instance_shader_parameter("rim_power", 2.5)
	probe.set_instance_shader_parameter("rim_strength", 2.2)
	probe.set_instance_shader_parameter("flash", 0.5 if ghost else 0.0)
	probe.set_instance_shader_parameter("ghost", 1.0 if ghost else 0.0)
	probe.set_instance_shader_parameter("outline_color", Color(0.22, 0.83, 0.95, 1.0))
	probe.set_instance_shader_parameter("outline_width", 0.30)
	probe.set_instance_shader_parameter("outline_strength", 1.6)
	probe.set_instance_shader_parameter("ping_x", 0.2 if ghost else -2.0)


func _apply_vfx_instance(probe: MeshInstance3D, ring: bool) -> void:
	probe.set_instance_shader_parameter("tint", Color(1.0, 0.80, 0.42, 1.0))
	probe.set_instance_shader_parameter("fade", 1.0 if ring else 0.6)
	probe.set_instance_shader_parameter("intensity", 2.6)


func _prewarm_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = PREWARM_SHADER
	mat.set_shader_parameter("tint", Color(0.5, 0.5, 0.5, 1.0))
	return mat


# Additive pool material: ring_shape 0 = solid glow, 1 = billboard ring. Look is per instance.
func _vfx_material(ring_shape: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = VFX_SHADER
	mat.set_shader_parameter("ring_shape", ring_shape)
	return mat
