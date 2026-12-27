class_name OTLWorldEnv
extends WorldEnvironment

# Open Tactical Lab - runtime Environment builder.
# Everything (sky shader material, AgX tonemap, SSAO, bloom, depth fog) is created in code so
# no .tres / .env resource files exist in the repository.
#
# Wiring:  add OTLWorldEnv to the scene tree (OTLLightingRig already adds one as its child).
#          main.gd should not add a second WorldEnvironment; the first enabled one wins.
#          OTLShaderPrewarm mirrors every constant below so the pipelines compile on boot.

const SKY_SHADER: Shader = preload("res://renderer/shaders/sky_procedural.gdshader")

# Direction pointing from the arena toward the sun (matches OTLLightingRig.SUN_DIR).
const SUN_DIR := Vector3(0.45, 0.62, 0.35)
# Deep cool zenith, brighter pale horizon band, neutral dark ground bounce.
const TOP_COLOR := Color(0.018, 0.032, 0.062, 1.0)
const HORIZON_COLOR := Color(0.24, 0.31, 0.40, 1.0)
const GROUND_COLOR := Color(0.022, 0.026, 0.034, 1.0)
const SUN_COLOR := Color(1.0, 0.84, 0.62, 1.0)
const SUN_ENERGY := 5.0
const CLOUD_AMOUNT := 0.42
const CLOUD_SCALE := 2.4
const CLOUD_SPEED := 0.012
const FOG_LIGHT_COLOR := Color(0.10, 0.135, 0.19, 1.0)
# Ambient = neutral cool-grey mixed 45 % with the sky so shadow-side walls stay slate, not navy.
const AMBIENT_COLOR := Color(0.55, 0.57, 0.60, 1.0)
const AMBIENT_ENERGY := 0.9
const AMBIENT_SKY_CONTRIBUTION := 0.45

# AgX filmic tonemap (soft highlight roll-off, natural saturation under a low sun) with a
# small exposure lift and gentle contrast/saturation grade. Glow stays low: only emissive
# cues, lane strips and hit flashes pass the HDR threshold, never lit concrete.
const TONEMAP_MODE := Environment.TONE_MAPPER_AGX
const TONEMAP_EXPOSURE := 1.25
const TONEMAP_WHITE := 6.0
const ADJ_BRIGHTNESS := 1.0
const ADJ_CONTRAST := 1.1
const ADJ_SATURATION := 1.12
const SSAO_RADIUS := 1.2
const SSAO_INTENSITY := 2.6
const SSAO_POWER := 1.6
# Screen-space reflections: live, view-dependent reflections on glossy floor plates, metal
# panels and lacquered targets (half resolution per the project's ssr half_size setting).
# On by default; the Performance preset switches it off.
const SSR_MAX_STEPS := 24
const SSR_FADE_IN := 0.15
const SSR_FADE_OUT := 2.0
const SSR_DEPTH_TOLERANCE := 0.25
# Volumetric lighting (64^3 froxel fog lit by the key light): real god-ray shafts through
# open arena gates, pillars and cover. Low density keeps contrast while catching the sun;
# temporal reprojection smooths the volume. On by default; Performance preset disables it.
const VOLUMETRIC_FOG_DENSITY := 0.011
const VOLUMETRIC_FOG_ANISOTROPY := 0.62
const VOLUMETRIC_FOG_LENGTH := 56.0
const VOLUMETRIC_FOG_DETAIL_SPREAD := 1.6
const VOLUMETRIC_FOG_AMBIENT_INJECT := 0.35
const VOLUMETRIC_FOG_GI_INJECT := 0.0
const VOLUMETRIC_FOG_SKY_AFFECT := 0.20
const VOLUMETRIC_FOG_TEMPORAL_AMOUNT := 0.90
# Full-resolution SSAO and its quality tier are project settings
# (rendering/environment/ssao/half_size=false, quality=2) and are not set here.
# Glow stays tight: the HDR threshold sits above lit albedo and target fill so only
# emissive strips, hit flashes and rim highlights bloom; the wide halo levels are muted so
# bright lines and balls keep crisp edges instead of smearing.
const GLOW_INTENSITY := 0.42
const GLOW_BLOOM := 0.10
const GLOW_HDR_THRESHOLD := 1.22
# Per-level glow weights (levels 1..7, small blur -> wide halo): a stronger mid band gives
# emissive strips, windows and target glints a soft photographic bloom halo.
const GLOW_LEVELS: PackedFloat32Array = [0.0, 0.55, 1.0, 0.65, 0.45, 0.2, 0.0]
# Screen-space indirect light (bounce fill on shadowed faces). Off by default (Balanced);
# the Settings Graphics card enables it for the Quality / Ultra presets.
const SSIL_RADIUS := 4.0
const SSIL_INTENSITY := 1.25
const FOG_DENSITY := 0.0022
const FOG_SKY_AFFECT := 0.15
const FOG_SUN_SCATTER := 0.12

