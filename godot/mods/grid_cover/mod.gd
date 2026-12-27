class_name OTLGridCoverMod
extends Node3D

# Open Tactical Lab — "grid_cover" mod (lazy-loaded; see godot/mods/mod_loader.gd).
#
# A self-contained cover builder used by Drill #12 ("rapid_cover_build_edit"). It never
# builds anything until the player places a piece, and it does not depend on any arena
# script, so it can be added as a child of whatever Node3D is current (normally the arena):
#
#   var mod_node: Node = OTLModLoader.load_mod("grid_cover", arena)
#   mod_node.toggle_edit()                      # enter/leave edit mode, returns new state
#   mod_node.set_kind("wall")                   # "wall" | "ramp" | "cone"
#   mod_node.place_at_aim(camera)               # place a piece, returns true on success
#   mod_node.undo_last()                        # remove the newest piece
#   mod_node.reset_edits()                      # remove every piece
#   mod_node.get_edit_count()                   # 0..40
#   mod_node.edits_changed.connect(func(count): ...)
#
# Pieces
#   wall   BoxMesh 2.4 x 2.4 x 0.3 m, standing on the ground, face toward the player
#   ramp   BoxMesh 2.4 x 0.45 x 2.4 m tilted ~0.3 rad, climbs away from the player
#   cone   CylinderMesh r 0.45 m, h 0.9 m, pointed marker post
# All pieces use OTLMapMaterials.surface(2, ...) — the matte-grid procedural shader with
# 0.5 m cells — so no textures or .tres files are involved. Every piece is a MeshInstance3D
# with a StaticBody3D + matching BoxShape3D / CylinderShape3D collider child, so it blocks
# player movement, line of sight probes and (future) shots immediately.
#
# Placement rules (place_at_aim)
#   * A ray is cast from the camera along its forward axis up to `max_distance` (12 m by
#     default). If it hits arena geometry or an earlier piece, the piece is placed at the
#     hit point; otherwise the drop point is 4 m ahead of the camera, traced down onto the
#     ground below that spot (and if even that finds nothing, 4 m ahead at camera height).
#   * The drop point is snapped to a 0.5 m grid on all three axes (nearest multiple).
#   * Yaw follows the direction the camera faces, snapped to 90 degree steps, so pieces
#     stay aligned with the grid.
#   * The piece's base sits on the snapped point (wall: centre +1.2 m, ramp: lowest corner
#     at the point, cone: centre +0.45 m).
#   * At most 40 pieces may exist at once; place_at_aim() returns false when full.

signal edits_changed(count: int)

const MAX_PIECES := 40
const GRID_SNAP := 0.5
const AIM_DISTANCE := 4.0
const MIN_REACH := 0.5

const KIND_WALL := "wall"
const KIND_RAMP := "ramp"
const KIND_CONE := "cone"

const WALL_SIZE := Vector3(2.4, 2.4, 0.3)
const RAMP_SIZE := Vector3(2.4, 0.45, 2.4)
const RAMP_TILT := 0.3
const CONE_RADIUS := 0.45
const CONE_HEIGHT := 0.9

const COL_WALL := Color(0.30, 0.34, 0.40, 1.0)
const COL_RAMP := Color(0.36, 0.40, 0.46, 1.0)
const COL_CONE := Color(0.80, 0.52, 0.14, 1.0)
const PIECE_GRID_SCALE := 2.0   # matte-grid cells of 0.5 m

var _edit_mode: bool = false
var _kind: String = KIND_WALL
var _pieces: Array[MeshInstance3D] = []
var _pieces_root: Node3D = null
var _mat_wall: ShaderMaterial = null
var _mat_ramp: ShaderMaterial = null
var _mat_cone: ShaderMaterial = null
var _serial: int = 0


func _ready() -> void:
	_ensure_setup()


# ---- edit mode / kind ----------------------------------------------------------------------

# Flips edit mode and returns the new state (true = editing).
func toggle_edit() -> bool:
	_edit_mode = not _edit_mode
	return _edit_mode


# Explicit setter for edit mode (same state as toggle_edit() returns).
func set_edit_mode(on: bool) -> void:
	_edit_mode = on


func get_edit_mode() -> bool:
	return _edit_mode


