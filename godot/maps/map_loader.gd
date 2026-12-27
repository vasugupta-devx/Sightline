class_name OTLMapLoader
extends RefCounted

# Open Tactical Lab — arena factory.
#
#   var arena: Node3D = OTLMapLoader.load_map(map_id)
#   add_child(arena)                       # _ready() builds the geometry
#   var spawn_xf: Transform3D = arena.get_spawn_transform()
#
# Unknown / empty ids never crash the scene: a warning is pushed and a small flat fallback
# arena (OTLMapDefaultArena) is returned instead, with the same `get_spawn_transform()` API.
#
# Note: the returned node is only constructed here; its geometry is built in `_ready()`, so
# it must be added to the scene tree before it is rendered or queried for spawns.

const DEFAULT_MAP_ID := "long_lane_arena"


# Returns the ids of the four shipped arenas, in the order they are listed in the docs.
static func map_ids() -> Array:
	return ["tac_site_a", "long_lane_arena", "cqb_duel_box", "vertical_arena"]


# True when `map_id` is one of the four shipped arenas.
static func has_map(map_id: String) -> bool:
	return map_id == "tac_site_a" or map_id == "long_lane_arena" or map_id == "cqb_duel_box" or map_id == "vertical_arena"


# Builds (but does not add to the tree) the arena node for `map_id`.
# Unknown ids fall back to OTLMapDefaultArena and emit a push_warning.
static func load_map(map_id: String) -> Node3D:
	var arena: Node3D = null
	var resolved_id: String = map_id
	match map_id:
		"tac_site_a":
			arena = OTLMapTacSiteA.new()
		"long_lane_arena":
			arena = OTLMapLongLaneArena.new()
		"cqb_duel_box":
			arena = OTLMapCqbDuelBox.new()
		"vertical_arena":
			arena = OTLMapVerticalArena.new()
		_:
			push_warning("OTLMapLoader: unknown map id '%s' — using built-in flat default arena" % map_id)
			arena = OTLMapDefaultArena.new()
			resolved_id = "default"
	arena.name = "Arena_%s" % resolved_id
	return arena
