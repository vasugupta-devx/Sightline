class_name OTLMapTacSiteA
extends Node3D

# Open Tactical Lab — "tac_site_a" (bombsite-entry greybox).
#
#   Footprint          : 24 x 26.5 m interior — x in [-12, 12], z in [-17.5, +9], walls 6 m
#                        tall (2.7 m from spawn to the front wall, 26.5 m front-to-back)
#   Spawn              : (0, 0, 0) looking toward -Z (into the site)
#   Layout             : entry area around spawn (z +9 .. -6.5) -> open bombsite floor
#                        (z -7.0 .. -17.5). The whole bombsite volume is kept completely clear
#                        of solids so every drill target (x up to +-11.2, y 0.2..3.6, z down
#                        to -16.8) stays visible from the whole player area.
#   Heaven             : SW corner behind the spawn — platform top y = 3.2 m, x in
#                        [-12, -7.4], z in [3.2, 9.0], with a 2.4 m wide ramp (x -9.8..-7.4)
#                        climbing from the floor at z = -1.4 to the platform edge at z = 3.2
#                        (~34.8 deg) and slim non-colliding hand rails on its open edges.
#   Corners / cubbies  : four stub walls proud of the side walls (x +-9.5..+-12.0, 2.8 m tall)
#                        at z -7.2..-6.6 and z -2.5..-1.9, creating two side alcoves per side.
#                        They sit outside the spawn->target fan (|x| / |z| >= 1.32) so they
#                        never shadow the bombsite from the spawn point.
#   Site marker        : amber perimeter square (7.0 x 5.8 m) + centre cross centred at
#                        (0, 0, -11.5)
#   Detail layer       : MultiMeshInstance3D matte floor plates (1.25 m pitch, 1.15 m plates)
#
# Sightlines: longest clear line inside the arena is the 26.5 m front-to-back axis; from the
# spawn point to the front wall it is 17.5 m.
#
# Drill 20 note: the "LongTap" mini-round of 20_cold_start_diagnostic_gauntlet places targets
# at z -32..-46 (its bounds go to z = -48). This arena is the compact 24 x 16-ish bombsite the
# design brief asks for, so those targets sit behind the front wall; see maps/README.md.
#
# Wiring:  var arena: Node3D = OTLMapLoader.load_map("tac_site_a"); add_child(arena)

const MAP_ID := "tac_site_a"

const HALF_X := 12.0
const FRONT_Z := -17.5          # inner face of the front (downrange) wall
const BACK_Z := 9.0             # inner face of the rear wall behind the spawn
const WALL_HEIGHT := 6.0
const WALL_THICKNESS := 0.6
const HEAVEN_HEIGHT := 3.2
const HEAVEN_THICKNESS := 0.4
const SPAWN_POS := Vector3(0.0, 0.0, 0.0)
const SITE_CENTER := Vector3(0.0, 0.0, -11.5)
const SITE_HALF_X := 3.5
const SITE_HALF_Z := 2.9

# "Heaven" platform extents (x -12 .. -7.4, z 3.2 .. 9.0, top at y = 3.2).
const HEAVEN_X_MIN := -12.0
const HEAVEN_X_MAX := -7.4
const HEAVEN_Z_MIN := 3.2
const HEAVEN_Z_MAX := 9.0
# Ramp: 2.4 m wide, floor at z = -1.4 rising to 3.2 m at the platform edge z = 3.2.
const RAMP_WIDTH := 2.4
const RAMP_CENTER_X := -8.6
const RAMP_BOTTOM_Z := -1.4
const RAMP_THICKNESS := 0.3

# Side stub walls (cubbies). Inner faces at x = +-STUB_INNER_X, z bands below.
const STUB_INNER_X := 9.5
const STUB_HEIGHT := 2.8
const STUB_Z_FAR_MIN := -7.2    # deeper pair (towards the site)
const STUB_Z_FAR_MAX := -6.6
const STUB_Z_NEAR_MIN := -2.5   # nearer pair (towards the spawn)
const STUB_Z_NEAR_MAX := -1.9

const COL_FLOOR := Color(0.21, 0.22, 0.245, 1.0)
const COL_WALL := Color(0.30, 0.31, 0.345, 1.0)
const COL_TRIM := Color(0.11, 0.12, 0.145, 1.0)
const COL_METAL := Color(0.40, 0.42, 0.46, 1.0)
const COL_GRID := Color(0.115, 0.125, 0.15, 1.0)
const COL_SUBFLOOR := Color(0.04, 0.045, 0.055, 1.0)
const COL_AMBER := Color(1.0, 0.69, 0.125, 1.0)
const COL_CYAN := Color(0.22, 0.83, 0.95, 1.0)

