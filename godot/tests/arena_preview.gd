extends Node3D
## Dev-only arena preview + perf probe (not part of the exported game; tests/* is excluded).
##
## Windowed:
##   godot --path godot res://tests/arena_preview.tscn -- --out=C:/tmp/preview --ext=png
## Optional args (after `--`):
##   --out=DIR        output directory for screenshots (default: user://arena_preview)
##   --ext=png|jpg    image format (default png)
##   --resize=WxH     downscale saved images (default: native window size)
##   --arenas=a,b,c   subset of: tac_site_a,long_lane_arena,cqb_duel_box,vertical_arena,default
##   --frames=N       settle frames before each screenshot (default 24)
##   --fps=MS         measure FPS for MS milliseconds per arena (default 2500, 0 = skip)
##   --targets=0|1    show sample targets (default 1)
##   --tag=NAME       prefix for saved image names (e.g. before / after)
##   --backdrop=K     backdrop mood: a key from OTLWorldEnv.BACKDROP_ORDER, a comma list,
##                    or "all" (one screenshot per backdrop; file suffix _<key>). Default:
##                    the built-in dusk backdrop with no override.
##   --pom=N          parallax occlusion mapping march layers (1 = off; default: shader default).
##   --refl=0|1       fit the arena reflection probe (default 1).
##   --ssr=0|1        override screen-space reflections (default: environment default).
##   --vol=0|1        override volumetric fog (default: environment default).
##   --yaw=DEG        extra camera yaw (degrees) relative to the arena spawn view.
##   --pitch=DEG      extra camera pitch (degrees, positive = look up).
##
## For every arena it prints one `PREVIEW <arena> ...` line with draw calls, primitives,
## objects, static memory, VRAM and (if measured) avg / p50 / 1% low FPS.

const EYE_HEIGHT := 1.65
const VFOV_100HFOV_16_9 := 67.74

var _out_dir: String = "user://arena_preview"
var _ext: String = "png"
var _resize: Vector2i = Vector2i.ZERO
var _arenas: Array[String] = ["tac_site_a", "long_lane_arena", "cqb_duel_box", "vertical_arena", "default"]
var _frames: int = 24
var _fps_ms: int = 2500
var _show_targets: bool = true
var _tag: String = "preview"
var _backdrops: Array[String] = []
var _pom_layers: int = -1
var _use_probe: bool = true
var _use_ssr: int = -1
var _use_vol: int = -1
var _yaw_deg: float = 0.0
var _pitch_deg: float = 0.0

var _rig: OTLLightingRig = null
var _camera: Camera3D = null
var _arena: Node3D = null
var _targets: Array[OTLTargetVisual] = []


func _ready() -> void:
	_parse_args()
	if _pom_layers >= 0:
		OTLMapMaterials.set_pom_quality(_pom_layers, 1.0 if _pom_layers > 1 else 0.0)
	DirAccess.make_dir_recursive_absolute(_out_dir)

	_rig = OTLLightingRig.new()
	_rig.name = "LightingRig"
	add_child(_rig)

	_camera = Camera3D.new()
	_camera.name = "PreviewCamera"
	_camera.keep_aspect = Camera3D.KEEP_HEIGHT
	_camera.fov = VFOV_100HFOV_16_9
	_camera.near = 0.05
	_camera.far = 400.0
	_camera.current = true
	add_child(_camera)

	_run()