# Selects the piece kind placed by place_at_aim(): "wall" | "ramp" | "cone".
# Unknown values are ignored (a warning is pushed and the current kind is kept).
func set_kind(kind: String) -> void:
	var k: String = kind.to_lower().strip_edges()
	if k == KIND_WALL or k == KIND_RAMP or k == KIND_CONE:
		_kind = k
	else:
		push_warning("OTLGridCoverMod: unknown kind '%s' (expected wall | ramp | cone)" % kind)


func get_kind() -> String:
	return _kind


# ---- placement -----------------------------------------------------------------------------

# Places one piece according to the camera's aim. Returns true when a piece was created.
# Works whether or not edit mode is on: main.gd decides when to call it while editing.
func place_at_aim(cam: Camera3D, max_distance: float = 12.0) -> bool:
	_ensure_setup()
	_prune()
	if _pieces.size() >= MAX_PIECES:
		return false
	if cam == null or not is_instance_valid(cam) or not cam.is_inside_tree():
		return false
	if _pieces_root == null or not is_instance_valid(_pieces_root):
		_ensure_setup()

	var cam_xf: Transform3D = cam.global_transform
	var origin: Vector3 = cam_xf.origin
	var forward: Vector3 = -cam_xf.basis.z
	if forward.length() < 0.0001:
		forward = Vector3(0.0, 0.0, -1.0)
	forward = forward.normalized()
	var flat_forward := Vector3(forward.x, 0.0, forward.z)
	if flat_forward.length() < 0.0001:
		flat_forward = Vector3(0.0, 0.0, -1.0)
	flat_forward = flat_forward.normalized()

	var point: Vector3 = _aim_point(cam, origin, forward, flat_forward, max_distance)
	var base_pos := Vector3(snappedf(point.x, GRID_SNAP), snappedf(point.y, GRID_SNAP), snappedf(point.z, GRID_SNAP))

	# Yaw from the camera's heading, snapped to 90 degree steps (grid aligned).
	var yaw: float = snappedf(atan2(-flat_forward.x, -flat_forward.z), PI * 0.5)
	var yaw_basis := Basis(Vector3.UP, yaw)

	var piece: MeshInstance3D = null
	match _kind:
		KIND_RAMP:
			piece = _make_ramp(base_pos, yaw_basis)
		KIND_CONE:
			piece = _make_cone(base_pos, yaw_basis)
		_:
			piece = _make_wall(base_pos, yaw_basis)
	if piece == null:
		return false

	_pieces_root.add_child(piece)
	_pieces.append(piece)
	edits_changed.emit(_pieces.size())
	return true


# Removes the most recently placed piece. Returns true when a piece was removed.
func undo_last() -> bool:
	_prune()
	if _pieces.is_empty():
		return false
	var piece: MeshInstance3D = _pieces.pop_back()
	if piece != null and is_instance_valid(piece):
		piece.queue_free()
	edits_changed.emit(_pieces.size())
	return true


# Removes every placed piece.
func reset_edits() -> void:
	_prune()
	for piece in _pieces:
		if piece != null and is_instance_valid(piece):
			piece.queue_free()
	_pieces.clear()
	edits_changed.emit(0)


func get_edit_count() -> int:
	_prune()
	return _pieces.size()


# ---- internals -----------------------------------------------------------------------------

func _ensure_setup() -> void:
	if _pieces_root == null or not is_instance_valid(_pieces_root):
		_pieces_root = Node3D.new()
		_pieces_root.name = "Pieces"
		add_child(_pieces_root)
	if _mat_wall == null:
		_mat_wall = OTLMapMaterials.surface(2, COL_WALL, 0.90, 0.0, PIECE_GRID_SCALE)
		_mat_ramp = OTLMapMaterials.surface(2, COL_RAMP, 0.90, 0.0, PIECE_GRID_SCALE)
		_mat_cone = OTLMapMaterials.surface(2, COL_CONE, 0.90, 0.0, PIECE_GRID_SCALE)


# Drops entries whose node was freed behind our back (keeps the count honest).
func _prune() -> void:
	var i: int = _pieces.size() - 1
	while i >= 0:
		if not is_instance_valid(_pieces[i]):
			_pieces.remove_at(i)
		i -= 1


