class_name OTLMapCqbDuelBox
extends Node3D

# Open Tactical Lab — "cqb_duel_box" (close-quarters duel room).
#
#   Footprint        : 17.2 x 20.0 m interior — x in [-8.6, 8.6], z in [-10, 10], walls 5 m tall
#   Spawn            : (0, 0, 0), identity basis => looking toward -Z
#   Layout           : one open duel floor with corner pylons, wall buttresses, crates, a raised
#                      rear deck with a ramp, and flush wall doorways:
#       Corner pylons  : 2.0 x 2.0 x 3.6 m blocks in all four corners (x +-6.6..+-8.6,
#                        z +-8.0..+-10.0) with trim caps and brushed-metal bands
#       Wall buttresses: 0.35 m proud colliding stubs on both side walls at z = -2.6 and
#                        z = +3.4 (x +-8.25..+-8.6, 3.4 m tall)
#       Crates         : teal/metal crates, tops <= 1.05 m, at (-4.4, 0.6), (4.6, 1.2),
#                        (+-6.7, -6.4) and a low barrier at (0.4, 3.4)
#       Rear deck      : top y = 0.9 m, x in [-6.6, 6.6], z in [8.2, 10.0], with a 2.4 m wide
#                        ramp climbing from the floor at z = 5.2 (~16.7 deg); two small crates
#                        sit on the deck at x = +-5.4, z = 9.45
#       Doorways       : flush non-colliding door frames (jambs, header, dark panel, amber
#                        header strip, cyan threshold) on the front wall (z = -10), rear wall
#                        (z = +10, behind the deck) and both side walls at z = 0
#   Clear volumes    : the drill engine places targets relative to the spawn at (0, 0, 0)
#                      at y ~ 1.6 m, so the arena is laid out to keep them clear of solids:
#                        * Drill 09 ring  (r 6.64 .. 7.36 m, any direction): only floor paint
#                          and the low ramp / deck (<= 0.91 m) sit underneath it
#                        * Drill 11 arc   (r 8.6 .. 9.4 m behind the spawn): passes over the
#                          rear deck (top 0.9 m); target bottoms (>= 1.2 m) clear it
#                        * Drill 14 / 17 scatter box (x +-5.4, z -9.4 .. -3.6, y 0.6 .. 2.3):
#                          completely free of solids - the nearest blocks are the front side
#                          crates (inner faces |x| = 5.9) and the low crates at z >= -0.2
#                      All floor-level cover stays at or below 1.08 m; the deck crates
#                      (top 1.65 m) sit at r ~ 11 m behind the spawn.
#   Sightlines       : open floor diagonal ~23 m corner pylon to corner pylon; typical
#                      engagement lines across the crates are 5 - 10 m
#   Detail layer     : MultiMeshInstance3D matte floor plates (1.25 m pitch, 1.15 m plates)
#
# Wiring:  var arena: Node3D = OTLMapLoader.load_map("cqb_duel_box"); add_child(arena)

const MAP_ID := "cqb_duel_box"

const HALF_X := 8.6
const Z_MIN := -10.0
const Z_MAX := 10.0
const WALL_HEIGHT := 5.0
const WALL_THICKNESS := 0.6
const SPAWN_POS := Vector3(0.0, 0.0, 0.0)

# Corner pylons (x +-6.6..+-8.6, z +-8.0..+-10.0).
const PYLON_SIZE := 2.0
const PYLON_HEIGHT := 3.6

# Wall buttresses on both side walls.
const BUTTRESS_DEPTH := 0.35
const BUTTRESS_WIDTH := 0.5
const BUTTRESS_HEIGHT := 3.4
const BUTTRESS_Z_A := -2.6
const BUTTRESS_Z_B := 3.4

# Rear deck + ramp.
const DECK_HEIGHT := 0.9
const DECK_X_MAX := 6.6
const DECK_Z_MIN := 8.2
const DECK_Z_MAX := 10.0
const RAMP_WIDTH := 2.4
const RAMP_BOTTOM_Z := 5.2
const RAMP_THICKNESS := 0.24