func _parse_args() -> void:
	for arg in OS.get_cmdline_user_args():
		var a: String = str(arg)
		if a.begins_with("--out="):
			_out_dir = a.trim_prefix("--out=")
		elif a.begins_with("--ext="):
			_ext = a.trim_prefix("--ext=").to_lower()
		elif a.begins_with("--resize="):
			var parts: PackedStringArray = a.trim_prefix("--resize=").to_lower().split("x")
			if parts.size() == 2:
				_resize = Vector2i(int(parts[0]), int(parts[1]))
		elif a.begins_with("--arenas="):
			_arenas.clear()
			for id in a.trim_prefix("--arenas=").split(","):
				var s: String = str(id).strip_edges()
				if not s.is_empty():
					_arenas.append(s)
		elif a.begins_with("--frames="):
			_frames = maxi(1, int(a.trim_prefix("--frames=")))
		elif a.begins_with("--fps="):
			_fps_ms = maxi(0, int(a.trim_prefix("--fps=")))
		elif a.begins_with("--targets="):
			_show_targets = a.trim_prefix("--targets=") != "0"
		elif a.begins_with("--tag="):
			_tag = a.trim_prefix("--tag=")
		elif a.begins_with("--pom="):
			_pom_layers = maxi(1, int(a.trim_prefix("--pom=")))
		elif a.begins_with("--refl="):
			_use_probe = a.trim_prefix("--refl=") != "0"
		elif a.begins_with("--ssr="):
			_use_ssr = 1 if a.trim_prefix("--ssr=") != "0" else 0
		elif a.begins_with("--vol="):
			_use_vol = 1 if a.trim_prefix("--vol=") != "0" else 0
		elif a.begins_with("--yaw="):
			_yaw_deg = float(a.trim_prefix("--yaw="))
		elif a.begins_with("--pitch="):
			_pitch_deg = float(a.trim_prefix("--pitch="))
		elif a.begins_with("--backdrop="):
			_backdrops.clear()
			var raw: String = a.trim_prefix("--backdrop=").strip_edges().to_lower()
			if raw == "all":
				for k in OTLWorldEnv.BACKDROP_ORDER:
					_backdrops.append(str(k))
			else:
				for k in raw.split(","):
					var s: String = str(k).strip_edges()
					if OTLWorldEnv.BACKDROPS.has(s):
						_backdrops.append(s)
					elif not s.is_empty():
						push_warning("arena_preview: unknown backdrop '%s' ignored" % s)
	if _ext != "jpg" and _ext != "jpeg":
		_ext = "png"


func _run() -> void:
	await get_tree().process_frame
	await get_tree().process_frame

	for arena_id in _arenas:
		await _preview_arena(arena_id)

	await get_tree().process_frame
	print("PREVIEW DONE")
	get_tree().quit(0)


func _preview_arena(arena_id: String) -> void:
	_clear_arena()
	_rig.apply_arena_profile(arena_id)
	_arena = OTLMapLoader.load_map(arena_id)
	_arena.name = "Arena"
	add_child(_arena)
	var spawn: Transform3D = _arena.get_spawn_transform()
	var eye := Vector3(spawn.origin.x, spawn.origin.y + EYE_HEIGHT, spawn.origin.z)
	if _use_probe:
		_rig.fit_reflection_probe(_arena, eye)
	if _use_ssr >= 0:
		_rig.get_world_env().set_ssr(_use_ssr == 1)
	if _use_vol >= 0:
		_rig.get_world_env().set_volumetric_fog(_use_vol == 1)
	var view_basis: Basis = spawn.basis
	if absf(_yaw_deg) > 0.001 or absf(_pitch_deg) > 0.001:
		view_basis = spawn.basis * Basis.from_euler(Vector3(deg_to_rad(_pitch_deg), deg_to_rad(_yaw_deg), 0.0))
	_camera.global_transform = Transform3D(view_basis, eye)

	if _show_targets:
		_place_sample_targets(arena_id)

	var keys: Array[String] = _backdrops.duplicate()
	if keys.is_empty():
		keys.append("")
	for bg in keys:
		if not bg.is_empty():
			_rig.apply_backdrop(bg)
		var suffix: String = ("_" + bg) if not bg.is_empty() else ""

		# Settle: pipeline compiles, radiance map, shadow cascades.
		for i in _frames:
			await get_tree().process_frame

		await RenderingServer.frame_post_draw
		_save_shot("%s_%s%s" % [_tag, arena_id, suffix])

		var dc: int = int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
		var prim: int = int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))
		var objs: int = int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME))
		var vmem: float = float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED)) / 1048576.0
		var tex: float = float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)) / 1048576.0
		var buf: float = float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED)) / 1048576.0
		var smem: float = float(OS.get_static_memory_usage()) / 1048576.0

		var fps_text: String = "fps_avg=0.0 fps_p50=0.0 fps_1pct_low=0.0"
		if _fps_ms > 0 and DisplayServer.get_name() != "headless":
			fps_text = await _measure_fps(_fps_ms)

		var active_bg: String = _rig.get_backdrop() if not bg.is_empty() else ("(default)" if _rig != null else "?")
		print("PREVIEW %s draw_calls=%d primitives=%d objects=%d static_mb=%.1f vram_mb=%.1f texture_mb=%.1f buffer_mb=%.1f backdrop=%s %s window=%dx%d" % [
			arena_id, dc, prim, objs, smem, vmem, tex, buf, active_bg, fps_text,
			int(get_viewport().get_visible_rect().size.x), int(get_viewport().get_visible_rect().size.y),
		])


