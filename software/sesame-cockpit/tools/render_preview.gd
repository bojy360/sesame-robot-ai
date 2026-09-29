extends SceneTree
## Renders preview images of the cockpit (needs a display, not --headless):
##   godot --xr-mode off -s tools/render_preview.gd -- --out=DIR [--screen=IMAGE]
## --screen shows a still (e.g. a /capture photo from the robot) on the
## camera screen. Writes pilot.png, overview.png, left.png and right.png.

const VIEWS := {
	"pilot": {"pos": Vector3(0, 1.2, 0), "look": Vector2(0, -6), "fov": 95.0},
	"overview": {"pos": Vector3(-0.95, 1.45, -1.25), "look": Vector2(-145, -22), "fov": 80.0},
	"left": {"pos": Vector3(0.05, 1.2, 0.05), "look": Vector2(48, -22), "fov": 90.0},
	"right": {"pos": Vector3(-0.05, 1.2, 0.05), "look": Vector2(-48, -26), "fov": 90.0},
}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var out := "user://preview"
	var screen := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.substr(6)
		elif arg.begins_with("--screen="):
			screen = arg.substr(9)
	DirAccess.make_dir_recursive_absolute(out)
	root.size = Vector2i(1920, 1080)
	var main: Node3D = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	# Freeze networking so the preview does not depend on a robot.
	main.link.set_process(false)
	main.video.set_process(false)
	if not screen.is_empty():
		main.video.texture.set_image(Image.load_from_file(screen))
		main.video.has_frame = true
	main.cockpit.status_label.text = "● 已连接 192.168.31.226\n画面　画面正常 · 15 fps\n驾驶　停止\n机器人　站立\n云台　水平 90° 俯仰 90° · 头控开"
	main.set_process(false)
	main._update_screen()
	for view_name in VIEWS:
		var view: Dictionary = VIEWS[view_name]
		var head: Camera3D = main._head
		head.position = view.pos
		head.rotation_degrees = Vector3(view.look.y, view.look.x, 0)
		head.fov = view.fov
		for i in 30:
			await process_frame
		var image := root.get_texture().get_image()
		image.save_png(out.path_join(view_name + ".png"))
		print("wrote ", out.path_join(view_name + ".png"))
	quit()
