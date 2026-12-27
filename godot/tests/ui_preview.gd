extends Node
## Dev-only UI preview harness (not part of the exported game; tests/* is excluded).
##
## Boots the real main.tscn (shell + world) and saves a screenshot of each AppShell screen:
##   godot --path godot res://tests/ui_preview.tscn -- --out=C:/tmp/ui --tag=before
## Optional args (after `--`):
##   --out=DIR          output directory (default: user://ui_preview)
##   --tag=NAME         filename prefix (default: ui)
##   --screens=a,b,c    subset of: hub, calibrator, analytics, settings (default all)
##   --frames=N         settle frames before each screenshot (default 14)
##   --code=OTL1-…      after the Settings shot, paste this code into Import code,
##                      import it, screenshot settings_import, then restore settings.cfg
##
## The player's user://settings.cfg is backed up before boot and restored on exit.

const DB_PATH := "user://ui_preview_telemetry.db"
const SETTINGS_PATH := "user://settings.cfg"

var _out_dir: String = "user://ui_preview"
var _tag: String = "ui"
var _screens: Array[String] = ["hub", "calibrator", "analytics", "settings"]
var _frames: int = 14
var _code: String = ""
var _settings_backup: PackedByteArray = PackedByteArray()
var _settings_existed: bool = false

var _main: Node = null
var _shell: Control = null


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		var a: String = str(arg)
		if a.begins_with("--out="):
			_out_dir = a.trim_prefix("--out=")
		elif a.begins_with("--tag="):
			_tag = a.trim_prefix("--tag=")
		elif a.begins_with("--frames="):
			_frames = maxi(2, int(a.trim_prefix("--frames=")))
		elif a.begins_with("--screens="):
			_screens.clear()
			for id in a.trim_prefix("--screens=").split(","):
				var s: String = str(id).strip_edges()
				if not s.is_empty():
					_screens.append(s)
		elif a.begins_with("--code="):
			_code = a.trim_prefix("--code=").strip_edges()
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_run()


func _run() -> void:
	# Back up user://settings.cfg so the import demo can never change the player's settings.
	_settings_existed = FileAccess.file_exists(SETTINGS_PATH)
	if _settings_existed:
		_settings_backup = FileAccess.get_file_as_bytes(SETTINGS_PATH)
	# Isolate telemetry so the player's real user://telemetry.db is never opened or written.
	OS.set_environment("OTL_DB_PATH", DB_PATH)
	for suffix in ["", "-wal", "-shm", "-journal"]:
		if FileAccess.file_exists(DB_PATH + suffix):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(DB_PATH + suffix))
	var scene: PackedScene = load("res://main.tscn")
	_main = scene.instantiate()
	add_child(_main)
	_shell = _main.get_node_or_null("AppShell") as Control
	var guard: int = 0
	while _main.get_node_or_null("ShaderPrewarm") != null and guard < 600:
		await get_tree().process_frame
		guard += 1
	for i in _frames:
		await get_tree().process_frame

	for screen in _screens:
		if _shell == null:
			break
		_shell.call("show_screen", screen)
		for i in _frames:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		_shot(screen)
		if screen == "settings":
			_scroll_settings_to_bottom()
			for i in _frames:
				await get_tree().process_frame
			await RenderingServer.frame_post_draw
			_shot("settings_bottom")
			if not _code.is_empty():
				await _demo_code_import()

	print("PREVIEW UI DONE window=%dx%d content_scale=%.4f oversampling=%s" % [
		int(get_viewport().get_visible_rect().size.x), int(get_viewport().get_visible_rect().size.y),
		get_window().content_scale_factor, str(get_viewport().oversampling),
	])
	# Close the telemetry bridge and remove the isolated preview DB before quitting.
	if _main != null and _main.has_method("_exit_tree"):
		var svc: Node = get_node_or_null("/root/Services")
		var telemetry: Node = null
		if svc != null:
			telemetry = svc.get("telemetry") as Node
		if telemetry != null:
			if bool(telemetry.call("is_open")):
				telemetry.call("flush")
				telemetry.call("close")
	_main.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	for suffix in ["", "-wal", "-shm", "-journal"]:
		if FileAccess.file_exists(DB_PATH + suffix):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(DB_PATH + suffix))
	OS.set_environment("OTL_DB_PATH", "")
	_restore_settings()
	get_tree().quit(0)


func _scroll_settings_to_bottom() -> void:
	if _shell == null:
		return
	var settings: Node = _shell.get("_settings")
	if settings == null:
		return
	for child in settings.get_children():
		if child is ScrollContainer:
			var sc: ScrollContainer = child as ScrollContainer
			sc.scroll_vertical = int(sc.get_v_scroll_bar().max_value)
			return


func _restore_settings() -> void:
	if _settings_existed:
		var f: FileAccess = FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
		if f != null:
			f.store_buffer(_settings_backup)
			f.close()
	elif FileAccess.file_exists(SETTINGS_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS_PATH))


func _demo_code_import() -> void:
	if _shell == null:
		return
	var settings: Node = _shell.get("_settings")
	if settings == null:
		return
	var edit: LineEdit = settings.get("_code_edit") as LineEdit
	if edit == null:
		print("PREVIEW UI CODE DEMO skipped: _code_edit missing")
		return
	for child in settings.get_children():
		if child is ScrollContainer:
			(child as ScrollContainer).scroll_vertical = 0
	edit.text = _code
	settings.call("_on_code_import")
	for i in _frames:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	_shot("settings_import")
	var status: Label = settings.get("_code_status") as Label
	var export_edit: LineEdit = settings.get("_code_export_edit") as LineEdit
	print("PREVIEW UI CODE status=%s export=%s" % [status.text if status != null else "?", export_edit.text if export_edit != null else "?"])


func _shot(base_name: String) -> void:
	var img: Image = get_viewport().get_texture().get_image()
	if img == null:
		return
	var path: String = "%s/%s_%s.png" % [_out_dir, _tag, base_name]
	var err: int = img.save_png(path)
	print("PREVIEW UI SHOT %s %s (%dx%d) err=%d" % [base_name, path, img.get_width(), img.get_height(), err])
