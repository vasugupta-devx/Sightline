class_name OTLMapVerticalArena
extends Node3D

# Open Tactical Lab — "vertical_arena" (multi-tier high-ground retake arena).
#
#   Footprint        : 29.2 x 29.6 m interior — x in [-14.6, 14.6], z in [-15, 14.6], walls 10 m
#   Spawn            : (0, 0, 6), ground tier, identity basis => looking toward -Z
#   Tiers (top faces):
#       Ground            y = 0.0   full floor; the central canyon x in [-9.8, 9.8] stays open
#                                   to the sky for its whole length (drill targets live here)
#       Mid balconies     y = 3.0   solid blocks x +-9.8..+-14.6, z -14.6..14.4 (4.8 m wide,
#                                   29 m long) with metal decks and rails on the canyon side
#       Top gantries      y = 6.0   slabs x +-9.8..+-14.6, z -14.6..+6.5 (0.45 m thick) on
#                                   four columns each, standing on the mid balconies
#   Connections (all ramps 2.4 m wide, collidable, 27 - 32 deg):
#       Ground -> Mid     x +-5.0 (y 0) -> x +-9.8 (y 3.0) at z = 11.8 (south end), run 4.8 m
#       Mid -> Top        z 12.4 (y 3.0) -> z 6.5 (y 6.0) at x = +-12.2, run 5.9 m, landing
#                         flush with the south edge of each gantry
#   Ground cover     : low blocks only (tops <= 0.65 m) in the canyon at z >= -1.0, leaving
#                      the drill target volume x +-9.5, y 0.7..7.0, z -14.5..-1.5 free
#   Detail layer     : MultiMeshInstance3D matte floor plates (1.6 m plates, 1.8 m pitch)
#
# Wiring:  var arena: Node3D = OTLMapLoader.load_map("vertical_arena"); add_child(arena)
#          (place the player with arena.get_spawn_transform(); Drill 15 spawns at (0, 0, 6))

const MAP_ID := "vertical_arena"

const HALF_X := 14.6
const Z_MIN := -15.0
const Z_MAX := 14.6
const WALL_HEIGHT := 10.0
const WALL_THICKNESS := 0.6
const SPAWN_POS := Vector3(0.0, 0.0, 6.0)

const MID_HEIGHT := 3.0
const MID_X_MIN := 9.8            # inner (canyon-facing) face of both balconies
const MID_X_MAX := 14.6           # outer face = side wall inner face
const BAL_Z_MIN := -14.6
const BAL_Z_MAX := 14.4
const MID_CX := 12.2              # centre x of balconies / gantries

const TOP_HEIGHT := 6.0
const TOP_SLAB_T := 0.45
const GANTRY_Z_MIN := -14.6
const GANTRY_Z_MAX := 6.5

# Ground -> mid ramps (climb along X at the south end).
const GR_Z := 11.8                # ramp centre z
const GR_BOTTOM_X := 5.0          # |x| of the ramp foot
const GR_WIDTH := 2.4
const GR_THICKNESS := 0.3

# Mid -> top ramps (climb along -Z from the rear of each balcony onto the gantry).
const MR_X := 12.2                # |x| centre of the ramp
const MR_BOTTOM_Z := 12.4         # ramp foot on the balcony top
const MR_WIDTH := 2.4
const MR_THICKNESS := 0.3

const COL_FLOOR := Color(0.20, 0.21, 0.235, 1.0)
const COL_WALL := Color(0.30, 0.31, 0.345, 1.0)
const COL_MID := Color(0.27, 0.285, 0.32, 1.0)
const COL_TOP := Color(0.24, 0.255, 0.29, 1.0)
const COL_TRIM := Color(0.11, 0.12, 0.145, 1.0)
const COL_METAL := Color(0.40, 0.42, 0.46, 1.0)
const COL_GRID := Color(0.115, 0.125, 0.15, 1.0)
const COL_SUBFLOOR := Color(0.04, 0.045, 0.055, 1.0)
const COL_AMBER := Color(1.0, 0.69, 0.125, 1.0)
const COL_CYAN := Color(0.22, 0.83, 0.95, 1.0)

const PLATE_SIZE := 1.6
const PLATE_HEIGHT := 0.012
const PLATE_PITCH := 1.8
const PLATE_TOP := 0.012
const PLATE_COLS := 16
const PLATE_ROWS := 16

