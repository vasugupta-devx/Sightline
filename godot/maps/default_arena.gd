class_name OTLMapDefaultArena
extends Node3D

# Open Tactical Lab — built-in flat fallback arena.
#
# Used by OTLMapLoader when a map id is not one of the four shipped arenas (for example a
# malformed drill file). It keeps the same contract as the real arenas so main.gd can treat
# the returned node identically: `_ready()` builds the geometry and `get_spawn_transform()`
# returns a valid spawn.
#
#   Footprint : 24 x 16 m interior — x in [-12, 12], z in [-13, 3], walls 4.0 m tall
#   Spawn     : (0, 0, 0) looking toward -Z
#   Extras    : one MultiMeshInstance3D floor-plate detail layer, range markers on the floor

const MAP_ID := "default"

const HALF_X := 12.0
const Z_MIN := -13.0
const Z_MAX := 3.0
const WALL_HEIGHT := 4.0
const WALL_THICKNESS := 0.6
const SPAWN_POS := Vector3(0.0, 0.0, 0.0)

const COL_FLOOR := Color(0.20, 0.21, 0.235, 1.0)
const COL_WALL := Color(0.29, 0.30, 0.335, 1.0)
const COL_TRIM := Color(0.11, 0.12, 0.145, 1.0)
const COL_GRID := Color(0.115, 0.125, 0.15, 1.0)
const COL_SUBFLOOR := Color(0.04, 0.045, 0.055, 1.0)
const COL_AMBER := Color(1.0, 0.69, 0.125, 1.0)
const COL_CYAN := Color(0.22, 0.83, 0.95, 1.0)

const PLATE_SIZE := 1.4
const PLATE_HEIGHT := 0.012
const PLATE_PITCH := 1.5
const PLATE_TOP := 0.012

var _built: bool = false
var _m_floor: ShaderMaterial = null
var _m_subfloor: ShaderMaterial = null
var _m_wall: ShaderMaterial = null
var _m_trim: ShaderMaterial = null
var _m_grid: ShaderMaterial = null
var _m_amber: ShaderMaterial = null
var _m_cyan: ShaderMaterial = null


func _ready() -> void:
	_build()


func get_spawn_transform() -> Transform3D:
	return Transform3D(Basis.IDENTITY, SPAWN_POS)


func get_map_id() -> String:
	return MAP_ID


func _make_materials() -> void:
	_m_floor = OTLMapMaterials.surface(0, COL_FLOOR, 0.88, 0.0, 0.8)
	_m_subfloor = OTLMapMaterials.surface(0, COL_SUBFLOOR, 0.92, 0.0, 1.0)
	_m_wall = OTLMapMaterials.surface(0, COL_WALL, 0.90, 0.0, 0.5)
	_m_trim = OTLMapMaterials.surface(3, COL_TRIM, 0.45, 0.35, 1.0)
	_m_grid = OTLMapMaterials.surface(2, COL_GRID, 0.93, 0.0, 2.0)
	_m_amber = OTLMapMaterials.lane(COL_AMBER, 1.8)
	_m_cyan = OTLMapMaterials.lane(COL_CYAN, 1.5)


func _build() -> void:
	if _built:
		return
	_built = true
	_make_materials()

	var span_x: float = 2.0 * HALF_X            # 24
	var depth: float = Z_MAX - Z_MIN            # 16
	var z_mid: float = (Z_MAX + Z_MIN) * 0.5    # -5

	var b: OTLMapMaterials.Batch = OTLMapMaterials.begin_batch(self)

	# Floor: top y = 0, spans x -12.6..12.6, z -13.6..3.6.
	b.add(Vector3(span_x + WALL_THICKNESS * 2.0, 0.5, depth + WALL_THICKNESS * 2.0), Vector3(0.0, -0.25, z_mid), _m_subfloor, true, false)

	# Perimeter walls.
	b.add(Vector3(span_x + WALL_THICKNESS * 2.0, WALL_HEIGHT, WALL_THICKNESS), Vector3(0.0, WALL_HEIGHT * 0.5, Z_MIN - WALL_THICKNESS * 0.5), _m_wall, true)
	b.add(Vector3(span_x + WALL_THICKNESS * 2.0, WALL_HEIGHT, WALL_THICKNESS), Vector3(0.0, WALL_HEIGHT * 0.5, Z_MAX + WALL_THICKNESS * 0.5), _m_wall, true)
	for side in [-1.0, 1.0]:
		var sx: float = float(side)
		b.add(Vector3(WALL_THICKNESS, WALL_HEIGHT, depth), Vector3(sx * (HALF_X + WALL_THICKNESS * 0.5), WALL_HEIGHT * 0.5, z_mid), _m_wall, true)
		b.add(Vector3(0.10, 0.45, depth), Vector3(sx * (HALF_X - 0.05), 0.225, z_mid), _m_trim, false, false)
		b.add(Vector3(WALL_THICKNESS + 0.3, 0.22, depth + 0.9), Vector3(sx * (HALF_X + WALL_THICKNESS * 0.5), WALL_HEIGHT + 0.11, z_mid), _m_trim, false, false)
	for sz in [-1.0, 1.0]:
		var s: float = float(sz)
		var ez: float = Z_MIN if s < 0.0 else Z_MAX
		b.add(Vector3(span_x, 0.45, 0.10), Vector3(0.0, 0.225, ez - s * 0.05), _m_trim, false, false)
		b.add(Vector3(span_x + 0.9, 0.22, WALL_THICKNESS + 0.3), Vector3(0.0, WALL_HEIGHT + 0.11, ez + s * WALL_THICKNESS * 0.5), _m_trim, false, false)

	# Range markers every 4 m on the floor + a cyan start line in front of the spawn.
	var y: float = PLATE_TOP + 0.015
	for i in range(1, 4):
		var z: float = -4.0 * float(i)
		b.add(Vector3(span_x - 2.0, 0.03, 0.16), Vector3(0.0, y, z), _m_amber, false, false)
	b.add(Vector3(4.0, 0.03, 0.12), Vector3(0.0, y, 0.7), _m_cyan, false, false)
	b.add(Vector3(0.10, 0.03, 10.0), Vector3(0.0, y + 0.004, -5.0), _m_cyan, false, false)
	b.flush()

	# MultiMeshInstance3D floor-plate detail layer (1.4 m plates on a 1.5 m pitch).
	var transforms: Array[Transform3D] = []
	for c in range(15):
		var x: float = -10.5 + PLATE_PITCH * float(c)   # -10.5 .. 10.5
		for r in range(10):
			var z: float = -11.25 + PLATE_PITCH * float(r)  # -11.25 .. 2.25
			transforms.append(Transform3D(Basis.IDENTITY, Vector3(x, PLATE_HEIGHT * 0.5, z)))
	var plate_mesh := BoxMesh.new()
	plate_mesh.size = Vector3(PLATE_SIZE, PLATE_HEIGHT, PLATE_SIZE)
	OTLMapMaterials.multimesh(self, plate_mesh, _m_grid, transforms, "FloorPlateLayer", false)
