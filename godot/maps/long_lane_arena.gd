class_name OTLMapLongLaneArena
extends Node3D

# Open Tactical Lab — "long_lane_arena" (flagship arena for Drill #21 Long-Range Tap & Reset).
#
#   Lane interior      : 16 m wide (inner wall faces at x = -8 / +8), walls 7 m tall
#   Length             : rear wall inner face z = +8, backstop wall inner face z = -72
#   Sightline          : unobstructed from spawn (0, 0, 0) to z = -72 (max ~72 m)
#   Distance markers   : emissive cross-lane strips + wall plaques at z = -10, -20 ... -60, each
#                        with a pip group (band index i => i squares per side) for range reading
#   Cover              : two low cover blocks near spawn (z ~ -3.4 / -4.0, tops 1.28 m / 0.90 m
#                        so they sit below the 1.4-2.2 m target band); pilasters at the wall
#                        midpoints every 10 m, nothing else inside the lane
#   Targets            : expected around y 1.4 - 2.2, x in [-7, +7] (LongRangeTapReset uses up
#                        to +-7.0 m plus radius, so the wall faces sit at +-8.0); guide lines
#                        at x = +-7.0
#   Detail layer       : MultiMeshInstance3D floor tiles (1.4 m plates on a 1.5 m pitch)
#   Spawn              : (0, 0, 0), identity basis => looking toward -Z
#
# Wiring:  var arena: Node3D = OTLMapLoader.load_map("long_lane_arena"); add_child(arena)

const MAP_ID := "long_lane_arena"

const LANE_HALF_WIDTH := 8.0
const WALL_HEIGHT := 7.0
const WALL_THICKNESS := 0.6
const BACKSTOP_Z := -72.0
const FRONT_Z := 8.0
const MARKER_STEP := 10.0
const MARKER_COUNT := 6
const GUIDE_HALF_SPAN := 7.0
const SPAWN_POS := Vector3(0.0, 0.0, 0.0)

const COL_FLOOR := Color(0.20, 0.21, 0.235, 1.0)
const COL_WALL := Color(0.29, 0.30, 0.335, 1.0)
const COL_TRIM := Color(0.11, 0.12, 0.145, 1.0)
const COL_METAL := Color(0.40, 0.42, 0.46, 1.0)
const COL_GRID := Color(0.115, 0.125, 0.15, 1.0)
const COL_SUBFLOOR := Color(0.04, 0.045, 0.055, 1.0)
const COL_AMBER := Color(1.0, 0.69, 0.125, 1.0)
const COL_CYAN := Color(0.22, 0.83, 0.95, 1.0)

const TILE_SIZE := 1.4
const TILE_HEIGHT := 0.012
const TILE_PITCH := 1.5
const TILE_TOP := 0.012

var _built: bool = false
var _m_floor: ShaderMaterial = null
var _m_subfloor: ShaderMaterial = null
var _m_wall: ShaderMaterial = null
var _m_trim: ShaderMaterial = null
var _m_metal: ShaderMaterial = null
var _m_grid: ShaderMaterial = null
var _m_amber: ShaderMaterial = null
var _m_amber_soft: ShaderMaterial = null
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
	_m_metal = OTLMapMaterials.surface(1, COL_METAL, 0.36, 0.85, 0.5)
	_m_grid = OTLMapMaterials.surface(2, COL_GRID, 0.93, 0.0, 2.0)
	_m_amber = OTLMapMaterials.lane(COL_AMBER, 2.0)
	_m_amber_soft = OTLMapMaterials.lane(COL_AMBER, 1.35)
	_m_cyan = OTLMapMaterials.lane(COL_CYAN, 1.5)


func _build() -> void:
	if _built:
		return
	_built = true
	_make_materials()

	var b: OTLMapMaterials.Batch = OTLMapMaterials.begin_batch(self)
	_build_shell(b)
	_build_walls(b)
	_build_pilasters(b)
	_build_cover(b)
	_build_markers(b)
	b.flush()
	_build_floor_detail()