var _built: bool = false
var _m_floor: ShaderMaterial = null
var _m_subfloor: ShaderMaterial = null
var _m_wall: ShaderMaterial = null
var _m_mid: ShaderMaterial = null
var _m_top: ShaderMaterial = null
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
	_m_mid = OTLMapMaterials.surface(0, COL_MID, 0.90, 0.0, 0.5)
	_m_top = OTLMapMaterials.surface(0, COL_TOP, 0.90, 0.0, 0.5)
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
	_build_balconies(b)
	_build_gantries(b)
	_build_ground_mid_ramps(b)
	_build_mid_top_ramps(b)
	_build_ground_cover(b)
	b.flush()
	_build_floor_detail()


# Floor, four perimeter walls, kick plates, trim bands, caps and tier glow strips.
func _build_shell(b: OTLMapMaterials.Batch) -> void:
	var span_x: float = HALF_X * 2.0                          # 29.2
	var depth: float = Z_MAX - Z_MIN                          # 29.6
	var z_mid: float = (Z_MAX + Z_MIN) * 0.5                  # -0.2
	var full_x: float = span_x + WALL_THICKNESS * 2.0         # 30.4
	var full_z: float = depth + WALL_THICKNESS * 2.0          # 30.8

	# Ground floor: top y = 0, spans x -15.2..15.2, z -15.6..15.2.
	b.add(Vector3(full_x, 0.5, full_z), Vector3(0.0, -0.25, z_mid), _m_subfloor, true, false)

	# North wall (z = -15, downrange) and south wall (z = +14.6, behind the spawn).
	b.add(Vector3(full_x, WALL_HEIGHT, WALL_THICKNESS), Vector3(0.0, WALL_HEIGHT * 0.5, Z_MIN - WALL_THICKNESS * 0.5), _m_wall, true)
	b.add(Vector3(full_x, WALL_HEIGHT, WALL_THICKNESS), Vector3(0.0, WALL_HEIGHT * 0.5, Z_MAX + WALL_THICKNESS * 0.5), _m_wall, true)
	b.add(Vector3(full_x + 0.3, 0.3, WALL_THICKNESS + 0.3), Vector3(0.0, WALL_HEIGHT + 0.15, Z_MIN - WALL_THICKNESS * 0.5), _m_trim, false, false)
	b.add(Vector3(full_x + 0.3, 0.3, WALL_THICKNESS + 0.3), Vector3(0.0, WALL_HEIGHT + 0.15, Z_MAX + WALL_THICKNESS * 0.5), _m_trim, false, false)

	# Side walls (x = +-14.6).
	for side in [-1.0, 1.0]:
		var sx: float = float(side)
		b.add(Vector3(WALL_THICKNESS, WALL_HEIGHT, full_z), Vector3(sx * (HALF_X + WALL_THICKNESS * 0.5), WALL_HEIGHT * 0.5, z_mid), _m_wall, true)
		b.add(Vector3(WALL_THICKNESS + 0.3, 0.3, full_z + 0.9), Vector3(sx * (HALF_X + WALL_THICKNESS * 0.5), WALL_HEIGHT + 0.15, z_mid), _m_trim, false, false)

	# Tier bands on the north wall (z = Z_MIN) and the rear wall (z = Z_MAX), plus glow strips.
	var span_in: float = span_x - 0.6
	b.add(Vector3(span_in, 0.35, 0.12), Vector3(0.0, MID_HEIGHT - 0.25, Z_MIN + 0.06), _m_trim, false, false)
	b.add(Vector3(span_in, 0.35, 0.12), Vector3(0.0, TOP_HEIGHT - 0.25, Z_MIN + 0.06), _m_trim, false, false)
	b.add(Vector3(span_in, 0.45, 0.10), Vector3(0.0, 0.225, Z_MIN + 0.05), _m_trim, false, false)
	b.add(Vector3(span_in, 0.35, 0.12), Vector3(0.0, MID_HEIGHT - 0.25, Z_MAX - 0.06), _m_trim, false, false)
	b.add(Vector3(span_in, 0.35, 0.12), Vector3(0.0, TOP_HEIGHT - 0.25, Z_MAX - 0.06), _m_trim, false, false)
	b.add(Vector3(span_in, 0.45, 0.10), Vector3(0.0, 0.225, Z_MAX - 0.05), _m_trim, false, false)

	# Emissive tier lines on the north wall: cyan at the mid tier, amber at the top tier.
	b.add(Vector3(span_x - 3.0, 0.16, 0.08), Vector3(0.0, MID_HEIGHT + 0.55, Z_MIN + 0.04), _m_cyan, false, false)
	b.add(Vector3(span_x - 3.0, 0.20, 0.08), Vector3(0.0, TOP_HEIGHT + 0.55, Z_MIN + 0.04), _m_amber_soft, false, false)


