class_name OTLModLoader
extends RefCounted

# Open Tactical Lab — lazy mod loader.
#
# Nothing under res://mods/ is referenced at startup. A mod script is loaded with
# `load("res://mods/%s/mod.gd" % mod_id)` only when load_mod() is called for its id, and
# then instantiated and added to the caller-supplied parent node.
#
#   var mod_node: Node = OTLModLoader.load_mod("grid_cover", arena)
#   if mod_node != null:
#       ...  # grid_cover exposes toggle_edit() / set_kind() / place_at_aim(cam) / ...
#
# Unknown ids, unsafe ids and mods without a mod.gd return null (with a push_warning).
# Loaded instances are remembered per id so a second call returns the same node.

# Instance registry: mod_id (String) -> Node. Entries are pruned when the node is freed
# (for example when its parent arena is removed from the tree).
static var _instances: Dictionary = {}


# Ids of the mods shipped with Open Tactical Lab (used by the UI to list mods).
static func known_mod_ids() -> Array:
	return ["grid_cover"]


# True when `mod_id` is a shipped mod.
static func is_known(mod_id: String) -> bool:
	return mod_id == "grid_cover"


# True when the mod is currently instantiated, alive and not queued for deletion.
static func is_loaded(mod_id: String) -> bool:
	if not _instances.has(mod_id):
		return false
	var entry: Variant = _instances[mod_id]
	if not is_instance_valid(entry):
		_instances.erase(mod_id)
		return false
	var node: Node = entry
	if node.is_queued_for_deletion():
		_instances.erase(mod_id)
		return false
	return true


# Returns the live mod instance for `mod_id`, or null when it is not loaded.
static func get_mod(mod_id: String) -> Node:
	if not is_loaded(mod_id):
		return null
	var node: Node = _instances[mod_id]
	return node


# Lazily loads `res://mods/<mod_id>/mod.gd`, instantiates it and adds it to `parent`.
# Returns the mod node, or null when the mod is unknown / failed to load.
# A second call for an already-loaded mod returns the existing node (re-parented onto
# `parent` only when it currently has no parent).
static func load_mod(mod_id: String, parent: Node) -> Node:
	if not _is_safe_id(mod_id):
		push_warning("OTLModLoader: invalid mod id '%s'" % mod_id)
		return null

	if is_loaded(mod_id):
		var existing: Node = _instances[mod_id]
		if existing.get_parent() == null and _can_parent(existing, parent):
			parent.add_child(existing)
		return existing

	# Lazy load: the only place the mods folder is touched.
	var script_path: String = "res://mods/%s/mod.gd" % mod_id
	if not ResourceLoader.exists(script_path):
		push_warning("OTLModLoader: unknown mod '%s' (no %s)" % [mod_id, script_path])
		return null
	var res: Resource = load("res://mods/%s/mod.gd" % mod_id)
	if res == null:
		push_warning("OTLModLoader: failed to load %s" % script_path)
		return null
	var script: Script = res as Script
	if script == null or not script.can_instantiate():
		push_warning("OTLModLoader: %s is not an instantiable script" % script_path)
		return null

	var node: Variant = script.new()
	if node == null or not (node is Node):
		push_warning("OTLModLoader: %s did not create a Node" % script_path)
		return null
	var mod_node: Node = node
	mod_node.name = "Mod_%s" % mod_id
	if parent != null and is_instance_valid(parent):
		parent.add_child(mod_node)
	_instances[mod_id] = mod_node
	return mod_node


# Frees the loaded instance of `mod_id` (if any) and forgets it. Returns true when a mod
# was unloaded.
static func unload_mod(mod_id: String) -> bool:
	if not is_loaded(mod_id):
		return false
	var node: Node = _instances[mod_id]
	_instances.erase(mod_id)
	node.queue_free()
	return true


# Drops registry entries whose nodes were freed (called automatically by is_loaded()).
static func prune_registry() -> void:
	for id in _instances.keys():
		var entry: Variant = _instances[id]
		if not is_instance_valid(entry):
			_instances.erase(id)
		else:
			var node: Node = entry
			if node.is_queued_for_deletion():
				_instances.erase(id)


# Only lowercase letters, digits and underscores — prevents path traversal via mod_id.
static func _is_safe_id(mod_id: String) -> bool:
	if mod_id.is_empty() or mod_id.length() > 64:
		return false
	if mod_id.begins_with("_") or mod_id.ends_with("_"):
		return false
	for i in mod_id.length():
		var c: int = mod_id.unicode_at(i)
		var is_lower: bool = c >= 97 and c <= 122
		var is_digit: bool = c >= 48 and c <= 57
		var is_underscore: bool = c == 95
		if not (is_lower or is_digit or is_underscore):
			return false
	return true


# True when `parent` is null or is a valid Node that is not the mod itself.
static func _can_parent(child: Node, parent: Node) -> bool:
	if parent == null:
		return false
	if not is_instance_valid(parent):
		return false
	if parent == child:
		return false
	return true