const PLATE_SIZE := 1.15
const PLATE_HEIGHT := 0.012
const PLATE_PITCH := 1.25
const PLATE_TOP := 0.012
const PLATE_COLS := 19
const PLATE_ROWS := 21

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


func get_site_center() -> Vector3:
	return SITE_CENTER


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
	_build_stubs(b)
	_build_heaven(b)
	_build_site_marker(b)
	b.flush()
	_build_floor_detail()


# Floor, front wall and rear wall.
func _build_shell(b: OTLMapMaterials.Batch) -> void:
	var span_z: float = BACK_Z - FRONT_Z + WALL_THICKNESS * 2.0   # 27.7
	var z_mid: float = (BACK_Z + FRONT_Z) * 0.5                   # -4.25
	var full_x: float = HALF_X * 2.0 + WALL_THICKNESS * 2.0       # 25.2

	# Floor: top surface at y = 0, spans x = -12.6..12.6, z = -18.1..9.6.
	b.add(Vector3(full_x, 0.5, span_z), Vector3(0.0, -0.25, z_mid), _m_subfloor, true, false)

	# Front wall (inner face at FRONT_Z) and rear wall (inner face at BACK_Z).
	b.add(Vector3(full_x, WALL_HEIGHT, WALL_THICKNESS), Vector3(0.0, WALL_HEIGHT * 0.5, FRONT_Z - WALL_THICKNESS * 0.5), _m_wall, true)
	b.add(Vector3(full_x, WALL_HEIGHT, WALL_THICKNESS), Vector3(0.0, WALL_HEIGHT * 0.5, BACK_Z + WALL_THICKNESS * 0.5), _m_wall, true)


# Side walls, kick plates, upper trim bands and wall caps.
func _build_walls(b: OTLMapMaterials.Batch) -> void:
	var depth: float = BACK_Z - FRONT_Z + WALL_THICKNESS * 2.0   # 27.7
	var z_mid: float = (BACK_Z + FRONT_Z) * 0.5                   # -4.25
	var full_x: float = HALF_X * 2.0 + WALL_THICKNESS * 2.0       # 25.2
	var inner_depth: float = BACK_Z - FRONT_Z                     # 26.5
	var x_wall: float = HALF_X + WALL_THICKNESS * 0.5             # 12.3

	for side in [-1.0, 1.0]:
		var sx: float = float(side)
		b.add(Vector3(WALL_THICKNESS, WALL_HEIGHT, depth), Vector3(sx * x_wall, WALL_HEIGHT * 0.5, z_mid), _m_wall, true)
		# Kick plate hugging the inner face (bottom 0.5 m).
		b.add(Vector3(0.08, 0.5, inner_depth - 0.4), Vector3(sx * (HALF_X - 0.04), 0.25, z_mid), _m_trim, false, false)
		# Upper trim band at 4.9 m.
		b.add(Vector3(0.10, 0.4, inner_depth - 0.4), Vector3(sx * (HALF_X - 0.05), 4.9, z_mid), _m_trim, false, false)
		# Wall cap hiding the top seam against the sky.
		b.add(Vector3(WALL_THICKNESS + 0.3, 0.25, depth + 0.3), Vector3(sx * x_wall, WALL_HEIGHT + 0.125, z_mid), _m_trim, false, false)

	# Front / rear kick plates, bands and caps.
	var band_len: float = full_x - WALL_THICKNESS * 2.0 - 0.4   # 24.2
	b.add(Vector3(band_len, 0.5, 0.08), Vector3(0.0, 0.25, FRONT_Z + 0.04), _m_trim, false, false)
	b.add(Vector3(band_len, 0.5, 0.08), Vector3(0.0, 0.25, BACK_Z - 0.04), _m_trim, false, false)
	b.add(Vector3(band_len, 0.4, 0.10), Vector3(0.0, 4.9, FRONT_Z + 0.05), _m_trim, false, false)
	b.add(Vector3(band_len, 0.4, 0.10), Vector3(0.0, 4.9, BACK_Z - 0.05), _m_trim, false, false)
	b.add(Vector3(full_x + 0.3, 0.25, WALL_THICKNESS + 0.3), Vector3(0.0, WALL_HEIGHT + 0.125, FRONT_Z - WALL_THICKNESS * 0.5), _m_trim, false, false)
	b.add(Vector3(full_x + 0.3, 0.25, WALL_THICKNESS + 0.3), Vector3(0.0, WALL_HEIGHT + 0.125, BACK_Z + WALL_THICKNESS * 0.5), _m_trim, false, false)


