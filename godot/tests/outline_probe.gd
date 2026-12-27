extends Node3D
## Dev-only: renders a few target spheres close up to verify instance-uniform outline rendering.
## godot --path godot res://tests/outline_probe.tscn -- --out=C:/tmp/x --ext=png

var _out_dir: String = "user://outline_probe"
var _ext: String = "png"


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		var a: String = str(arg)
		if a.begins_with("--out="):
			_out_dir = a.trim_prefix("--out=")
		elif a.begins_with("--ext="):
			_ext = a.trim_prefix("--ext=").to_lower()
	DirAccess.make_dir_recursive_absolute(_out_dir)

	var rig := OTLLightingRig.new()
	add_child(rig)

	var cam := Camera3D.new()
	cam.fov = 55.0
	cam.near = 0.05
	cam.far = 100.0
	cam.current = true
	cam.position = Vector3(0.0, 0.0, 3.0)
	add_child(cam)

	var presets: Array[String] = ["cyan", "magenta", "yellow", "red"]
	for i in presets.size():
		var vis := OTLTargetVisual.new()
		add_child(vis)
		vis.configure(0.35, i)
		vis.apply_view(Vector3((float(i) - 1.5) * 1.0, 0.0, 0.0), 0.35, 1.0, true, false, false)
		# Force one preset per sphere via the per-instance params.
		for part in vis.get_children():
			if part is MeshInstance3D:
				var mi: MeshInstance3D = part as MeshInstance3D
				mi.set_instance_shader_parameter("outline_color", OTLTargetVisual.OUTLINE_PRESETS[presets[i]])
				mi.set_instance_shader_parameter("outline_width", 0.30)
				mi.set_instance_shader_parameter("outline_strength", 3.0)

	for i in 24:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	if img != null:
		var path: String = "%s/probe.%s" % [_out_dir, _ext]
		var err: int = img.save_png(path) if _ext == "png" else img.save_jpg(path, 0.9)
		print("PROBE SHOT %s err=%d" % [path, err])
	print("PROBE DONE")
	get_tree().quit(0)
