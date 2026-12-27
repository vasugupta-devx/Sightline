class_name OTLSensRequest
extends RefCounted
## Shared builder for the ML Sens Optimizer request (`TelemetryNode.sens_report`).
##
## Reads the active aim profile from user://settings.cfg, derives the game targets from
## input_cal.list_games (content/games.toml: yaw, sens range, export command template) and
## returns the report dictionary. The telemetry sessions themselves are filled in by the
## Rust bridge from telemetry.db, so nothing here touches any game.
##
## Safety: trainer telemetry only. No game hooking, memory reading, injection or overlays.

const SETTINGS_PATH := "user://settings.cfg"
const DEFAULT_GAME := "cs2"
const DEFAULT_SENS := 1.0
const DEFAULT_DPI := 800.0
const DEFAULT_YAW := {"valorant": 0.07, "cs2": 0.022}
const EXPORT_GAMES: Array[String] = ["valorant", "cs2"]


## Active aim profile: {game_id, sens, dpi}.
static func aim_profile() -> Dictionary:
	var game_id: String = DEFAULT_GAME
	var sens: float = DEFAULT_SENS
	var dpi: float = DEFAULT_DPI
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) == OK:
		var g: String = str(cfg.get_value("aim", "game_id", DEFAULT_GAME)).strip_edges()
		var s: float = float(cfg.get_value("aim", "sens", DEFAULT_SENS))
		var d: float = float(cfg.get_value("aim", "dpi", DEFAULT_DPI))
		if not g.is_empty():
			game_id = g
		if s > 0.0:
			sens = s
		if d > 0.0:
			dpi = d
	return {"game_id": game_id, "sens": sens, "dpi": dpi}


## Game catalogue rows for the optimizer targets (falls back to nothing -> Rust defaults).
static func targets(input_cal: Node) -> Array:
	var out: Array = []
	if input_cal == null:
		return out
	var raw: Variant = input_cal.call("list_games")
	var data: Dictionary = {}
	if raw is String:
		var parsed: Variant = JSON.parse_string(raw as String)
		if parsed is Dictionary:
			data = parsed as Dictionary
	elif raw is Dictionary:
		data = raw as Dictionary
	var games_value: Variant = data.get("games", [])
	if not (games_value is Array):
		return out
	for entry in (games_value as Array):
		if not (entry is Dictionary):
			continue
		var g: Dictionary = entry
		var id: String = str(g.get("id", ""))
		if not EXPORT_GAMES.has(id):
			continue
		out.append({
			"id": id,
			"label": str(g.get("name", id)),
			"yaw_deg": float(g.get("yaw_deg", 0.022)),
			"sens_min": float(g.get("sens_min", 0.1)),
			"sens_max": float(g.get("sens_max", 10.0)),
			"command_template": str(g.get("export_template", "")),
		})
	return out


static func yaw_for(input_cal: Node, game_id: String) -> float:
	for t in targets(input_cal):
		var td: Dictionary = t as Dictionary
		if str(td.get("id", "")) == game_id:
			return float(td.get("yaw_deg", 0.022))
	return float(DEFAULT_YAW.get(game_id, 0.022))


## Build the request dictionary (without sessions; the bridge injects those).
static func build(input_cal: Node, ab_state: Variant = null, window_sessions: int = 12, history_limit: int = 40) -> Dictionary:
	var profile: Dictionary = aim_profile()
	var game_id: String = str(profile["game_id"])
	var req: Dictionary = {
		"current_sens": float(profile["sens"]),
		"dpi": float(profile["dpi"]),
		"game_id": game_id,
		"yaw_deg": yaw_for(input_cal, game_id),
		"window_sessions": window_sessions,
		"history_limit": history_limit,
		"ads_mult": 1.0,
		"targets": targets(input_cal),
	}
	if ab_state is Dictionary:
		req["ab"] = ab_state
	return req


## Fetch + parse the optimizer report. Empty dictionary when the bridge is offline.
static func fetch(telemetry: Node, input_cal: Node, ab_state: Variant = null) -> Dictionary:
	if telemetry == null:
		return {}
	var req: Dictionary = build(input_cal, ab_state)
	var raw: Variant = telemetry.call("sens_report", JSON.stringify(req))
	if raw is Dictionary:
		return raw as Dictionary
	if raw is String:
		var parsed: Variant = JSON.parse_string(raw as String)
		if parsed is Dictionary:
			return parsed as Dictionary
	return {}


static func display_name(game_id: String, fallback_label: String = "") -> String:
	match game_id:
		"valorant":
			return "VALORANT"
		"cs2":
			return "CS2"
	if not fallback_label.is_empty():
		return fallback_label
	return game_id.to_upper()