# Four stub walls proud of the side walls: two side alcoves (cubbies) per side.
func _build_stubs(b: OTLMapMaterials.Batch) -> void:
	var stub_len: float = HALF_X - STUB_INNER_X                 # 2.5
	var stub_cx: float = (HALF_X + STUB_INNER_X) * 0.5          # 10.75
	var far_cz: float = (STUB_Z_FAR_MIN + STUB_Z_FAR_MAX) * 0.5 # -6.9
	var near_cz: float = (STUB_Z_NEAR_MIN + STUB_Z_NEAR_MAX) * 0.5  # -2.2
	var thick: float = STUB_Z_FAR_MAX - STUB_Z_FAR_MIN          # 0.6

	for side in [-1.0, 1.0]:
		var sx: float = float(side)
		# Far pair (site-side edge of the entry area).
		b.add(Vector3(stub_len, STUB_HEIGHT, thick), Vector3(sx * stub_cx, STUB_HEIGHT * 0.5, far_cz), _m_wall, true)
		b.add(Vector3(stub_len + 0.06, 0.12, thick + 0.06), Vector3(sx * stub_cx, STUB_HEIGHT + 0.06, far_cz), _m_trim, false, false)
		OTLMapMaterials.occluder_box(self, Vector3(stub_len, STUB_HEIGHT, thick), Vector3(sx * stub_cx, STUB_HEIGHT * 0.5, far_cz), "OccStubFar")
		# Near pair (spawn-side edge of the entry area).
		b.add(Vector3(stub_len, STUB_HEIGHT, thick), Vector3(sx * stub_cx, STUB_HEIGHT * 0.5, near_cz), _m_wall, true)
		b.add(Vector3(stub_len + 0.06, 0.12, thick + 0.06), Vector3(sx * stub_cx, STUB_HEIGHT + 0.06, near_cz), _m_trim, false, false)
		OTLMapMaterials.occluder_box(self, Vector3(stub_len, STUB_HEIGHT, thick), Vector3(sx * stub_cx, STUB_HEIGHT * 0.5, near_cz), "OccStubNear")

	# Small amber floor ticks marking each alcove mouth (x = +-STUB_INNER_X, z = -4.55).
	var mid_z: float = (STUB_Z_FAR_MAX + STUB_Z_NEAR_MIN) * 0.5         # -4.55
	var alcove_len: float = STUB_Z_NEAR_MIN - STUB_Z_FAR_MAX            # 4.1
	var y_tick: float = PLATE_TOP + 0.015
	for side in [-1.0, 1.0]:
		var sx: float = float(side)
		b.add(Vector3(0.10, 0.03, alcove_len - 0.2), Vector3(sx * (STUB_INNER_X + 0.12), y_tick, mid_z), _m_amber_soft, false, false)


# Heaven platform (solid base + top slab), ramp, hand rails and support column trim.
func _build_heaven(b: OTLMapMaterials.Batch) -> void:
	var width: float = HEAVEN_X_MAX - HEAVEN_X_MIN             # 4.6
	var depth: float = HEAVEN_Z_MAX - HEAVEN_Z_MIN             # 5.8
	var cx: float = (HEAVEN_X_MIN + HEAVEN_X_MAX) * 0.5        # -9.7
	var cz: float = (HEAVEN_Z_MIN + HEAVEN_Z_MAX) * 0.5        # 6.1
	var base_height: float = HEAVEN_HEIGHT - HEAVEN_THICKNESS  # 2.8

	# Solid base from the floor to the underside of the platform top.
	b.add(Vector3(width, base_height, depth), Vector3(cx, base_height * 0.5, cz), _m_grid, true)
	OTLMapMaterials.occluder_box(self, Vector3(width, base_height, depth), Vector3(cx, base_height * 0.5, cz), "OccHeavenBase")
	# Platform top slab (top surface exactly at y = 3.2).
	b.add(Vector3(width, HEAVEN_THICKNESS, depth), Vector3(cx, HEAVEN_HEIGHT - HEAVEN_THICKNESS * 0.5, cz), _m_floor, true, false)
	# Trim band around the top edge and a brushed-metal corner pad facing the site.
	b.add(Vector3(width + 0.08, 0.16, depth + 0.08), Vector3(cx, HEAVEN_HEIGHT - 0.10, cz), _m_trim, false, false)
	b.add(Vector3(1.6, 0.06, 0.12), Vector3(HEAVEN_X_MAX - 0.9, HEAVEN_HEIGHT - 0.56, HEAVEN_Z_MIN - 0.04), _m_metal, false, false)

	_build_heaven_ramp(b)
	_build_heaven_rails(b)