# Colour grades layered on top of any backdrop by the Graphics quality preset. "default"
# is the tuned baseline above (Balanced / Performance / Quality / Ultra); "vibrant" is the
# Vibrant preset: richer saturation and contrast with a slightly lower HDR glow threshold
# so lit surfaces, sky and emissive cues pop. Grades never touch sky/fog/ambient/exposure,
# so every backdrop keeps its own mood.
const DEFAULT_GRADE := "default"
const COLOR_GRADES: Dictionary = {
	"default": {
		"brightness": 1.0, "contrast": 1.1, "saturation": 1.12,
		"glow_intensity": 0.42, "glow_bloom": 0.10, "glow_threshold": 1.22,
	},
	"vibrant": {
		"brightness": 1.04, "contrast": 1.22, "saturation": 1.42,
		"glow_intensity": 0.58, "glow_bloom": 0.16, "glow_threshold": 1.08,
	},
}

# ---------------------------------------------------------------------------
# Backdrops: selectable sky + lighting moods (Settings -> Graphics -> Background).
# Each entry drives the sky shader (colours, sun, clouds, stars, horizon scenery), the
# fog colour + density scale, ambient light, exposure and the key/fill lights (the rig
# applies those). The sun direction never changes, so the lit geometry is identical in
# every mood. Scenery styles: 0 none, 1 mountains, 2 city skyline, 3 rolling hills.
# ---------------------------------------------------------------------------
const SCENERY_NONE := 0
const SCENERY_MOUNTAINS := 1
const SCENERY_SKYLINE := 2
const SCENERY_HILLS := 3
const DEFAULT_BACKDROP := "dusk"
const BACKDROP_ORDER: Array[String] = ["dusk", "dawn", "day", "alpine", "night", "overcast"]
const BACKDROP_LABELS: Dictionary = {
	"dusk": "Dusk — warm sun, mountain ranges",
	"dawn": "Dawn — rose horizon, soft hills",
	"day": "Clear Day — blue sky, far ridge",
	"alpine": "Alpine — snow peaks, crisp light",
	"night": "Night — stars, lit city skyline",
	"overcast": "Overcast — soft grey, heavy cloud",
}
const BACKDROPS: Dictionary = {
	"dusk": {
		"top": Color(0.018, 0.032, 0.062, 1.0), "horizon": Color(0.24, 0.31, 0.40, 1.0),
		"ground": Color(0.022, 0.026, 0.034, 1.0), "sun": Color(1.0, 0.84, 0.62, 1.0),
		"sun_energy": 5.0, "clouds": 0.42, "cloud_scale": 2.4, "stars": 1.0, "rays": 0.42,
		"fog": Color(0.10, 0.135, 0.19, 1.0), "fog_scale": 1.0,
		"ambient": Color(0.55, 0.57, 0.60, 1.0), "ambient_energy": 0.9, "exposure": 1.25,
		"key": Color(1.0, 0.90, 0.78, 1.0), "key_energy": 1.65,
		"fill": Color(0.80, 0.86, 0.96, 1.0), "fill_energy": 0.36,
		"style": SCENERY_MOUNTAINS, "near": Color(0.035, 0.045, 0.065, 1.0),
		"far": Color(0.085, 0.105, 0.145, 1.0), "height": 0.30, "lights": 0.0,
	},
	"dawn": {
		"top": Color(0.06, 0.048, 0.125, 1.0), "horizon": Color(0.62, 0.35, 0.33, 1.0),
		"ground": Color(0.038, 0.028, 0.034, 1.0), "sun": Color(1.0, 0.60, 0.42, 1.0),
		"sun_energy": 4.4, "clouds": 0.52, "cloud_scale": 2.0, "stars": 0.4, "rays": 0.48,
		"fog": Color(0.25, 0.16, 0.18, 1.0), "fog_scale": 1.15,
		"ambient": Color(0.62, 0.54, 0.60, 1.0), "ambient_energy": 0.95, "exposure": 1.2,
		"key": Color(1.0, 0.82, 0.72, 1.0), "key_energy": 1.6,
		"fill": Color(0.76, 0.72, 0.95, 1.0), "fill_energy": 0.34,
		"style": SCENERY_HILLS, "near": Color(0.075, 0.045, 0.075, 1.0),
		"far": Color(0.20, 0.13, 0.17, 1.0), "height": 0.30, "lights": 0.0,
	},
	"day": {
		"top": Color(0.07, 0.17, 0.40, 1.0), "horizon": Color(0.56, 0.72, 0.88, 1.0),
		"ground": Color(0.05, 0.06, 0.07, 1.0), "sun": Color(1.0, 0.96, 0.88, 1.0),
		"sun_energy": 6.0, "clouds": 0.36, "cloud_scale": 2.6, "stars": 0.0, "rays": 0.32,
		"fog": Color(0.48, 0.60, 0.74, 1.0), "fog_scale": 0.9,
		"ambient": Color(0.60, 0.66, 0.74, 1.0), "ambient_energy": 1.05, "exposure": 1.05,
		"key": Color(1.0, 0.97, 0.92, 1.0), "key_energy": 1.9,
		"fill": Color(0.74, 0.84, 1.0, 1.0), "fill_energy": 0.46,
		"style": SCENERY_MOUNTAINS, "near": Color(0.12, 0.20, 0.28, 1.0),
		"far": Color(0.40, 0.52, 0.66, 1.0), "height": 0.30, "lights": 0.0,
	},
	"alpine": {
		"top": Color(0.045, 0.13, 0.34, 1.0), "horizon": Color(0.52, 0.68, 0.86, 1.0),
		"ground": Color(0.06, 0.07, 0.085, 1.0), "sun": Color(1.0, 0.97, 0.92, 1.0),
		"sun_energy": 6.5, "clouds": 0.30, "cloud_scale": 2.8, "stars": 0.0, "rays": 0.28,
		"fog": Color(0.58, 0.70, 0.84, 1.0), "fog_scale": 0.85,
		"ambient": Color(0.64, 0.70, 0.80, 1.0), "ambient_energy": 1.10, "exposure": 1.08,
		"key": Color(1.0, 0.98, 0.94, 1.0), "key_energy": 1.95,
		"fill": Color(0.72, 0.84, 1.0, 1.0), "fill_energy": 0.48,
		"style": SCENERY_MOUNTAINS, "near": Color(0.28, 0.38, 0.52, 1.0),
		"far": Color(0.68, 0.76, 0.88, 1.0), "height": 0.36, "lights": 0.0,
	},
	"night": {
		"top": Color(0.008, 0.014, 0.036, 1.0), "horizon": Color(0.05, 0.08, 0.155, 1.0),
		"ground": Color(0.010, 0.012, 0.018, 1.0), "sun": Color(0.72, 0.80, 1.0, 1.0),
		"sun_energy": 2.2, "clouds": 0.25, "cloud_scale": 2.2, "stars": 2.6, "rays": 0.24,
		"fog": Color(0.028, 0.042, 0.078, 1.0), "fog_scale": 1.1,
		"ambient": Color(0.34, 0.40, 0.55, 1.0), "ambient_energy": 0.82, "exposure": 1.35,
		"key": Color(0.62, 0.72, 1.0, 1.0), "key_energy": 0.82,
		"fill": Color(0.45, 0.52, 0.72, 1.0), "fill_energy": 0.26,
		"style": SCENERY_SKYLINE, "near": Color(0.016, 0.022, 0.040, 1.0),
		"far": Color(0.032, 0.048, 0.082, 1.0), "height": 0.40, "lights": 1.8,
	},
	"overcast": {
		"top": Color(0.20, 0.235, 0.28, 1.0), "horizon": Color(0.50, 0.545, 0.60, 1.0),
		"ground": Color(0.05, 0.055, 0.062, 1.0), "sun": Color(0.92, 0.93, 0.95, 1.0),
		"sun_energy": 1.6, "clouds": 0.88, "cloud_scale": 1.9, "stars": 0.0, "rays": 0.0,
		"fog": Color(0.36, 0.39, 0.44, 1.0), "fog_scale": 1.25,
		"ambient": Color(0.58, 0.61, 0.66, 1.0), "ambient_energy": 1.15, "exposure": 1.28,
		"key": Color(0.90, 0.93, 0.98, 1.0), "key_energy": 1.32,
		"fill": Color(0.70, 0.75, 0.84, 1.0), "fill_energy": 0.56,
		"style": SCENERY_HILLS, "near": Color(0.10, 0.115, 0.14, 1.0),
		"far": Color(0.20, 0.22, 0.26, 1.0), "height": 0.27, "lights": 0.0,
	},
}