# Mid balconies: solid blocks x +-9.8..+-14.6, floor to y = 3.0, with metal decks and rails.
func _build_balconies(b: OTLMapMaterials.Batch) -> void:
	var width: float = MID_X_MAX - MID_X_MIN                 # 4.8
	var depth: float = BAL_Z_MAX - BAL_Z_MIN                 # 29.0
	var cz: float = (BAL_Z_MIN + BAL_Z_MAX) * 0.5            # -0.1
	var cx_abs: float = (MID_X_MIN + MID_X_MAX) * 0.5        # 12.2
	for side in [-1.0, 1.0]:
		var sx: float = float(side)
		# Solid block from the ground to the balcony top (y = 3.0).
		b.add(Vector3(width, MID_HEIGHT, depth), Vector3(sx * cx_abs, MID_HEIGHT * 0.5, cz), _m_mid, true)
		# Metal deck on top (1.5 cm proud), inset 0.15 m so ramp landings stay flush.
		b.add(Vector3(width - 0.3, 0.02, depth - 0.3), Vector3(sx * cx_abs, MID_HEIGHT + 0.005, cz), _m_metal, false, false)
		# Dark band at 1.5 m and an amber edge light on the canyon face.
		b.add(Vector3(width + 0.06, 0.35, depth + 0.06), Vector3(sx * cx_abs, 1.5, cz), _m_trim, false, false)
		b.add(Vector3(0.06, 0.14, depth - 4.0), Vector3(sx * (MID_X_MIN - 0.03), 2.55, cz), _m_amber_soft, false, false)
		# Cyan line on the balcony top along the canyon edge (reads as a safe-walk line).
		b.add(Vector3(0.10, 0.03, depth - 1.0), Vector3(sx * (MID_X_MIN + 0.35), MID_HEIGHT + 0.03, cz), _m_cyan, false, false)

		# Guard rail along the canyon edge, with a gap where the ground ramp lands
		# (ramp footprint z = GR_Z +- GR_WIDTH/2 = 10.6..13.0).
		var rail_x: float = sx * (MID_X_MIN + 0.09)
		_rail_x(b, rail_x, BAL_Z_MIN + 0.1, GR_Z - GR_WIDTH * 0.5 - 0.15, MID_HEIGHT, 0.16, 0.9)
		_rail_x(b, rail_x, GR_Z + GR_WIDTH * 0.5 + 0.15, BAL_Z_MAX - 0.1, MID_HEIGHT, 0.16, 0.9)

		# Amber pips flanking the ramp landing on the balcony edge.
		for dz in [-1.0, 1.0]:
			_rail_marker_x(b, rail_x, GR_Z + float(dz) * (GR_WIDTH * 0.5 + 0.42), MID_HEIGHT, 0.9)