# Ramp from (x -9.8..-7.4, y 0, z -1.4) up to the platform edge (y 3.2, z 3.2).
func _build_heaven_ramp(b: OTLMapMaterials.Batch) -> void:
	var run: float = HEAVEN_Z_MIN - RAMP_BOTTOM_Z               # 4.6
	var rise: float = HEAVEN_HEIGHT                             # 3.2
	var angle: float = atan2(rise, run)                         # ~0.607 rad (~34.8 deg)
	var length: float = sqrt(run * run + rise * rise)           # 5.6036
	var mid := Vector3(RAMP_CENTER_X, rise * 0.5, (RAMP_BOTTOM_Z + HEAVEN_Z_MIN) * 0.5)  # (-8.6, 1.6, 0.9)
	# Basis(Vector3.RIGHT, +angle) lifts the far (-Z) end; lift the slab centre by half its
	# thickness along the surface normal so the top face passes through both end points.
	var basis := Basis(Vector3.RIGHT, angle)
	var normal := Vector3(0.0, cos(angle), sin(angle))
	var centre: Vector3 = mid + normal * (RAMP_THICKNESS * 0.5)
	b.add_xf(Vector3(RAMP_WIDTH, RAMP_THICKNESS, length), Transform3D(basis, centre), _m_metal, true)

	# Dark anti-slip strip across the ramp foot.
	b.add(Vector3(RAMP_WIDTH, 0.02, 0.22), Vector3(RAMP_CENTER_X, PLATE_TOP + 0.005, RAMP_BOTTOM_Z + 0.11), _m_trim, false, false)

	# Sloped hand rails along both ramp edges (non-colliding), 0.9 m above the ramp surface.
	var rail_h: float = 0.9
	for side in [-1.0, 1.0]:
		var sx: float = float(side)
		var rx: float = RAMP_CENTER_X + sx * (RAMP_WIDTH * 0.5 - 0.06)
		var rail_centre: Vector3 = mid + normal * (rail_h + 0.05) + Vector3(rx - RAMP_CENTER_X, 0.0, 0.0)
		b.add_xf(Vector3(0.07, 0.07, length), Transform3D(basis, rail_centre), _m_trim, false, false)
		# Three posts per side, standing on the slab's top surface.
		for frac in [0.12, 0.5, 0.88]:
			var t: float = float(frac)
			var p: Vector3 = mid + Vector3((t - 0.5) * run, (t - 0.5) * rise, 0.0) + normal * (rail_h * 0.5 + 0.02)
			p.x = RAMP_CENTER_X + sx * (RAMP_WIDTH * 0.5 - 0.06)
			b.add(Vector3(0.07, rail_h, 0.07), p, _m_trim, false, false)


# Slim non-colliding hand rails around the two open edges of the heaven platform top.
func _build_heaven_rails(b: OTLMapMaterials.Batch) -> void:
	var rail_h: float = 0.9
	var y_top: float = HEAVEN_HEIGHT + rail_h
	var inset: float = 0.08

	# North edge (z = HEAVEN_Z_MIN, facing the site) — spans x from HEAVEN_X_MIN to HEAVEN_X_MAX.
	var north_len: float = HEAVEN_X_MAX - HEAVEN_X_MIN          # 4.6
	var north_x: float = (HEAVEN_X_MIN + HEAVEN_X_MAX) * 0.5    # -9.7
	var north_z: float = HEAVEN_Z_MIN + inset
	b.add(Vector3(north_len, 0.07, 0.07), Vector3(north_x, y_top, north_z), _m_trim, false, false)
	for k in range(4):
		var px: float = HEAVEN_X_MIN + inset + (north_len - inset * 2.0) * (float(k) / 3.0)
		b.add(Vector3(0.07, rail_h, 0.07), Vector3(px, HEAVEN_HEIGHT + rail_h * 0.5, north_z), _m_trim, false, false)

	# East edge (x = HEAVEN_X_MAX, facing the entry area) — spans z from HEAVEN_Z_MIN to HEAVEN_Z_MAX.
	var east_len: float = HEAVEN_Z_MAX - HEAVEN_Z_MIN           # 5.8
	var east_z: float = (HEAVEN_Z_MIN + HEAVEN_Z_MAX) * 0.5     # 6.1
	var east_x: float = HEAVEN_X_MAX - inset
	b.add(Vector3(0.07, 0.07, east_len), Vector3(east_x, y_top, east_z), _m_trim, false, false)
	for k in range(5):
		var pz: float = HEAVEN_Z_MIN + inset + (east_len - inset * 2.0) * (float(k) / 4.0)
		b.add(Vector3(0.07, rail_h, 0.07), Vector3(east_x, HEAVEN_HEIGHT + rail_h * 0.5, pz), _m_trim, false, false)