# Doorway trim (visual only).
const DOOR_WIDTH := 3.2
const DOOR_HEIGHT := 3.0

const COL_FLOOR := Color(0.20, 0.21, 0.235, 1.0)
const COL_WALL := Color(0.29, 0.30, 0.335, 1.0)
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
	_build_corner_pylons(b)
	_build_buttresses(b)
	_build_crates(b)
	_build_rear_deck(b)
	_build_doors(b)
	_build_floor_marks(b)
	b.flush()
	_build_floor_detail()


# Floor, four perimeter walls, kick plates, bands and caps.
func _build_shell(b: OTLMapMaterials.Batch) -> void:
	var span_x: float = 2.0 * HALF_X                       # 17.2
	var depth: float = Z_MAX - Z_MIN                       # 20.0
	var z_mid: float = (Z_MAX + Z_MIN) * 0.5               # 0.0
	var full_x: float = span_x + WALL_THICKNESS * 2.0      # 18.4
	var full_z: float = depth + WALL_THICKNESS * 2.0       # 21.2

	# Floor: top y = 0, spans x -9.2..9.2, z -10.6..10.6.
	b.add(Vector3(full_x, 0.5, full_z), Vector3(0.0, -0.25, z_mid), _m_subfloor, true, false)

	# Front (north, z = -10) and rear (south, z = +10) walls.
	b.add(Vector3(full_x, WALL_HEIGHT, WALL_THICKNESS), Vector3(0.0, WALL_HEIGHT * 0.5, Z_MIN - WALL_THICKNESS * 0.5), _m_wall, true)
	b.add(Vector3(full_x, WALL_HEIGHT, WALL_THICKNESS), Vector3(0.0, WALL_HEIGHT * 0.5, Z_MAX + WALL_THICKNESS * 0.5), _m_wall, true)
	b.add(Vector3(full_x + 0.3, 0.22, WALL_THICKNESS + 0.3), Vector3(0.0, WALL_HEIGHT + 0.11, Z_MIN - WALL_THICKNESS * 0.5), _m_trim, false, false)
	b.add(Vector3(full_x + 0.3, 0.22, WALL_THICKNESS + 0.3), Vector3(0.0, WALL_HEIGHT + 0.11, Z_MAX + WALL_THICKNESS * 0.5), _m_trim, false, false)

	# Side walls (x = -8.6 / +8.6).
	for side in [-1.0, 1.0]:
		var sx: float = float(side)
		b.add(Vector3(WALL_THICKNESS, WALL_HEIGHT, full_z), Vector3(sx * (HALF_X + WALL_THICKNESS * 0.5), WALL_HEIGHT * 0.5, z_mid), _m_wall, true)
		# Kick plate (bottom 0.45 m) and upper band at 4.1 m, hugging the inner face.
		b.add(Vector3(0.08, 0.45, depth - 0.4), Vector3(sx * (HALF_X - 0.04), 0.225, z_mid), _m_trim, false, false)
		b.add(Vector3(0.10, 0.35, depth - 0.4), Vector3(sx * (HALF_X - 0.05), 4.1, z_mid), _m_trim, false, false)
		# Wall cap.
		b.add(Vector3(WALL_THICKNESS + 0.3, 0.22, depth + 0.9), Vector3(sx * (HALF_X + WALL_THICKNESS * 0.5), WALL_HEIGHT + 0.11, z_mid), _m_trim, false, false)

	# Front / rear kick plates and bands (inner span 16.8 m).
	var inner_x: float = span_x - 0.4
	b.add(Vector3(inner_x, 0.45, 0.08), Vector3(0.0, 0.225, Z_MIN + 0.04), _m_trim, false, false)
	b.add(Vector3(inner_x, 0.45, 0.08), Vector3(0.0, 0.225, Z_MAX - 0.04), _m_trim, false, false)
	b.add(Vector3(inner_x, 0.35, 0.10), Vector3(0.0, 4.1, Z_MIN + 0.05), _m_trim, false, false)
	b.add(Vector3(inner_x, 0.35, 0.10), Vector3(0.0, 4.1, Z_MAX - 0.05), _m_trim, false, false)