func _measure_fps(ms: int) -> String:
	var prev_mode: int = DisplayServer.window_get_vsync_mode()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	# Settle after toggling vsync (swapchain rebuild).
	var settle_until: int = Time.get_ticks_msec() + 250
	while Time.get_ticks_msec() < settle_until:
		await get_tree().process_frame

	var start_us: int = Time.get_ticks_usec()
	var last_us: int = start_us
	var times_ms: Array[float] = []
	var dc_max: int = 0
	var prim_max: int = 0
	var window_us: int = ms * 1000
	while Time.get_ticks_usec() - start_us < window_us:
		await get_tree().process_frame
		var now_us: int = Time.get_ticks_usec()
		times_ms.append(float(now_us - last_us) / 1000.0)
		last_us = now_us
		dc_max = maxi(dc_max, int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)))
		prim_max = maxi(prim_max, int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)))
	DisplayServer.window_set_vsync_mode(prev_mode)

	var n: int = times_ms.size()
	if n == 0:
		return "fps_avg=0.0 fps_p50=0.0 fps_1pct_low=0.0"
	times_ms.sort()
	var total_ms: float = 0.0
	for t in times_ms:
		total_ms += t
	var avg_fps: float = float(n) * 1000.0 / maxf(total_ms, 0.001)
	var p50: float = times_ms[n / 2]
	var p99: float = times_ms[mini(n - 1, int(floor(float(n) * 0.99)))]
	print("PREVIEW FPS %s frames=%d dc_max=%d prim_max=%d" % [_arena.get_map_id() if _arena != null else "?", n, dc_max, prim_max])
	return "fps_avg=%.1f fps_p50=%.1f fps_1pct_low=%.1f fps_dc_max=%d fps_prim_max=%d" % [
		avg_fps, 1000.0 / maxf(p50, 0.001), 1000.0 / maxf(p99, 0.001), dc_max, prim_max,
	]


func _place_sample_targets(arena_id: String) -> void:
	# A shared spread: three targets at 8-12 m plus two far ones at 30 / 50 m (long lane only).
	var spots: Array = []
	if arena_id == "long_lane_arena":
		spots = [
			[Vector3(-3.2, 1.7, -10.0), 0.35, 0, 1.0, false, false],
			[Vector3(2.6, 2.0, -20.0), 0.35, 1, 0.55, false, false],
			[Vector3(-1.8, 1.6, -30.0), 0.40, 2, 1.0, true, false],
			[Vector3(4.4, 1.9, -50.0), 0.45, 3, 1.0, false, false],
			[Vector3(0.6, 1.8, -14.0), 0.35, 4, 0.8, false, true],
		]
	else:
		spots = [
			[Vector3(-3.0, 1.7, -9.0), 0.35, 0, 1.0, false, false],
			[Vector3(1.6, 2.0, -11.0), 0.35, 1, 0.55, false, false],
			[Vector3(3.8, 1.5, -7.5), 0.40, 2, 1.0, true, false],
			[Vector3(-0.6, 2.4, -12.5), 0.35, 3, 1.0, false, true],
		]
	for s in spots:
		var vis := OTLTargetVisual.new()
		add_child(vis)
		vis.configure(float(s[1]), int(s[2]))
		vis.apply_view(s[0], float(s[1]), float(s[3]), true, bool(s[4]), bool(s[5]))
		_targets.append(vis)


func _clear_arena() -> void:
	for t in _targets:
		if is_instance_valid(t):
			t.queue_free()
	_targets.clear()
	if _arena != null and is_instance_valid(_arena):
		remove_child(_arena)
		_arena.queue_free()
	_arena = null


func _save_shot(base_name: String) -> void:
	var img: Image = get_viewport().get_texture().get_image()
	if img == null:
		return
	if _resize.x > 0 and _resize.y > 0 and (img.get_width() != _resize.x or img.get_height() != _resize.y):
		img.resize(_resize.x, _resize.y, Image.INTERPOLATE_LANCZOS)
	var path: String = "%s/%s.%s" % [_out_dir, base_name, _ext]
	var err: int = OK
	if _ext == "png":
		err = img.save_png(path)
	else:
		err = img.save_jpg(path, 0.9)
	print("PREVIEW SHOT %s %s (%dx%d) err=%d" % [base_name, path, img.get_width(), img.get_height(), err])