# Amber bombsite perimeter square + centre cross, cyan start line in front of the spawn.
func _build_site_marker(b: OTLMapMaterials.Batch) -> void:
	var y: float = PLATE_TOP + 0.015
	var cx: float = SITE_CENTER.x
	var cz: float = SITE_CENTER.z
	var hx: float = SITE_HALF_X
	var hz: float = SITE_HALF_Z
	var line: float = 0.14

	# Perimeter square (centred on SITE_CENTER, 7.0 m wide x 5.8 m deep).
	b.add(Vector3(hx * 2.0 + line, 0.03, line), Vector3(cx, y, cz - hz), _m_amber, false, false)
	b.add(Vector3(hx * 2.0 + line, 0.03, line), Vector3(cx, y, cz + hz), _m_amber, false, false)
	b.add(Vector3(line, 0.03, hz * 2.0 + line), Vector3(cx - hx, y, cz), _m_amber, false, false)
	b.add(Vector3(line, 0.03, hz * 2.0 + line), Vector3(cx + hx, y, cz), _m_amber, false, false)

	# Centre cross.
	b.add(Vector3(1.10, 0.03, line), Vector3(cx, y, cz), _m_amber, false, false)
	b.add(Vector3(line, 0.03, 1.10), Vector3(cx, y, cz), _m_amber, false, false)

	# Four small corner brackets 0.5 m inside the perimeter (soft amber).
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var bx: float = cx + float(sx) * (hx - 0.55)
			var bz: float = cz + float(sz) * (hz - 0.55)
			b.add(Vector3(0.55, 0.03, 0.08), Vector3(bx, y, bz), _m_amber_soft, false, false)
			b.add(Vector3(0.08, 0.03, 0.55), Vector3(bx, y, bz), _m_amber_soft, false, false)

	# Cyan start line just behind the spawn point, plus two short lane ticks toward the site.
	b.add(Vector3(6.0, 0.03, 0.12), Vector3(0.0, y, 0.8), _m_cyan, false, false)
	for side in [-1.0, 1.0]:
		var sx2: float = float(side)
		b.add(Vector3(0.08, 0.03, 2.4), Vector3(sx2 * 3.0, y, -1.4), _m_amber_soft, false, false)


# MultiMeshInstance3D matte floor-plate detail layer (1.15 m plates on a 1.25 m pitch).
# Plates under the heaven footprint and inside the solid cubby stubs are skipped.
func _build_floor_detail() -> void:
	var transforms: Array[Transform3D] = []
	var y: float = PLATE_HEIGHT * 0.5
	var skip_x_max: float = HEAVEN_X_MAX + 0.6      # -6.8
	var skip_z_min: float = HEAVEN_Z_MIN - 0.6      # 2.6
	for c in range(PLATE_COLS):
		var x: float = -11.25 + PLATE_PITCH * float(c)   # -11.25 .. +11.25
		for r in range(PLATE_ROWS):
			var z: float = -17.0 + PLATE_PITCH * float(r)  # -17.0 .. +8.0
			if x < skip_x_max and z > skip_z_min:
				continue
			# Skip plates buried inside the cubby stub footprints (x beyond +-STUB_INNER_X).
			if absf(x) > STUB_INNER_X - 0.4:
				if z > STUB_Z_FAR_MIN - 0.5 and z < STUB_Z_FAR_MAX + 0.5:
					continue
				if z > STUB_Z_NEAR_MIN - 0.5 and z < STUB_Z_NEAR_MAX + 0.5:
					continue
			transforms.append(Transform3D(Basis.IDENTITY, Vector3(x, y, z)))

	var plate_mesh := BoxMesh.new()
	plate_mesh.size = Vector3(PLATE_SIZE, PLATE_HEIGHT, PLATE_SIZE)
	OTLMapMaterials.multimesh(self, plate_mesh, _m_grid, transforms, "FloorPlateLayer", false)
