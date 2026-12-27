extends Node
## Dev-only probe (excluded from export): repeats "start drill -> inject 100-count synthetic
## mouse motion" so a dropped first motion after mouse capture can be studied.
##   godot --path godot res://tests/aim_probe.tscn

const DRILL := "01_static_grid_acquisition"
const SNAP_YAW := 12


func _ready() -> void:
	await _run()


func _frames(n: int) -> void:
	for i in range(n):
		await get_tree().process_frame


func _run() -> void:
	var main: Node = (load("res://main.tscn") as PackedScene).instantiate()
	add_child(main)
	var frames: int = 0
	while main.get_node_or_null("ShaderPrewarm") != null and frames < 600:
		await get_tree().process_frame
		frames += 1
	await _frames(4)
	var shell: Node = main.get_node("AppShell")
	var runner: Node = get_node("/root/Services").get("runner")
	var drops: int = 0
	for i in range(12):
		shell.emit_signal("drill_requested", DRILL, "tac_fps")
		await _frames(3)
		var mm0: int = int(Input.mouse_mode)
		var yaw0: float = (runner.call("get_snapshot") as PackedFloat32Array)[SNAP_YAW]
		var mm := InputEventMouseMotion.new()
		mm.position = Vector2(960.0, 540.0)
		mm.relative = Vector2(100.0, 0.0)
		mm.screen_relative = Vector2(100.0, 0.0)
		Input.parse_input_event(mm)
		var trace: String = ""
		for f in range(4):
			await get_tree().process_frame
			trace += " f%d(pending=%.0f yaw=%.3f)" % [f, float(main.get("_pending_dx")),
				(runner.call("get_snapshot") as PackedFloat32Array)[SNAP_YAW] - yaw0]
		var yaw1: float = (runner.call("get_snapshot") as PackedFloat32Array)[SNAP_YAW]
		var dy: float = yaw1 - yaw0
		if absf(dy) < 1e-4:
			drops += 1
		print("AIM i=%d mode_before=%d dyaw=%.4f active=%s%s" % [
			i, mm0, dy, str(main.get("_active")), trace])
		main.call("_exit_drill")
		await _frames(2)
	print("AIM PROBE drops=%d/12" % drops)
	get_tree().quit(0)
