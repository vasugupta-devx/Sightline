class_name OTLTargetRenderer
extends Node3D

# Open Tactical Lab — pooled target visualiser.
# OTLTargetRenderer owns a fixed pool of 48 OTLTargetVisual nodes and maps the bridge's flat
# target array onto them every frame.
#
# Bridge layout (docs/bridge_layout.md, get_targets(), stride 10):
#   [id, x, y, z, radius_m, hp, max_hp, visible, axis_tag, flags]
#   flags bit0 = from_audio_cue, bit1 = highlighted
#
# Behaviour:
#   * slots are keyed by target id, so re-ordering rows in the array never swaps visuals
#   * visible < 0.5 hides the target and releases its slot
#   * hp dropping for the same id compared with the previous frame triggers trigger_hit_flash()
#   * highlighted turning on for the same id triggers ping()
#   * unused pool slots are hidden

const POOL_SIZE: int = 48
const STRIDE: int = 10
const FLAG_FROM_AUDIO_CUE: int = 1
const FLAG_HIGHLIGHTED: int = 2

var pool: Array[OTLTargetVisual] = []
var last_dt: float = 0.0

var _built: bool = false
var _slot_ids: Array[int] = []
var _slot_hp: Array[float] = []
var _slot_highlighted: Array[bool] = []
var _slot_radius: Array[float] = []
var _slot_axis: Array[int] = []
var _used: Array[bool] = []


func _ready() -> void:
	_ensure_pool()


# Feeds one frame of bridge targets. flat may contain fewer than POOL_SIZE rows or extra
# trailing rows (ignored). dt is the frame delta in seconds (kept for callers / future use;
# flash and ping decay run in each OTLTargetVisual._process).
func sync(flat: PackedFloat32Array, dt: float) -> void:
	last_dt = dt
	_ensure_pool()

	var count: int = mini(floori(float(flat.size()) / float(STRIDE)), POOL_SIZE)
	for s in POOL_SIZE:
		_used[s] = false

	for t in count:
		var b: int = t * STRIDE
		var tid: int = int(round(flat[b + 0]))
		var cx: float = flat[b + 1]
		var cy: float = flat[b + 2]
		var cz: float = flat[b + 3]
		var radius: float = clampf(flat[b + 4], 0.05, 3.0)
		var hp: float = flat[b + 5]
		var max_hp: float = flat[b + 6]
		var visible_now: bool = flat[b + 7] >= 0.5
		var axis: int = int(round(flat[b + 8]))
		var flags: int = int(round(flat[b + 9]))

		# Find the slot that currently owns this target id.
		var existing: int = -1
		for s in POOL_SIZE:
			if _slot_ids[s] == tid:
				existing = s
				break

		if not visible_now:
			# Hidden this frame: hide the visual and release the slot right away.
			if existing >= 0:
				pool[existing].visible = false
				_slot_ids[existing] = -1
				_slot_hp[existing] = 0.0
				_slot_highlighted[existing] = false
				_slot_radius[existing] = -1.0
				_slot_axis[existing] = -999999
				_used[existing] = false
			continue

		var slot: int = existing
		var is_new: bool = existing < 0
		if is_new:
			for s in POOL_SIZE:
				if _slot_ids[s] == -1 and not _used[s]:
					slot = s
					break
			if slot < 0:
				# Pool exhausted: extras beyond 48 simultaneous visible targets are not drawn.
				continue
			_slot_ids[slot] = tid
			_slot_hp[slot] = hp
			_slot_highlighted[slot] = false
			_slot_radius[slot] = -1.0
			_slot_axis[slot] = -999999

		_used[slot] = true
		var vis: OTLTargetVisual = pool[slot]

		if absf(radius - _slot_radius[slot]) > 0.0005 or axis != _slot_axis[slot]:
			vis.configure(radius, axis)
			_slot_radius[slot] = radius
			_slot_axis[slot] = axis

		var highlighted: bool = (flags & FLAG_HIGHLIGHTED) != 0
		var from_cue: bool = (flags & FLAG_FROM_AUDIO_CUE) != 0
		var hp_ratio: float = 1.0
		if max_hp > 0.001:
			hp_ratio = clampf(hp / max_hp, 0.0, 1.0)

		vis.apply_view(Vector3(cx, cy, cz), radius, hp_ratio, true, highlighted, from_cue)

		if not is_new:
			# Floating point hp drop for the same target id => hit feedback.
			if hp < _slot_hp[slot] - 0.001:
				vis.trigger_hit_flash()
			if highlighted and not _slot_highlighted[slot]:
				vis.ping()

		_slot_hp[slot] = hp
		_slot_highlighted[slot] = highlighted

	# Hide and release every slot that was not claimed by a visible target this frame.
	for s in POOL_SIZE:
		if not _used[s] and _slot_ids[s] != -1:
			pool[s].visible = false
			_slot_ids[s] = -1
			_slot_hp[s] = 0.0
			_slot_highlighted[s] = false
			_slot_radius[s] = -1.0
			_slot_axis[s] = -999999


# Hides every target and forgets all per-slot state (call between drills / on map change).
func clear_all() -> void:
	_ensure_pool()
	for s in POOL_SIZE:
		pool[s].visible = false
		_slot_ids[s] = -1
		_slot_hp[s] = 0.0
		_slot_highlighted[s] = false
		_slot_radius[s] = -1.0
		_slot_axis[s] = -999999
		_used[s] = false


func get_active_count() -> int:
	var n: int = 0
	for s in POOL_SIZE:
		if _slot_ids[s] != -1:
			n += 1
	return n


func get_pool_size() -> int:
	return POOL_SIZE


func _ensure_pool() -> void:
	if _built:
		return
	_built = true

	_slot_ids.resize(POOL_SIZE)
	_slot_hp.resize(POOL_SIZE)
	_slot_highlighted.resize(POOL_SIZE)
	_slot_radius.resize(POOL_SIZE)
	_slot_axis.resize(POOL_SIZE)
	_used.resize(POOL_SIZE)
	for s in POOL_SIZE:
		_slot_ids[s] = -1
		_slot_hp[s] = 0.0
		_slot_highlighted[s] = false
		_slot_radius[s] = -1.0
		_slot_axis[s] = -999999
		_used[s] = false

	for i in POOL_SIZE:
		var vis := OTLTargetVisual.new()
		vis.name = "TargetSlot%02d" % i
		vis.visible = false
		add_child(vis)
		pool.append(vis)