# Top gantries: slabs x +-9.8..+-14.6, z -14.6..6.5, top y = 6.0, on four columns per side.
func _build_gantries(b: OTLMapMaterials.Batch) -> void:
	var width: float = MID_X_MAX - MID_X_MIN                 # 4.8
	var depth: float = GANTRY_Z_MAX - GANTRY_Z_MIN           # 21.1
	var cz: float = (GANTRY_Z_MIN + GANTRY_Z_MAX) * 0.5      # -4.05
	var slab_cy: float = TOP_HEIGHT - TOP_SLAB_T * 0.5       # 5.775
	var col_top: float = TOP_HEIGHT - TOP_SLAB_T             # 5.55 (gantry underside)
	var col_h: float = col_top - MID_HEIGHT                  # 2.55
	var col_x: float = MID_X_MIN + 0.55                      # 10.35 (column centre, 0.45 wide)
	for side in [-1.0, 1.0]:
		var sx: float = float(side)

		# Slab (top face y = 6.0).
		b.add(Vector3(width, TOP_SLAB_T, depth), Vector3(sx * MID_CX, slab_cy, cz), _m_top, true)
		# Metal deck on top (1.5 cm proud), inset from all edges so ramp landings stay flush.
		b.add(Vector3(width - 0.3, 0.02, depth - 0.3), Vector3(sx * MID_CX, TOP_HEIGHT + 0.005, cz), _m_metal, false, false)
		# Dark fascia band around the slab and an amber glow strip on the canyon face.
		b.add(Vector3(width + 0.08, 0.20, depth + 0.08), Vector3(sx * MID_CX, slab_cy, cz), _m_trim, false, false)
		b.add(Vector3(0.06, 0.12, depth - 2.0), Vector3(sx * (MID_X_MIN - 0.03), slab_cy, cz), _m_amber, false, false)
		# Cyan landing line across the gantry top where the mid -> top ramp arrives.
		b.add(Vector3(MR_WIDTH, 0.03, 0.14), Vector3(sx * MR_X, TOP_HEIGHT + 0.03, GANTRY_Z_MAX - 0.35), _m_cyan, false, false)

		# Four support columns standing on the mid balcony (y 3.0 .. 5.55).
		for k in range(4):
			var pz: float = -12.0 + 5.7333 * float(k)        # -12.0, -6.27, -0.53, +5.2
			b.add(Vector3(0.45, col_h, 0.45), Vector3(sx * col_x, MID_HEIGHT + col_h * 0.5, pz), _m_mid, true)
			b.add(Vector3(0.62, 0.18, 0.62), Vector3(sx * col_x, MID_HEIGHT + 0.09, pz), _m_trim, false, false)
			b.add(Vector3(0.62, 0.18, 0.62), Vector3(sx * col_x, col_top - 0.09, pz), _m_trim, false, false)

		# Guard rail along the canyon edge of the gantry.
		_rail_x(b, sx * (MID_X_MIN + 0.09), GANTRY_Z_MIN + 0.1, GANTRY_Z_MAX - 0.1, TOP_HEIGHT, 0.16, 0.9)
		# Guard rail along the south (open) end of the gantry, leaving the ramp landing open
		# (landing x = sx * MR_X +- MR_WIDTH / 2).
		var land_a: float = MR_X - MR_WIDTH * 0.5 - 0.15     # 10.45
		var land_b: float = MR_X + MR_WIDTH * 0.5 + 0.15     # 13.95
		var left0: float = minf(sx * (MID_X_MIN + 0.1), sx * land_a)
		var left1: float = maxf(sx * (MID_X_MIN + 0.1), sx * land_a)
		var right0: float = minf(sx * land_b, sx * (MID_X_MAX - 0.1))
		var right1: float = maxf(sx * land_b, sx * (MID_X_MAX - 0.1))
		_rail_z(b, GANTRY_Z_MAX - 0.09, left0, left1, TOP_HEIGHT, 0.16, 0.9)
		_rail_z(b, GANTRY_Z_MAX - 0.09, right0, right1, TOP_HEIGHT, 0.16, 0.9)


# Ground -> Mid ramps: 2.4 m wide, climbing along X from |x| = 5.0 (y 0) to |x| = 9.8 (y 3.0)
# at z = 11.8 (run 4.8 m, rise 3.0 m, ~32 deg).
func _build_ground_mid_ramps(b: OTLMapMaterials.Batch) -> void:
	for side in [-1.0, 1.0]:
		var sx: float = float(side)
		var bottom := Vector3(sx * GR_BOTTOM_X, 0.0, GR_Z)
		var top := Vector3(sx * MID_X_MIN, MID_HEIGHT, GR_Z)
		_add_ramp_slab(b, bottom, top, GR_WIDTH, GR_THICKNESS, _m_metal, true)
		for edge in [-1.0, 1.0]:
			var e: float = float(edge)
			b.add_xf(Vector3(0.16, 0.30, (top - bottom).length()), _ramp_side_transform(bottom, top, e * (GR_WIDTH * 0.5 + 0.08), 0.08, 0.30), _m_trim, false, false)
		# Cyan foot line on the floor just before the ramp foot.
		b.add(Vector3(0.14, 0.03, GR_WIDTH), Vector3(sx * (GR_BOTTOM_X - 0.22), PLATE_TOP + 0.015, GR_Z), _m_cyan, false, false)
		# Two visual support posts under the ramp.
		for frac in [0.35, 0.68]:
			var f: float = float(frac)
			var p: Vector3 = bottom.lerp(top, f)
			var h: float = p.y - 0.3
			if h > 0.15:
				b.add(Vector3(0.26, h, 0.26), Vector3(p.x, h * 0.5, p.z), _m_trim, false, false)


