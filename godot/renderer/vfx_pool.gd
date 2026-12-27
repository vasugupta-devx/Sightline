class_name OTLVfxPool
extends Node3D

# Open Tactical Lab — pooled, zero-GC shot feedback VFX.
# Everything is built once in setup():
#   * TRACER_COUNT thin additive segments (bullet tracers, ~90 ms fade)
#   * SPARK_COUNT sparks drawn by ONE MultiMeshInstance3D (hidden when no spark is alive)
#   * RING_COUNT billboard ring flashes (headshot ring + subtle hit ring)
# All meshes share two ShaderMaterials of vfx_additive.gdshader (solid / ring); per-item state
# lives in preallocated arrays, so firing a shot allocates nothing. spawn_shot() is called from
# main.gd when the snapshot's shot counter increases; _process() only runs while something is
# alive.

const VFX_SHADER: Shader = preload("res://renderer/shaders/vfx_additive.gdshader")

const TRACER_COUNT := 12
const SPARK_COUNT := 48
const RING_COUNT := 6

const TRACER_LIFE := 0.09
const TRACER_THICKNESS := 0.022
const TRACER_COLOR := Color(1.0, 0.82, 0.46, 1.0)
const TRACER_INTENSITY := 2.6

const SPARK_LIFE := 0.34
const SPARK_GRAVITY := 9.0
const SPARK_SIZE := Vector3(0.028, 0.028, 0.14)
const SPARK_SPEED := 7.5
const SPARK_COLOR := Color(1.0, 0.70, 0.32, 1.0)
const SPARK_INTENSITY := 3.2

const RING_LIFE_HIT := 0.22
const RING_LIFE_HEAD := 0.30
const RING_START_HIT := 0.34
const RING_END_HIT := 0.95
const RING_START_HEAD := 0.42
const RING_END_HEAD := 1.55
const RING_COLOR_HIT := Color(1.0, 0.86, 0.55, 1.0)
const RING_COLOR_HEAD := Color(1.0, 0.56, 0.22, 1.0)
const RING_INTENSITY := 2.8

var _built: bool = false
var _camera: Camera3D = null
var _solid_mat: ShaderMaterial = null
var _ring_mat: ShaderMaterial = null

# Tracers (one MeshInstance3D each, additive segment).
var _tracers: Array[MeshInstance3D] = []
var _tracer_life: PackedFloat32Array = PackedFloat32Array()

# Sparks (single multimesh; state in flat arrays).
var _sparks_mm: MultiMesh = null
var _sparks_node: MultiMeshInstance3D = null
var _spark_pos: PackedVector3Array = PackedVector3Array()
var _spark_vel: PackedVector3Array = PackedVector3Array()
var _spark_life: PackedFloat32Array = PackedFloat32Array()
var _spark_active: int = 0
var _spark_rng: RandomNumberGenerator = null

# Rings (billboard quads facing the camera, additive ring).
var _rings: Array[MeshInstance3D] = []
var _ring_life: PackedFloat32Array = PackedFloat32Array()
var _ring_dur: PackedFloat32Array = PackedFloat32Array()
var _ring_base: PackedFloat32Array = PackedFloat32Array()
var _ring_end: PackedFloat32Array = PackedFloat32Array()

var _any_active: bool = false


func _ready() -> void:
	ensure_built()
	set_process(false)


func setup(camera: Camera3D) -> void:
	_camera = camera
	ensure_built()