var sky_material: ShaderMaterial = null
var built_environment: Environment = null
var backdrop_key: String = DEFAULT_BACKDROP
var grade_key: String = DEFAULT_GRADE


func _ready() -> void:
	ensure_environment()


# Builds (once) and assigns the Environment. Safe to call again from outside.
func ensure_environment() -> void:
	if built_environment != null and environment == built_environment:
		return

	var mat := ShaderMaterial.new()
	mat.shader = SKY_SHADER
	mat.set_shader_parameter("top_color", TOP_COLOR)
	mat.set_shader_parameter("horizon_color", HORIZON_COLOR)
	mat.set_shader_parameter("ground_color", GROUND_COLOR)
	mat.set_shader_parameter("sun_color", SUN_COLOR)
	mat.set_shader_parameter("sun_energy", SUN_ENERGY)
	mat.set_shader_parameter("sun_dir", SUN_DIR.normalized())
	mat.set_shader_parameter("cloud_amount", CLOUD_AMOUNT)
	mat.set_shader_parameter("cloud_scale", CLOUD_SCALE)
	mat.set_shader_parameter("cloud_speed", CLOUD_SPEED)
	mat.set_shader_parameter("ray_strength", float(BACKDROPS[DEFAULT_BACKDROP].get("rays", 0.0)))
	sky_material = mat

	var sky := Sky.new()
	sky.sky_material = mat
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	# Incremental keeps the radiance map cheap while still following the slow cloud drift.
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky

	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_color = AMBIENT_COLOR
	env.ambient_light_energy = AMBIENT_ENERGY
	env.ambient_light_sky_contribution = AMBIENT_SKY_CONTRIBUTION
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY

	env.tonemap_mode = TONEMAP_MODE
	env.tonemap_exposure = TONEMAP_EXPOSURE
	env.tonemap_white = TONEMAP_WHITE

	env.ssao_enabled = true
	env.ssao_radius = SSAO_RADIUS
	env.ssao_intensity = SSAO_INTENSITY
	env.ssao_power = SSAO_POWER

	env.ssr_enabled = true
	env.ssr_max_steps = SSR_MAX_STEPS
	env.ssr_fade_in = SSR_FADE_IN
	env.ssr_fade_out = SSR_FADE_OUT
	env.ssr_depth_tolerance = SSR_DEPTH_TOLERANCE

	env.ssil_enabled = false
	env.ssil_radius = SSIL_RADIUS
	env.ssil_intensity = SSIL_INTENSITY

	env.glow_enabled = true
	env.glow_intensity = GLOW_INTENSITY
	env.glow_bloom = GLOW_BLOOM
	env.glow_hdr_threshold = GLOW_HDR_THRESHOLD
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	for i in GLOW_LEVELS.size():
		env.set_glow_level(i, GLOW_LEVELS[i])

	env.fog_enabled = true
	env.fog_light_color = FOG_LIGHT_COLOR
	env.fog_light_energy = 1.0
	env.fog_density = FOG_DENSITY
	env.fog_sky_affect = FOG_SKY_AFFECT
	env.fog_sun_scatter = FOG_SUN_SCATTER

	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = VOLUMETRIC_FOG_DENSITY
	env.volumetric_fog_albedo = _fog_albedo(FOG_LIGHT_COLOR)
	env.volumetric_fog_anisotropy = VOLUMETRIC_FOG_ANISOTROPY
	env.volumetric_fog_length = VOLUMETRIC_FOG_LENGTH
	env.volumetric_fog_detail_spread = VOLUMETRIC_FOG_DETAIL_SPREAD
	env.volumetric_fog_ambient_inject = VOLUMETRIC_FOG_AMBIENT_INJECT
	env.volumetric_fog_gi_inject = VOLUMETRIC_FOG_GI_INJECT
	env.volumetric_fog_sky_affect = VOLUMETRIC_FOG_SKY_AFFECT
	env.volumetric_fog_temporal_reprojection_enabled = true
	env.volumetric_fog_temporal_reprojection_amount = VOLUMETRIC_FOG_TEMPORAL_AMOUNT

	env.adjustment_enabled = true
	env.adjustment_brightness = ADJ_BRIGHTNESS
	env.adjustment_contrast = ADJ_CONTRAST
	env.adjustment_saturation = ADJ_SATURATION

	environment = env
	built_environment = env