# Mid -> Top ramps: 2.4 m wide, climbing along -Z at x = +-12.2 from z = 12.4 (y 3.0) to
# z = 6.5 (y 6.0), landing flush with the south edge of each gantry (run 5.9 m, ~27 deg).
func _build_mid_top_ramps(b: OTLMapMaterials.Batch) -> void:
	for side in [-1.0, 1.0]:
		var sx: float = float(side)
		var bottom := Vector3(sx * MR_X, MID_HEIGHT, MR_BOTTOM_Z)
		var top := Vector3(sx * MR_X, TOP_HEIGHT, GANTRY_Z_MAX)
		_add_ramp_slab(b, bottom, top, MR_WIDTH, MR_THICKNESS, _m_metal, true)
		for edge in [-1.0, 1.0]:
			var e: float = float(edge)
			b.add_xf(Vector3(0.16, 0.30, (top - bottom).length()), _ramp_side_transform(bottom, top, e * (MR_WIDTH * 0.5 + 0.08), 0.08, 0.30), _m_trim, false, false)
		# Cyan foot line across the ramp foot on the balcony top.
		b.add(Vector3(MR_WIDTH, 0.03, 0.14), Vector3(sx * MR_X, MID_HEIGHT + 0.035, MR_BOTTOM_Z + 0.24), _m_cyan, false, false)
		# Visual support posts standing on the balcony under the ramp.
		for frac in [0.5, 0.8]:
			var f: float = float(frac)
			var p: Vector3 = bottom.lerp(top, f)
			var h: float = p.y - 0.3 - MID_HEIGHT
			if h > 0.15:
				b.add(Vector3(0.26, h, 0.26), Vector3(p.x, MID_HEIGHT + h * 0.5, p.z), _m_trim, false, false)


# Ground-tier cover: only low blocks (<= 0.65 m), all at z >= -1.0 so the drill target
# volume (z -14.5 .. -1.5) stays completely clear. Spawn paint, guides and tier line.
func _build_ground_cover(b: OTLMapMaterials.Batch) -> void:
	var y: float = PLATE_TOP + 0.015

	# Low cover blocks in the canyon, just south of the target volume.
	b.add(Vector3(2.2, 0.60, 1.0), Vector3(-3.8, 0.30, 1.4), _m_mid, true)
	b.add(Vector3(2.26, 0.08, 1.06), Vector3(-3.8, 0.64, 1.4), _m_trim, false, false)
	b.add(Vector3(2.2, 0.60, 1.0), Vector3(3.8, 0.30, 1.4), _m_mid, true)
	b.add(Vector3(2.26, 0.08, 1.06), Vector3(3.8, 0.64, 1.4), _m_trim, false, false)
	b.add(Vector3(2.8, 0.65, 0.9), Vector3(0.0, 0.325, -0.5), _m_metal, true)
	b.add(Vector3(2.86, 0.08, 0.96), Vector3(0.0, 0.69, -0.5), _m_trim, false, false)

	# Spawn frame: 2.0 m cyan square around SPAWN_POS (0, 0, 6).
	var sz: float = SPAWN_POS.z
	b.add(Vector3(2.0, 0.03, 0.08), Vector3(0.0, y, sz + 1.0), _m_cyan, false, false)
	b.add(Vector3(2.0, 0.03, 0.08), Vector3(0.0, y, sz - 1.0), _m_cyan, false, false)
	b.add(Vector3(0.08, 0.03, 2.0), Vector3(-1.0, y, sz), _m_cyan, false, false)
	b.add(Vector3(0.08, 0.03, 2.0), Vector3(1.0, y, sz), _m_cyan, false, false)

	# Centre guide from the spawn frame toward the low centre cover.
	b.add(Vector3(0.10, 0.03, 4.6), Vector3(0.0, y, 3.1), _m_cyan, false, false)

	# Amber tier line on the floor marking the start of the target canyon (z = -1.6).
	b.add(Vector3(2.4 * MID_X_MIN - 0.6, 0.03, 0.12), Vector3(0.0, y, -1.6), _m_amber_soft, false, false)