# Builds every pooled mesh/material once (called lazily from _ready or the first spawn).
func ensure_built() -> void:
	if _built:
		return
	_built = true

	_solid_mat = ShaderMaterial.new()
	_solid_mat.shader = VFX_SHADER
	_solid_mat.set_shader_parameter("ring_shape", 0.0)

	_ring_mat = ShaderMaterial.new()
	_ring_mat.shader = VFX_SHADER
	_ring_mat.set_shader_parameter("ring_shape", 1.0)

	_spark_rng = RandomNumberGenerator.new()
	_spark_rng.seed = 0x51A7

	# ---- tracers: unit-length thin box along -Z, positioned/scaled per shot ----
	var tracer_mesh := BoxMesh.new()
	tracer_mesh.size = Vector3(TRACER_THICKNESS, TRACER_THICKNESS, 1.0)
	for i in TRACER_COUNT:
		var mi := MeshInstance3D.new()
		mi.name = "Tracer%02d" % i
		mi.mesh = tracer_mesh
		mi.material_override = _solid_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		add_child(mi)
		_tracers.append(mi)
	_tracer_life.resize(TRACER_COUNT)
	_tracer_life.fill(0.0)

	# ---- sparks: one MultiMesh of tiny additive streaks ----
	_sparks_mm = MultiMesh.new()
	_sparks_mm.transform_format = MultiMesh.TRANSFORM_3D
	var spark_mesh := BoxMesh.new()
	spark_mesh.size = SPARK_SIZE
	_sparks_mm.mesh = spark_mesh
	_sparks_mm.instance_count = SPARK_COUNT
	for i in SPARK_COUNT:
		_sparks_mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO), Vector3(0.0, -1000.0, 0.0)))
	_sparks_node = MultiMeshInstance3D.new()
	_sparks_node.name = "Sparks"
	_sparks_node.multimesh = _sparks_mm
	_sparks_node.material_override = _solid_mat
	_sparks_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_sparks_node.visible = false
	add_child(_sparks_node)
	_spark_pos.resize(SPARK_COUNT)
	_spark_vel.resize(SPARK_COUNT)
	_spark_life.resize(SPARK_COUNT)
	_spark_life.fill(0.0)
	_spark_active = 0

	# ---- rings: billboard quads ----
	var ring_mesh := QuadMesh.new()
	ring_mesh.size = Vector2(1.0, 1.0)
	for i in RING_COUNT:
		var mi := MeshInstance3D.new()
		mi.name = "Ring%02d" % i
		mi.mesh = ring_mesh
		mi.material_override = _ring_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		add_child(mi)
		_rings.append(mi)
	_ring_life.resize(RING_COUNT)
	_ring_dur.resize(RING_COUNT)
	_ring_base.resize(RING_COUNT)
	_ring_end.resize(RING_COUNT)
	_ring_life.fill(0.0)

	set_process(false)


# Fires one shot's worth of feedback: tracer muzzle -> end, impact sparks, and (on a hit) a
# subtle hit ring or a brighter headshot ring at the target.
#   head_hit        true when the shot was a headshot (last_hit_head)
#   impact_point    ray end point (target surface or wall)
#   impact_normal   surface normal for spark direction (zero vectors use the reverse of dir)
#   ring_center     target centre for the ring flash (ignored when the shot missed)
func spawn_shot(muzzle: Vector3, impact_point: Vector3, head_hit: bool, hit: bool, ring_center: Vector3, impact_normal: Vector3, dir: Vector3) -> void:
	ensure_built()
	_spawn_tracer(muzzle, impact_point)
	_spawn_sparks(impact_point, impact_normal, dir)
	if hit:
		_spawn_ring(ring_center, head_hit)
	if not _any_active:
		_any_active = true
		set_process(true)


# Hides and expires every live effect (drill restart / exit / finish).
func reset() -> void:
	if not _built:
		return
	for i in TRACER_COUNT:
		_tracer_life[i] = 0.0
		_tracers[i].visible = false
	for i in SPARK_COUNT:
		_spark_life[i] = 0.0
	_spark_active = 0
	if _sparks_node != null:
		_sparks_node.visible = false
	for i in RING_COUNT:
		_ring_life[i] = 0.0
		_rings[i].visible = false
	_any_active = false
	set_process(false)


func _process(delta: float) -> void:
	if not _any_active:
		set_process(false)
		return
	var alive: bool = false

	# ---- tracers ----
	for i in TRACER_COUNT:
		var life: float = _tracer_life[i]
		if life <= 0.0:
			continue
		life -= delta
		_tracer_life[i] = life
		if life <= 0.0:
			_tracers[i].visible = false
			continue
		_tracers[i].set_instance_shader_parameter("fade", clampf(life / TRACER_LIFE, 0.0, 1.0))
		alive = true

	# ---- sparks ----
	if _spark_active > 0:
		var any_spark: bool = false
		for i in SPARK_COUNT:
			var life: float = _spark_life[i]
			if life <= 0.0:
				continue
			life -= delta
			if life <= 0.0:
				_spark_life[i] = 0.0
				_sparks_mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO), Vector3(0.0, -1000.0, 0.0)))
				continue
			any_spark = true
			var vel: Vector3 = _spark_vel[i]
			vel.y -= SPARK_GRAVITY * delta
			vel *= 1.0 - minf(2.4 * delta, 0.5)
			_spark_vel[i] = vel
			var p: Vector3 = _spark_pos[i] + vel * delta
			_spark_pos[i] = p
			_spark_life[i] = life
			# Stretch the streak along its velocity, fade by shrinking.
			var speed: float = vel.length()
			var k: float = clampf(life / SPARK_LIFE, 0.0, 1.0) * minf(speed / 4.0, 1.0)
			if speed > 0.001:
				var up: Vector3 = vel / speed
				var ref: Vector3 = Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT
				var side: Vector3 = up.cross(ref).normalized()
				var fwd: Vector3 = side.cross(up).normalized()
				_sparks_mm.set_instance_transform(i, Transform3D(Basis(side * k, up * k, -fwd * k), p))
			else:
				_sparks_mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3(k, k, k)), p))
		if any_spark:
			alive = true
		else:
			_spark_active = 0
			_sparks_node.visible = false

	# ---- rings ----
	for i in RING_COUNT:
		var life: float = _ring_life[i]
		if life <= 0.0:
			continue
		life -= delta
		_ring_life[i] = life
		if life <= 0.0:
			_rings[i].visible = false
			continue
		var t: float = 1.0 - clampf(life / maxf(_ring_dur[i], 0.001), 0.0, 1.0)
		var size: float = lerpf(_ring_base[i], _ring_end[i], 1.0 - (1.0 - t) * (1.0 - t))
		var ring: MeshInstance3D = _rings[i]
		ring.scale = Vector3(size, size, size)
		ring.set_instance_shader_parameter("fade", clampf(1.0 - t, 0.0, 1.0))
		if _camera != null and is_instance_valid(_camera):
			# Camera faces along -Z, so the quad's +Z must point away from the camera.
			ring.global_transform = Transform3D(_camera.global_transform.basis.orthonormalized().scaled(Vector3(size, size, size)), ring.global_transform.origin)
		alive = true

	_any_active = alive
	if not alive:
		set_process(false)