# Floor, rear wall and backstop.
func _build_shell(b: OTLMapMaterials.Batch) -> void:
	# Floor: top surface at y = 0, spans z = -73.4 .. +8.6, x = -9.0 .. +9.0.
	b.add(Vector3(18.0, 0.5, 82.0), Vector3(0.0, -0.25, -32.4), _m_subfloor, true, false)

	# Rear wall behind the spawn.
	b.add(Vector3(18.0, WALL_HEIGHT, WALL_THICKNESS), Vector3(0.0, WALL_HEIGHT * 0.5, FRONT_Z + WALL_THICKNESS * 0.5), _m_wall, true)

	# Backstop wall at z = -72 (inner face), 8 m tall so it reads over the side walls.
	var back_z: float = BACKSTOP_Z - WALL_THICKNESS * 0.5
	b.add(Vector3(18.0, 8.0, WALL_THICKNESS), Vector3(0.0, 4.0, back_z), _m_wall, true)
	# Backstop trim: lower dark panel, top cap, emissive range strip.
	b.add(Vector3(16.0, 2.2, 0.12), Vector3(0.0, 1.1, BACKSTOP_Z + 0.06), _m_trim, false, false)
	b.add(Vector3(18.0, 0.35, 0.9), Vector3(0.0, 8.17, back_z), _m_trim, false, false)
	b.add(Vector3(12.8, 0.16, 0.06), Vector3(0.0, 3.4, BACKSTOP_Z + 0.03), _m_amber_soft, false, false)
	# Two brushed-metal buttress ribs on the backstop for scale reading at 70 m.
	for sx in [-4.2, 4.2]:
		b.add(Vector3(0.5, 7.6, 0.35), Vector3(float(sx), 3.8, BACKSTOP_Z + 0.17), _m_metal, false)


# Side walls, kick plates and upper trim bands.
func _build_walls(b: OTLMapMaterials.Batch) -> void:
	var length: float = FRONT_Z - BACKSTOP_Z + WALL_THICKNESS  # 80.6
	var z_mid: float = (FRONT_Z + BACKSTOP_Z) * 0.5              # -32
	var x_wall: float = LANE_HALF_WIDTH + WALL_THICKNESS * 0.5   # 7.3
	for side in [-1.0, 1.0]:
		var sx: float = float(side)
		b.add(Vector3(WALL_THICKNESS, WALL_HEIGHT, length), Vector3(sx * x_wall, WALL_HEIGHT * 0.5, z_mid), _m_wall, true)
		# Kick plate hugging the inner face (bottom 0.5 m).
		b.add(Vector3(0.10, 0.5, length - 0.6), Vector3(sx * (LANE_HALF_WIDTH - 0.05), 0.25, z_mid), _m_trim, false, false)
		# Upper trim band at 5.6 m.
		b.add(Vector3(0.12, 0.5, length - 0.6), Vector3(sx * (LANE_HALF_WIDTH - 0.06), 5.6, z_mid), _m_trim, false, false)
		# Wall cap (outside top edge, hides the seam with the sky).
		b.add(Vector3(WALL_THICKNESS + 0.3, 0.25, length), Vector3(sx * x_wall, WALL_HEIGHT + 0.125, z_mid), _m_trim, false, false)


# Pilasters at wall midpoints z = -5, -15 ... -65 on both sides (0.30 m proud of the wall).
func _build_pilasters(b: OTLMapMaterials.Batch) -> void:
	for k in range(7):
		var z: float = -5.0 - 10.0 * float(k)
		for side in [-1.0, 1.0]:
			var sx: float = float(side)
			# 0.30 m deep so the inner face sits at |x| = 7.7 and never clips sweeping targets.
			var px: float = sx * (LANE_HALF_WIDTH - 0.15)
			b.add(Vector3(0.30, 5.4, 0.6), Vector3(px, 2.7, z), _m_wall, true)
			b.add(Vector3(0.40, 0.22, 0.72), Vector3(px, 5.5, z), _m_trim, false, false)