# Four corner pylons: 2.0 x 2.0 x 3.6 m blocks with cap, kick base and metal band.
func _build_corner_pylons(b: OTLMapMaterials.Batch) -> void:
	var half: float = PYLON_SIZE * 0.5                                  # 1.0
	var cx: float = HALF_X - half                                       # 7.6
	var cz: float = Z_MAX - half                                        # 9.0
	for sx_i in [-1.0, 1.0]:
		for sz_i in [-1.0, 1.0]:
			var sx: float = float(sx_i)
			var sz: float = float(sz_i)
			var px: float = sx * cx
			var pz: float = sz * cz
			b.add(Vector3(PYLON_SIZE, PYLON_HEIGHT, PYLON_SIZE), Vector3(px, PYLON_HEIGHT * 0.5, pz), _m_wall, true)
			OTLMapMaterials.occluder_box(self, Vector3(PYLON_SIZE, PYLON_HEIGHT, PYLON_SIZE), Vector3(px, PYLON_HEIGHT * 0.5, pz), "OccPylon")
			# Base kick skirt, metal band and dark cap.
			b.add(Vector3(PYLON_SIZE + 0.08, 0.45, PYLON_SIZE + 0.08), Vector3(px, 0.225, pz), _m_trim, false, false)
			b.add(Vector3(PYLON_SIZE + 0.06, 0.30, PYLON_SIZE + 0.06), Vector3(px, 2.45, pz), _m_metal, false, false)
			b.add(Vector3(PYLON_SIZE + 0.16, 0.20, PYLON_SIZE + 0.16), Vector3(px, PYLON_HEIGHT + 0.10, pz), _m_trim, false, false)
			# Amber edge pip on the room-facing corner of each pylon (vertical strip at 1.2..1.9 m).
			b.add(Vector3(0.06, 0.7, 0.06), Vector3(px - sx * half, 1.55, pz - sz * half), _m_amber_soft, false, false)


# Colliding buttresses on both side walls (0.35 m proud, 0.5 m wide, 3.4 m tall).
func _build_buttresses(b: OTLMapMaterials.Batch) -> void:
	var cx: float = HALF_X - BUTTRESS_DEPTH * 0.5   # 8.425
	for sx_i in [-1.0, 1.0]:
		var sx: float = float(sx_i)
		for bz in [BUTTRESS_Z_A, BUTTRESS_Z_B]:
			var z: float = float(bz)
			b.add(Vector3(BUTTRESS_DEPTH, BUTTRESS_HEIGHT, BUTTRESS_WIDTH), Vector3(sx * cx, BUTTRESS_HEIGHT * 0.5, z), _m_wall, true)
			b.add(Vector3(BUTTRESS_DEPTH + 0.08, 0.20, BUTTRESS_WIDTH + 0.10), Vector3(sx * cx, BUTTRESS_HEIGHT + 0.10, z), _m_trim, false, false)
			b.add(Vector3(BUTTRESS_DEPTH + 0.05, 0.45, BUTTRESS_WIDTH + 0.05), Vector3(sx * cx, 0.225, z), _m_trim, false, false)
			# Small cyan pip facing the room.
			b.add(Vector3(0.05, 0.5, 0.10), Vector3(sx * (HALF_X - BUTTRESS_DEPTH - 0.015), 2.2, z), _m_cyan, false, false)


