extends SceneTree
## Link test against a mock robot on 127.0.0.1 (API on 8080, stream on 8081):
##   godot --headless --xr-mode off -s tests/link_test.gd
## Uses and then deletes user://cockpit.cfg (the saved robot address).
## Mock: a small HTTP server answering /api/status, /api/drive, /api/gimbal
## on 8080 and a chunked MJPEG /stream on 8081, like the firmware.

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var config := ConfigFile.new()
	config.set_value("robot", "ip", "127.0.0.1")
	config.save(RobotLink.CONFIG_PATH)
	var link := RobotLink.new()
	link.http_port = 8080
	var video := MjpegStream.new()
	video.port = 8081
	root.add_child(link)
	root.add_child(video)
	link.robot_found.connect(video.start)
	var failures := 0
	if not await _wait(func(): return link.state == RobotLink.State.CONNECTED, 5.0):
		printerr("FAIL: robot not found"); failures += 1
	link.set_drive("forward")
	await _wait(func(): return false, 1.0)
	link.aim_gimbal(Vector2i(100, 95))
	await _wait(func(): return false, 0.3)
	link.aim_gimbal(Vector2i(110, 96))
	await _wait(func(): return false, 0.3)
	link.set_drive("stop")
	await _wait(func(): return false, 0.8)
	if link.status.get("currentCommand") != "stop":
		printerr("FAIL: status after stop: ", link.status); failures += 1
	if link.status.get("joints", []).size() != 8:
		printerr("FAIL: joints missing"); failures += 1
	if not await _wait(func(): return video.has_frame, 3.0):
		printerr("FAIL: no video frame: ", video.state_text); failures += 1
	await _wait(func(): return false, 1.0)
	print("video: %s, %d fps, %s" % [video.state_text, video.fps, video.texture.get_size()])
	DirAccess.remove_absolute(ProjectSettings.globalize_path(RobotLink.CONFIG_PATH))
	print("link test done, %d failed" % failures)
	quit(1 if failures > 0 else 0)


func _wait(done: Callable, seconds: float) -> bool:
	var until := Time.get_ticks_msec() + int(seconds * 1000)
	while Time.get_ticks_msec() < until:
		if done.call():
			return true
		await process_frame
	return done.call()