# Two low cover blocks near the spawn.
func _build_cover(b: OTLMapMaterials.Batch) -> void:
	# Right-hand brushed-metal crate with a dark lid.
	b.add(Vector3(1.8, 1.2, 1.2), Vector3(2.5, 0.6, -3.4), _m_metal, true)
	b.add(Vector3(1.9, 0.08, 1.3), Vector3(2.5, 1.24, -3.4), _m_trim, false, false)
	# Left-hand concrete barrier block with a trim stripe.
	b.add(Vector3(2.4, 0.9, 0.9), Vector3(-2.6, 0.45, -4.0), _m_wall, true)
	b.add(Vector3(2.42, 0.14, 0.92), Vector3(-2.6, 0.74, -4.0), _m_trim, false, false)


# Emissive distance markers every 10 m with pip groups, lane guide lines, centre dashes and start line.
func _build_markers(b: OTLMapMaterials.Batch) -> void:
	var y_strip: float = TILE_TOP + 0.015

	# Distance markers: cross-lane floor strips + wall plaques + pip group (i + 1 squares per side).
	for i in range(MARKER_COUNT):
		var z: float = -MARKER_STEP * float(i + 1)  # -10 .. -60
		b.add(Vector3(13.4, 0.03, 0.20), Vector3(0.0, y_strip, z), _m_amber, false, false)
		for side in [-1.0, 1.0]:
			var sx: float = float(side)
			b.add(Vector3(0.06, 0.42, 0.9), Vector3(sx * (LANE_HALF_WIDTH - 0.03), 3.2, z), _m_amber_soft, false, false)
			for p in range(i + 1):
				var pz: float = z - 0.50 - 0.36 * float(p)
				b.add(Vector3(0.36, 0.03, 0.24), Vector3(sx * 6.35, y_strip, pz), _m_cyan, false, false)

	# Continuous cyan guide lines at x = +-7.0, z = +3 .. -69.
	b.add(Vector3(0.09, 0.03, 72.0), Vector3(-GUIDE_HALF_SPAN, y_strip, -33.0), _m_cyan, false, false)
	b.add(Vector3(0.09, 0.03, 72.0), Vector3(GUIDE_HALF_SPAN, y_strip, -33.0), _m_cyan, false, false)

	# Centre dashes: 1.5 m long, 2.6 m pitch, z = +1.0 .. -69.0.
	for k in range(28):
		var z: float = 1.0 - 2.6 * float(k)
		b.add(Vector3(0.14, 0.03, 1.5), Vector3(0.0, y_strip, z), _m_amber_soft, false, false)

	# Start line just in front of the spawn point.
	b.add(Vector3(13.4, 0.03, 0.14), Vector3(0.0, y_strip, 0.6), _m_cyan, false, false)


# MultiMeshInstance3D floor-tile detail layer: 1.4 m matte-grid plates on a 1.5 m pitch.
func _build_floor_detail() -> void:
	var transforms: Array[Transform3D] = []
	var y: float = TILE_HEIGHT * 0.5
	# 11 columns: x = -7.5 .. +7.5
	for c in range(11):
		var x: float = -7.5 + TILE_PITCH * float(c)
		# 51 rows: z = +6.5 .. -68.5
		for r in range(51):
			var z: float = 6.5 - TILE_PITCH * float(r)
			transforms.append(Transform3D(Basis.IDENTITY, Vector3(x, y, z)))

	var tile_mesh := BoxMesh.new()
	tile_mesh.size = Vector3(TILE_SIZE, TILE_HEIGHT, TILE_SIZE)
	OTLMapMaterials.multimesh(self, tile_mesh, _m_grid, transforms, "FloorTileLayer", false)