# Low crates and a low barrier (all tops <= 1.05 m, outside the drill target volumes).
func _build_crates(b: OTLMapMaterials.Batch) -> void:
	# West crate (metal, dark lid).
	b.add(Vector3(1.6, 1.0, 1.6), Vector3(-4.4, 0.5, 0.6), _m_metal, true)
	b.add(Vector3(1.7, 0.08, 1.7), Vector3(-4.4, 1.04, 0.6), _m_trim, false, false)
	# East crate (concrete block, dark lid), slightly lower.
	b.add(Vector3(1.4, 0.86, 1.4), Vector3(4.6, 0.43, 1.2), _m_wall, true)
	b.add(Vector3(1.5, 0.08, 1.5), Vector3(4.6, 0.90, 1.2), _m_trim, false, false)
	# Low barrier in front of the rear area (does not reach into the Drill 11 arc volume).
	b.add(Vector3(2.4, 0.66, 0.8), Vector3(0.4, 0.33, 3.4), _m_wall, true)
	b.add(Vector3(2.46, 0.10, 0.86), Vector3(0.4, 0.68, 3.4), _m_trim, false, false)
	# Front side crates: x +-6.7, z -6.4 (1.6 m cubes, top 1.0 m) — outside the scatter box.
	for sx_i in [-1.0, 1.0]:
		var sx: float = float(sx_i)
		b.add(Vector3(1.6, 1.0, 1.6), Vector3(sx * 6.7, 0.5, -6.4), _m_metal, true)
		b.add(Vector3(1.7, 0.08, 1.7), Vector3(sx * 6.7, 1.04, -6.4), _m_trim, false, false)
		# Amber corner tick on the inward-facing side of each crate.
		b.add(Vector3(0.06, 0.16, 0.9), Vector3(sx * (6.7 - 0.83), 0.78, -6.4), _m_amber_soft, false, false)


# Raised rear deck (top y = 0.9 m, x -6.6..6.6, z 8.2..10.0), ramp from z = 5.2, two deck crates.
func _build_rear_deck(b: OTLMapMaterials.Batch) -> void:
	var width: float = DECK_X_MAX * 2.0                              # 13.2
	var depth: float = DECK_Z_MAX - DECK_Z_MIN                       # 1.8
	var cz: float = (DECK_Z_MIN + DECK_Z_MAX) * 0.5                  # 9.1

	# Deck block, flush with the rear wall.
	b.add(Vector3(width, DECK_HEIGHT, depth), Vector3(0.0, DECK_HEIGHT * 0.5, cz), _m_wall, true)
	# Metal tread plate inset on top (top at y = 0.905).
	b.add(Vector3(width - 0.5, 0.02, depth - 0.4), Vector3(0.0, DECK_HEIGHT + 0.005, cz), _m_metal, false, false)
	# Dark edge band along the front face of the deck.
	b.add(Vector3(width + 0.04, 0.16, 0.08), Vector3(0.0, 0.74, DECK_Z_MIN - 0.04), _m_trim, false, false)
	# Cyan strip along the front lip of the deck.
	b.add(Vector3(width - 0.6, 0.03, 0.10), Vector3(0.0, DECK_HEIGHT + 0.02, DECK_Z_MIN + 0.12), _m_cyan, false, false)

	# Ramp: 2.4 m wide, from the floor at z = 5.2 up to the deck edge at z = 8.2 (rise 0.9, run 3.0).
	var bottom := Vector3(0.0, 0.0, RAMP_BOTTOM_Z)
	var top := Vector3(0.0, DECK_HEIGHT, DECK_Z_MIN)
	_add_ramp_slab(b, bottom, top, RAMP_WIDTH, RAMP_THICKNESS, _m_metal, true)
	# Dark side curbs on both ramp edges.
	var ramp_len: float = (top - bottom).length()
	for side in [-1.0, 1.0]:
		var sz: float = float(side)
		b.add_xf(Vector3(0.12, RAMP_THICKNESS + 0.10, ramp_len), _ramp_side_transform(bottom, top, sz * (RAMP_WIDTH * 0.5 + 0.06), 0.05, RAMP_THICKNESS + 0.10), _m_trim, false, false)
	# Cyan foot line in front of the ramp.
	b.add(Vector3(RAMP_WIDTH, 0.03, 0.12), Vector3(0.0, PLATE_TOP + 0.015, RAMP_BOTTOM_Z - 0.16), _m_cyan, false, false)

	# Two low crates on the deck outside the Drill 11 arc radius (r > 9.9).
	for sx_i in [-1.0, 1.0]:
		var sx: float = float(sx_i)
		b.add(Vector3(1.0, 0.75, 0.8), Vector3(sx * 5.5, DECK_HEIGHT + 0.375, 9.5), _m_metal, true)
		b.add(Vector3(1.08, 0.07, 0.88), Vector3(sx * 5.5, DECK_HEIGHT + 0.785, 9.5), _m_trim, false, false)