# Re-tints the sun disc / halo in the sky shader (OTLLightingRig.set_key_color calls this).
func set_sun_color(c: Color) -> void:
	if sky_material == null:
		ensure_environment()
	sky_material.set_shader_parameter("sun_color", c)


# Tints the depth fog so arenas can shift mood (e.g. colder lane fog).
func set_fog_color(c: Color) -> void:
	if built_environment == null:
		ensure_environment()
	built_environment.fog_light_color = c


# Screen-space reflection toggle (Graphics quality presets; on except Performance).
func set_ssr(enabled: bool) -> void:
	if built_environment == null:
		ensure_environment()
	built_environment.ssr_enabled = enabled


func is_ssr_enabled() -> bool:
	if built_environment == null:
		ensure_environment()
	return built_environment.ssr_enabled


# Volumetric fog / god-ray toggle (Graphics quality presets; on except Performance).
func set_volumetric_fog(enabled: bool) -> void:
	if built_environment == null:
		ensure_environment()
	built_environment.volumetric_fog_enabled = enabled


func is_volumetric_fog_enabled() -> bool:
	if built_environment == null:
		ensure_environment()
	return built_environment.volumetric_fog_enabled


# Screen-space indirect lighting toggle (Graphics quality presets; off = Balanced).
func set_ssil(enabled: bool) -> void:
	if built_environment == null:
		ensure_environment()
	built_environment.ssil_enabled = enabled