# Aim point in world space: forward hit within max_distance, else 4 m ahead on the ground.
func _aim_point(cam: Camera3D, origin: Vector3, forward: Vector3, flat_forward: Vector3, max_distance: float) -> Vector3:
	var space: PhysicsDirectSpaceState3D = cam.get_world_3d().direct_space_state
	if space != null:
		var reach: float = maxf(max_distance, MIN_REACH)
		var query := PhysicsRayQueryParameters3D.create(origin, origin + forward * reach)
		query.collide_with_bodies = true
		query.collide_with_areas = false
		var hit: Dictionary = space.intersect_ray(query)
		if not hit.is_empty():
			var hit_pos: Vector3 = hit["position"]
			return hit_pos

	var ahead: Vector3 = origin + flat_forward * AIM_DISTANCE
	if space != null:
		var top: Vector3 = Vector3(ahead.x, origin.y + 0.25, ahead.z)
		var bottom: Vector3 = Vector3(ahead.x, origin.y - 8.0, ahead.z)
		var down_query := PhysicsRayQueryParameters3D.create(top, bottom)
		down_query.collide_with_bodies = true
		down_query.collide_with_areas = false
		var down_hit: Dictionary = space.intersect_ray(down_query)
		if not down_hit.is_empty():
			var down_pos: Vector3 = down_hit["position"]
			return down_pos
	return ahead


# ---- piece builders ------------------------------------------------------------------------

# Wall: 2.4 x 2.4 x 0.3 m, base on `base_pos`, wide face toward the player.
func _make_wall(base_pos: Vector3, yaw_basis: Basis) -> MeshInstance3D:
	_serial += 1
	var mi := MeshInstance3D.new()
	mi.name = "CoverWall_%d" % _serial
	var mesh := BoxMesh.new()
	mesh.size = WALL_SIZE
	mi.mesh = mesh
	mi.material_override = _mat_wall
	mi.transform = Transform3D(yaw_basis, base_pos + Vector3(0.0, WALL_SIZE.y * 0.5, 0.0))
	_add_box_collider(mi, WALL_SIZE)
	return mi


# Ramp: 2.4 x 0.45 x 2.4 m slab tilted RAMP_TILT about its local X axis. The tilt lifts
# the far (-Z) edge so the ramp climbs away from the player; `lift` puts the lowest
# corner on `base_pos.y`.
func _make_ramp(base_pos: Vector3, yaw_basis: Basis) -> MeshInstance3D:
	_serial += 1
	var mi := MeshInstance3D.new()
	mi.name = "CoverRamp_%d" % _serial
	var mesh := BoxMesh.new()
	mesh.size = RAMP_SIZE
	mi.mesh = mesh
	mi.material_override = _mat_ramp
	var tilt := Basis(Vector3.RIGHT, RAMP_TILT)
	var half_len: float = RAMP_SIZE.z * 0.5
	var half_thick: float = RAMP_SIZE.y * 0.5
	var lift: float = sin(RAMP_TILT) * half_len + cos(RAMP_TILT) * half_thick
	mi.transform = Transform3D(yaw_basis * tilt, base_pos + Vector3(0.0, lift, 0.0))
	_add_box_collider(mi, RAMP_SIZE)
	return mi


# Cone marker: pointed cylinder r 0.45 m, h 0.9 m, base on `base_pos`.
func _make_cone(base_pos: Vector3, yaw_basis: Basis) -> MeshInstance3D:
	_serial += 1
	var mi := MeshInstance3D.new()
	mi.name = "CoverCone_%d" % _serial
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.04
	mesh.bottom_radius = CONE_RADIUS
	mesh.height = CONE_HEIGHT
	mesh.radial_segments = 16
	mesh.rings = 2
	mi.mesh = mesh
	mi.material_override = _mat_cone
	mi.transform = Transform3D(yaw_basis, base_pos + Vector3(0.0, CONE_HEIGHT * 0.5, 0.0))
	var body := StaticBody3D.new()
	body.name = "Body"
	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	var cyl := CylinderShape3D.new()
	cyl.radius = CONE_RADIUS
	cyl.height = CONE_HEIGHT
	shape.shape = cyl
	body.add_child(shape)
	mi.add_child(body)
	return mi


# Adds a StaticBody3D("Body") -> CollisionShape3D("Shape") -> BoxShape3D child to `mi`.
func _add_box_collider(mi: MeshInstance3D, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.name = "Body"
	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	var box_shape := BoxShape3D.new()
	box_shape.size = size
	shape.shape = box_shape
	body.add_child(shape)
	mi.add_child(body)