# Flush, non-colliding door frames on all four walls.
func _build_doors(b: OTLMapMaterials.Batch) -> void:
	var half_w: float = DOOR_WIDTH * 0.5   # 1.6
	var jamb: float = 0.22

	# Front wall doorway (z = -10, centred x = 0, standing on the floor).
	_build_door_wall_z(b, Z_MIN, 1.0, 0.0, 0.0)
	# Rear wall doorway (z = +10, centred x = 0, standing on the deck at y = 0.9).
	_build_door_wall_z(b, Z_MAX, -1.0, 0.0, DECK_HEIGHT)

	# Side wall doorways (x = +-8.6, centred z = 0).
	for sx_i in [-1.0, 1.0]:
		var sx: float = float(sx_i)
		var wx: float = sx * HALF_X
		var inward: float = -sx
		b.add(Vector3(0.06, DOOR_HEIGHT, DOOR_WIDTH - jamb * 2.0), Vector3(wx + inward * 0.03, DOOR_HEIGHT * 0.5, 0.0), _m_trim, false, false)
		b.add(Vector3(0.08, DOOR_HEIGHT + 0.2, jamb), Vector3(wx + inward * 0.04, (DOOR_HEIGHT + 0.2) * 0.5, -half_w + jamb * 0.5), _m_wall, false, false)
		b.add(Vector3(0.08, DOOR_HEIGHT + 0.2, jamb), Vector3(wx + inward * 0.04, (DOOR_HEIGHT + 0.2) * 0.5, half_w - jamb * 0.5), _m_wall, false, false)
		b.add(Vector3(0.10, 0.18, DOOR_WIDTH), Vector3(wx + inward * 0.05, DOOR_HEIGHT + 0.09, 0.0), _m_wall, false, false)
		b.add(Vector3(0.07, 0.10, DOOR_WIDTH - 0.4), Vector3(wx + inward * 0.07, DOOR_HEIGHT - 0.08, 0.0), _m_amber_soft, false, false)
		b.add(Vector3(0.10, 0.03, DOOR_WIDTH - 0.2), Vector3(wx + inward * 0.12, PLATE_TOP + 0.016, 0.0), _m_cyan, false, false)
		# Amber door pips on the panel.
		for pz in [-0.45, 0.45]:
			b.add(Vector3(0.04, 0.9, 0.08), Vector3(wx + inward * 0.07, 1.6, float(pz)), _m_amber_soft, false, false)


# Door frame on a wall at z = wall_z with inner face there; `inward` points into the room,
# `base_y` is the floor level the door stands on (0 on the floor, DECK_HEIGHT on the deck).
func _build_door_wall_z(b: OTLMapMaterials.Batch, wall_z: float, inward: float, centre_x: float, base_y: float) -> void:
	var half_w: float = DOOR_WIDTH * 0.5   # 1.6
	var jamb: float = 0.22
	# Panel, jambs and lintel (max 0.10 m proud of the wall).
	b.add(Vector3(DOOR_WIDTH - jamb * 2.0, DOOR_HEIGHT, 0.06), Vector3(centre_x, base_y + DOOR_HEIGHT * 0.5, wall_z + inward * 0.03), _m_trim, false, false)
	b.add(Vector3(jamb, DOOR_HEIGHT + 0.2, 0.08), Vector3(centre_x - half_w + jamb * 0.5, base_y + (DOOR_HEIGHT + 0.2) * 0.5, wall_z + inward * 0.04), _m_wall, false, false)
	b.add(Vector3(jamb, DOOR_HEIGHT + 0.2, 0.08), Vector3(centre_x + half_w - jamb * 0.5, base_y + (DOOR_HEIGHT + 0.2) * 0.5, wall_z + inward * 0.04), _m_wall, false, false)
	b.add(Vector3(DOOR_WIDTH, 0.18, 0.10), Vector3(centre_x, base_y + DOOR_HEIGHT + 0.09, wall_z + inward * 0.05), _m_wall, false, false)
	b.add(Vector3(DOOR_WIDTH - 0.4, 0.10, 0.07), Vector3(centre_x, base_y + DOOR_HEIGHT - 0.08, wall_z + inward * 0.07), _m_amber_soft, false, false)
	b.add(Vector3(DOOR_WIDTH - 0.2, 0.03, 0.10), Vector3(centre_x, base_y + PLATE_TOP + 0.016, wall_z + inward * 0.12), _m_cyan, false, false)
	for px in [-0.45, 0.45]:
		b.add(Vector3(0.08, 0.9, 0.04), Vector3(centre_x + float(px), base_y + 1.6, wall_z + inward * 0.07), _m_amber_soft, false, false)


