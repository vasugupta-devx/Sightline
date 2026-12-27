extends Node
## Dev-only renderer memory attribution probe (excluded from export).
##
## Windowed Forward+ only — boots res://main.tscn, then switches renderer features off one at a
## time and prints the RenderingServer memory counters after each step, so the video/texture
## memory can be attributed to specific features:
##   godot --path godot res://tests/mem_probe.tscn
## It never touches user data and exits on its own.

const PREWARM_MAX_FRAMES := 600

var _main: Node = null


func _ready() -> void:
	await _run()


func _stat(label: String) -> void:
	var vmem: float = float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED)) / 1048576.0
	var tex: float = float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)) / 1048576.0
	var buf: float = float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED)) / 1048576.0
	print("MEM %-20s texture_mb=%.1f buffer_mb=%.1f video_mb=%.1f static_mb=%.1f" % [
		label, tex, buf, vmem, float(OS.get_static_memory_usage()) / 1048576.0])


func _frames(n: int) -> void:
	for i in range(n):
		await get_tree().process_frame


func _first(node: Node, type_name: String) -> Node:
	var found: Array = node.find_children("*", type_name, true, false)
	if found.is_empty():
		return null
	return found[0]


func _run() -> void:
	_main = (load("res://main.tscn") as PackedScene).instantiate()
	add_child(_main)
	var frames: int = 0
	while _main.get_node_or_null("ShaderPrewarm") != null and frames < PREWARM_MAX_FRAMES:
		await get_tree().process_frame
		frames += 1
	await _frames(4)
	_stat("baseline")

	var we: WorldEnvironment = _first(_main, "WorldEnvironment") as WorldEnvironment
	if we != null and we.environment != null:
		var env: Environment = we.environment
		env.glow_enabled = false
		await _frames(4)
		_stat("glow_off")
		env.ssao_enabled = false
		await _frames(4)
		_stat("ssao_off")
		env.fog_enabled = false
		await _frames(4)
		_stat("fog_off")
		env.background_mode = Environment.BG_COLOR
		env.sky = null
		await _frames(4)
		_stat("sky_off")
	else:
		print("MEM no WorldEnvironment found")

	var lights: Array = _main.find_children("*", "DirectionalLight3D", true, false)
	for l in lights:
		var dl: DirectionalLight3D = l as DirectionalLight3D
		if dl != null and dl.shadow_enabled:
			dl.shadow_enabled = false
	await _frames(4)
	_stat("shadow_off")

	var vp: Viewport = get_viewport()
	vp.msaa_3d = Viewport.MSAA_DISABLED
	await _frames(4)
	_stat("msaa_off")
	vp.scaling_3d_scale = 0.5
	await _frames(4)
	_stat("render_scale_0.5")

	_main.queue_free()
	await _frames(6)
	_stat("main_freed")
	print("MEM PROBE DONE")
	get_tree().quit(0)