# MultiMeshInstance3D floor-plate detail layer: 1.6 m matte-grid plates on a 1.8 m pitch on the
# ground tier; plates under the solid balconies are skipped.
func _build_floor_detail() -> void:
	var transforms: Array[Transform3D] = []
	var y: float = PLATE_HEIGHT * 0.5
	# Columns: x = -13.5 + 1.8 * c (c = 0..15 -> -13.5 .. 13.5).
	# Rows:    z = -13.6 + 1.8 * r (r = 0..15 -> -13.6 .. 13.4).
	for c in range(PLATE_COLS):
		var x: float = -13.5 + PLATE_PITCH * float(c)
		for r in range(PLATE_ROWS):
			var z: float = -13.6 + PLATE_PITCH * float(r)
			# Plates inside the solid mid balconies (|x| above 9.3 | 9.8 - plate margin).
			if absf(x) > MID_X_MIN - 0.5:
				continue
			transforms.append(Transform3D(Basis.IDENTITY, Vector3(x, y, z)))

	var plate_mesh := BoxMesh.new()
	plate_mesh.size = Vector3(PLATE_SIZE, PLATE_HEIGHT, PLATE_SIZE)
	OTLMapMaterials.multimesh(self, plate_mesh, _m_grid, transforms, "FloorPlateLayer", false)


# ---- guard rail helpers -------------------------------------------------------------------

# Rail running along Z at a fixed x, height `h` above `base_y`, centred between z0 and z1.
func _rail_x(b: OTLMapMaterials.Batch, x: float, z0: float, z1: float, base_y: float, thickness: float, h: float) -> void:
	var length: float = absf(z1 - z0)
	if length < 0.05:
		return
	var cz: float = (z0 + z1) * 0.5
	b.add(Vector3(thickness, h, length), Vector3(x, base_y + h * 0.5, cz), _m_trim, false, false)
	b.add(Vector3(thickness + 0.06, 0.05, length), Vector3(x, base_y + h + 0.025, cz), _m_amber_soft, false, false)


# Rail running along X at a fixed z, centred between x0 and x1.
func _rail_z(b: OTLMapMaterials.Batch, z: float, x0: float, x1: float, base_y: float, thickness: float, h: float) -> void:
	var length: float = absf(x1 - x0)
	if length < 0.05:
		return
	var cx: float = (x0 + x1) * 0.5
	b.add(Vector3(length, h, thickness), Vector3(cx, base_y + h * 0.5, z), _m_trim, false, false)
	b.add(Vector3(length, 0.05, thickness + 0.06), Vector3(cx, base_y + h + 0.025, z), _m_amber_soft, false, false)


# Small amber newel post at the end of a rail run starting at `base_y`.
func _rail_marker_x(b: OTLMapMaterials.Batch, x: float, z: float, base_y: float, h: float) -> void:
	b.add(Vector3(0.16, h + 0.12, 0.16), Vector3(x, base_y + (h + 0.12) * 0.5, z), _m_trim, false, false)
	b.add(Vector3(0.20, 0.07, 0.20), Vector3(x, base_y + h + 0.155, z), _m_amber_soft, false, false)


# ---- ramp helpers -------------------------------------------------------------------------

# Transform for a slab of `thickness` whose TOP face runs from `bottom` to `top`.
func _ramp_transform(bottom: Vector3, top: Vector3, thickness: float) -> Transform3D:
	var up_vec: Vector3 = top - bottom
	var length: float = up_vec.length()
	var up_dir: Vector3 = up_vec / length if length > 0.0001 else Vector3(0.0, 1.0, 0.0)
	var z_axis: Vector3 = -up_dir
	var x_axis: Vector3 = Vector3.UP.cross(z_axis)
	if x_axis.length() < 0.0001:
		x_axis = Vector3.RIGHT
	x_axis = x_axis.normalized()
	var y_axis: Vector3 = z_axis.cross(x_axis).normalized()
	var basis := Basis(x_axis, y_axis, z_axis)
	var mid: Vector3 = (bottom + top) * 0.5
	var origin: Vector3 = mid - y_axis * (thickness * 0.5)
	return Transform3D(basis, origin)


func _ramp_side_transform(bottom: Vector3, top: Vector3, lateral: float, lift: float, thickness: float) -> Transform3D:
	var t: Transform3D = _ramp_transform(bottom, top, thickness)
	var origin: Vector3 = t.origin + t.basis.x * lateral + t.basis.y * lift
	return Transform3D(t.basis, origin)


func _add_ramp_slab(b: OTLMapMaterials.Batch, bottom: Vector3, top: Vector3, width: float, thickness: float, mat: Material, collide: bool) -> void:
	var delta: Vector3 = top - bottom
	var length: float = delta.length()
	b.add_xf(Vector3(width, thickness, length), _ramp_transform(bottom, top, thickness), mat, collide)