func _spawn_tracer(from: Vector3, to: Vector3) -> void:
	var d: Vector3 = to - from
	var length: float = d.length()
	if length < 0.05:
		return
	var slot: int = 0
	var worst: float = 1e9
	for i in TRACER_COUNT:
		if _tracer_life[i] <= 0.0:
			slot = i
			worst = -1.0
			break
		if _tracer_life[i] < worst:
			worst = _tracer_life[i]
			slot = i
	var dir: Vector3 = d / length
	var mi: MeshInstance3D = _tracers[slot]
	# Box is unit length along Z; place its centre half-way and aim +Z from muzzle to impact.
	mi.global_transform = Transform3D(Basis.looking_at(dir, Vector3.UP if absf(dir.y) < 0.98 else Vector3.RIGHT), from + dir * (length * 0.5))
	mi.scale = Vector3(1.0, 1.0, length)
	mi.visible = true
	_tracer_life[slot] = TRACER_LIFE
	mi.set_instance_shader_parameter("tint", TRACER_COLOR)
	mi.set_instance_shader_parameter("intensity", TRACER_INTENSITY)
	mi.set_instance_shader_parameter("fade", 1.0)


func _spawn_sparks(at: Vector3, normal: Vector3, dir: Vector3) -> void:
	var n: Vector3 = normal.normalized() if normal.length_squared() > 0.0001 else -dir.normalized()
	var t1: Vector3 = n.cross(Vector3.UP if absf(n.y) < 0.95 else Vector3.RIGHT).normalized()
	var t2: Vector3 = n.cross(t1).normalized()
	var spawned: int = 0
	for i in SPARK_COUNT:
		if spawned >= 10:
			break
		if _spark_life[i] > 0.0:
			continue
		var a: float = _spark_rng.randf() * TAU
		var spread: float = _spark_rng.randf_range(0.25, 0.85)
		var v: Vector3 = (n + (t1 * cos(a) + t2 * sin(a)) * spread * 1.1).normalized() * _spark_rng.randf_range(SPARK_SPEED * 0.45, SPARK_SPEED)
		_spark_pos[i] = at + n * 0.02
		_spark_vel[i] = v
		_spark_life[i] = SPARK_LIFE * _spark_rng.randf_range(0.6, 1.0)
		spawned += 1
	if spawned > 0:
		_spark_active += spawned
		_sparks_node.visible = true
		_sparks_node.set_instance_shader_parameter("tint", SPARK_COLOR)
		_sparks_node.set_instance_shader_parameter("intensity", SPARK_INTENSITY)


func _spawn_ring(center: Vector3, head: bool) -> void:
	var slot: int = 0
	var worst: float = 1e9
	for i in RING_COUNT:
		if _ring_life[i] <= 0.0:
			slot = i
			worst = -1.0
			break
		if _ring_life[i] < worst:
			worst = _ring_life[i]
			slot = i
	var mi: MeshInstance3D = _rings[slot]
	mi.visible = true
	mi.global_transform = Transform3D(Basis.IDENTITY.scaled(Vector3(RING_START_HIT, RING_START_HIT, RING_START_HIT)), center)
	_ring_dur[slot] = RING_LIFE_HEAD if head else RING_LIFE_HIT
	_ring_life[slot] = _ring_dur[slot]
	_ring_base[slot] = RING_START_HEAD if head else RING_START_HIT
	_ring_end[slot] = RING_END_HEAD if head else RING_END_HIT
	mi.set_instance_shader_parameter("tint", RING_COLOR_HEAD if head else RING_COLOR_HIT)
	mi.set_instance_shader_parameter("intensity", RING_INTENSITY)
	mi.set_instance_shader_parameter("fade", 1.0)