# Floor paint: spawn frame, centre line, range ticks on the walls' foot.
func _build_floor_marks(b: OTLMapMaterials.Batch) -> void:
	var y: float = PLATE_TOP + 0.015

	# Spawn frame: 1.6 m cyan square around the origin.
	b.add(Vector3(1.6, 0.03, 0.08), Vector3(0.0, y, 0.8), _m_cyan, false, false)
	b.add(Vector3(1.6, 0.03, 0.08), Vector3(0.0, y, -0.8), _m_cyan, false, false)
	b.add(Vector3(0.08, 0.03, 1.6), Vector3(-0.8, y, 0.0), _m_cyan, false, false)
	b.add(Vector3(0.08, 0.03, 1.6), Vector3(0.8, y, 0.0), _m_cyan, false, false)

	# Amber centre dashes toward the front wall: z = -2.2 .. -7.8.
	for k in range(6):
		var z: float = -2.2 - 1.12 * float(k)
		b.add(Vector3(0.12, 0.03, 0.62), Vector3(0.0, y, z), _m_amber_soft, false, false)

	# Faint amber range line across the front third of the floor at z = -8.6 (x -5.6..5.6).
	b.add(Vector3(11.2, 0.03, 0.10), Vector3(0.0, y, -8.6), _m_amber_soft, false, false)

	# Floor ring: four short cyan ticks on the r = 7.0 m circle (cardinal directions).
	for dir in [Vector3(-7.0, 0.0, 0.0), Vector3(7.0, 0.0, 0.0), Vector3(0.0, 0.0, -7.0)]:
		var d: Vector3 = dir
		if absf(d.x) > 0.1:
			b.add(Vector3(0.10, 0.03, 0.7), Vector3(d.x, y, 0.0), _m_amber_soft, false, false)
		else:
			b.add(Vector3(0.7, 0.03, 0.10), Vector3(0.0, y, d.z), _m_amber_soft, false, false)


# MultiMeshInstance3D floor-plate detail layer: 1.15 m matte-grid plates on a 1.25 m pitch.
# Plates buried under the corner pylons, rear deck and crates are skipped.
func _build_floor_detail() -> void:
	var transforms: Array[Transform3D] = []
	var y: float = PLATE_HEIGHT * 0.5
	# 13 columns: x = -7.5 .. +7.5 ; 16 rows: z = -9.375 .. +9.375
	for c in range(13):
		var x: float = -7.5 + PLATE_PITCH * float(c)
		for r in range(16):
			var z: float = -9.375 + PLATE_PITCH * float(r)
			# Corner pylons.
			if absf(x) > HALF_X - PYLON_SIZE - 0.3 and absf(z) > Z_MAX - PYLON_SIZE - 0.3:
				continue
			# Rear deck footprint.
			if absf(x) < DECK_X_MAX + 0.1 and z > DECK_Z_MIN - 0.3:
				continue
			transforms.append(Transform3D(Basis.IDENTITY, Vector3(x, y, z)))

	var plate_mesh := BoxMesh.new()
	plate_mesh.size = Vector3(PLATE_SIZE, PLATE_HEIGHT, PLATE_SIZE)
	OTLMapMaterials.multimesh(self, plate_mesh, _m_grid, transforms, "FloorPlateLayer", false)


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