# Colour grade overlay for the Graphics preset ("default" or "vibrant"). Only the tonemap
# grade and glow are touched; sky, fog, ambient and exposure stay with the backdrop.
func set_color_grade(key: String) -> void:
	if built_environment == null:
		ensure_environment()
	var k: String = key if COLOR_GRADES.has(key) else DEFAULT_GRADE
	grade_key = k
	var g: Dictionary = COLOR_GRADES[k]
	var env: Environment = built_environment
	env.adjustment_enabled = true
	env.adjustment_brightness = float(g["brightness"])
	env.adjustment_contrast = float(g["contrast"])
	env.adjustment_saturation = float(g["saturation"])
	env.glow_intensity = float(g["glow_intensity"])
	env.glow_bloom = float(g["glow_bloom"])
	env.glow_hdr_threshold = float(g["glow_threshold"])


func get_color_grade() -> String:
	return grade_key


# Extra fog density for long sightlines (0 disables the haze, 0.0022 is the default).
func set_fog_density(d: float) -> void:
	if built_environment == null:
		ensure_environment()
	built_environment.fog_density = clampf(d, 0.0, 0.05)


# Applies a backdrop preset to the sky shader, fog colour, ambient light and exposure.
# Unknown keys fall back to DEFAULT_BACKDROP. The key/fill lights and the final fog density
# (arena profile density * fog_scale) are applied by OTLLightingRig.apply_backdrop().
func apply_backdrop(key: String) -> void:
	if built_environment == null:
		ensure_environment()
	var k: String = key if BACKDROPS.has(key) else DEFAULT_BACKDROP
	backdrop_key = k
	var b: Dictionary = BACKDROPS[k]
	var sm: ShaderMaterial = sky_material
	sm.set_shader_parameter("top_color", b["top"])
	sm.set_shader_parameter("horizon_color", b["horizon"])
	sm.set_shader_parameter("ground_color", b["ground"])
	sm.set_shader_parameter("sun_color", b["sun"])
	sm.set_shader_parameter("sun_energy", float(b["sun_energy"]))
	sm.set_shader_parameter("cloud_amount", float(b["clouds"]))
	sm.set_shader_parameter("cloud_scale", float(b["cloud_scale"]))
	sm.set_shader_parameter("star_intensity", float(b["stars"]))
	sm.set_shader_parameter("scenery_style", int(b["style"]))
	sm.set_shader_parameter("scenery_color", b["near"])
	sm.set_shader_parameter("scenery_far_color", b["far"])
	sm.set_shader_parameter("scenery_height", float(b["height"]))
	sm.set_shader_parameter("scenery_lights", float(b["lights"]))
	sm.set_shader_parameter("ray_strength", float(b.get("rays", 0.0)))
	var env: Environment = built_environment
	env.fog_light_color = b["fog"]
	env.volumetric_fog_albedo = _fog_albedo(b["fog"])
	env.volumetric_fog_density = clampf(VOLUMETRIC_FOG_DENSITY * float(b.get("fog_scale", 1.0)), 0.0, 0.05)
	env.ambient_light_color = b["ambient"]
	env.ambient_light_energy = float(b["ambient_energy"])
	env.tonemap_exposure = float(b["exposure"])


# Volumetric fog scatters light rather than absorbing it: normalise the backdrop fog hue to a
# bright scattering albedo so shafts take the mood's colour without darkening the scene.
static func _fog_albedo(fog: Color) -> Color:
	var peak: float = maxf(fog.r, maxf(fog.g, fog.b))
	if peak <= 0.0001:
		return Color(0.85, 0.88, 0.92, 1.0)
	var hue: Color = Color(fog.r / peak, fog.g / peak, fog.b / peak, 1.0)
	hue = hue.lerp(Color(1.0, 1.0, 1.0, 1.0), 0.35)
	return Color(hue.r * 0.85, hue.g * 0.85, hue.b * 0.85, 1.0)


func get_backdrop() -> String:
	return backdrop_key


# Fog density scale of the active backdrop (multiplied onto the arena profile density).
func get_fog_scale() -> float:
	var b: Dictionary = BACKDROPS.get(backdrop_key, BACKDROPS[DEFAULT_BACKDROP])
	return float(b.get("fog_scale", 1.0))
