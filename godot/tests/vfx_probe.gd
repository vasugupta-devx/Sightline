extends Node3D
## Dev-only: fires synthetic shots through OTLVfxPool and saves one mid-flight frame so the
## tracer / sparks / ring can be checked visually and for runtime script errors.
## godot --path godot res://tests/vfx_probe.tscn -- --out=C:/tmp/x --ext=png

var _out_dir: String = "user://vfx_probe"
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
	cam.fov = 65.0
	cam.near = 0.05
	cam.far = 100.0
	cam.current = true
	cam.position = Vector3(0.0, 1.65, 3.0)
	add_child(cam)

	var floor_mi := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(12.0, 12.0)
	floor_mi.mesh = plane
	floor_mi.position = Vector3(0.0, 0.0, 0.0)
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.20, 0.21, 0.235)
	floor_mi.material_override = floor_mat
	add_child(floor_mi)

	var pool := OTLVfxPool.new()
	add_child(pool)
	pool.setup(cam)

	for i in 6:
		await get_tree().process_frame

	var fwd := Vector3(0.0, -0.05, -1.0).normalized()
	var muzzle := cam.global_transform.origin + cam.global_transform.basis.x * 0.22 - cam.global_transform.basis.y * 0.16 + fwd * 0.55
	# Left: plain hit ring on the floor. Middle: miss sparks on the floor. Right: headshot ring on a target centre.
	pool.spawn_shot(muzzle, Vector3(-2.2, 0.02, -2.0), false, true, Vector3(-2.2, 0.55, -2.0), Vector3.UP, fwd)
	pool.spawn_shot(muzzle, Vector3(0.0, 0.02, -3.0), false, false, Vector3.ZERO, Vector3.UP, fwd)
	pool.spawn_shot(muzzle, Vector3(2.2, 0.85, -4.0), true, true, Vector3(2.2, 1.2, -4.0), Vector3(0.0, 0.2, 1.0), fwd)

	for i in 3:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	if img != null:
		var path: String = "%s/vfx_probe.%s" % [_out_dir, _ext]
		var err: int = img.save_png(path) if _ext == "png" else img.save_jpg(path, 0.9)
		print("VFX PROBE SHOT %s err=%d" % [path, err])
	pool.reset()
	print("VFX PROBE DONE")
	get_tree().quit(0)
