extends Node3D
## Sesame VR cockpit (Meta Quest 3, OpenXR).
##
## Left hand: grab the throttle lever (grip) or push the left thumbstick to
## walk forward/backward. Right hand: grab the turn stick or push the right
## thumbstick to turn. A toggles head-look (the camera gimbal follows your
## head and the camera screen floats in front of your eyes; off, both go
## back to their home positions), X re-centers the view, B/Y or poking the red button stops the
## robot. Releasing the controls always stops it: the levers spring back.
##
## Without a headset (OpenXR not available) it runs on the desktop for
## testing: W/S walk, A/D turn, right mouse drag looks around, H head-look,
## Space emergency stop.

const GRIP_ON := 0.6
const GRIP_OFF := 0.35
const STICK_DEADZONE := 0.2
## Hand distance to the e-stop cap that presses it, and to re-arm it.
const ESTOP_REACH := 0.08
const ESTOP_REARM := 0.16
const STATUS_PERIOD := 0.2
const MOUSE_SENSITIVITY := 0.15
## How fast the camera screen catches up with the head (1/s): quick enough to
## feel attached, smooth enough to hide tracking jitter.
const SCREEN_FOLLOW_RATE := 18.0

const XR_HINT := "左手：握推杆或左摇杆 前进/后退　右手：握操纵杆或右摇杆 转向\nA 头控云台　X 视角回正　B/Y 或拍红色按钮 急停"
const DESKTOP_HINT := "W/S 前进/后退　A/D 转向　右键拖动 看四周\nH 头控云台　空格 急停（未检测到 VR 头显，桌面测试模式）"

var cockpit := CockpitBuilder.new()
var link := RobotLink.new()
var video := MjpegStream.new()
var xr_mode := false
var head_look := false

var _origin: XROrigin3D
var _head: Camera3D
var _left: XRController3D
var _right: XRController3D
var _gripping := {}
var _estop_armed := true
var _status_timer := 0.0
var _flash_text := ""
var _flash_until_ms := 0
## The camera screen is drawn over the cockpit (while it floats or returns).
var _screen_on_top := false
var _mouse_look := Vector2.ZERO


func _ready() -> void:
	cockpit.build(self)
	link.name = "RobotLink"
	add_child(link)
	video.name = "Video"
	add_child(video)
	link.robot_found.connect(_on_robot_found)
	link.camera_changed.connect(_on_camera_changed)

	_origin = XROrigin3D.new()
	add_child(_origin)
	xr_mode = _start_xr()
	if xr_mode:
		# Local reference space: the head starts at the origin, so the origin
		# sits at eye height for a seated pilot whatever the real chair.
		_origin.position.y = CockpitBuilder.EYE_HEIGHT
		_head = XRCamera3D.new()
		_origin.add_child(_head)
		_left = _add_controller(&"left_hand")
		_right = _add_controller(&"right_hand")
	else:
		_head = Camera3D.new()
		_head.position = Vector3(0, CockpitBuilder.EYE_HEIGHT, 0)
		_head.fov = 80
		add_child(_head)
		_head.make_current()
	cockpit.hint_label.text = XR_HINT if xr_mode else DESKTOP_HINT


func _start_xr() -> bool:
	var xr := XRServer.find_interface("OpenXR")
	if xr == null or not xr.is_initialized():
		return false
	get_viewport().use_xr = true
	# The headset paces frames; vsync on the desktop mirror would halve them.
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	if xr.has_signal("session_begun"):
		xr.connect("session_begun", _recenter)
	if xr.has_signal("pose_recentered"):
		xr.connect("pose_recentered", _recenter)
	return true


func _add_controller(tracker: StringName) -> XRController3D:
	var controller := XRController3D.new()
	controller.tracker = tracker
	_origin.add_child(controller)
	var body := BoxMesh.new()
	body.size = Vector3(0.035, 0.03, 0.11)
	var shell := MeshInstance3D.new()
	shell.mesh = body
	shell.material_override = CockpitBuilder.mat(Color(0.12, 0.12, 0.14), 0.3, 0.5)
	controller.add_child(shell)
	var tip := SphereMesh.new()
	tip.radius = 0.012
	tip.height = 0.024
	var light := MeshInstance3D.new()
	light.mesh = tip
	light.position = Vector3(0, 0, -0.06)
	light.material_override = CockpitBuilder.glow(Color(0.2, 0.8, 1.0))
	controller.add_child(light)
	controller.button_pressed.connect(_on_button.bind(controller))
	_gripping[controller] = false
	return controller


func _recenter() -> void:
	XRServer.center_on_hmd(XRServer.RESET_BUT_KEEP_TILT, false)


func _on_robot_found(ip: String) -> void:
	_flash("已连接机器人 %s" % ip)


## The video follows the robot, or its ESP32-CAM module when it has one.
func _on_camera_changed(host: String) -> void:
	if host.is_empty():
		video.stop()
		video.state_text = "摄像头模块未上线"
	else:
		video.start(host)


func _process(delta: float) -> void:
	if xr_mode:
		_xr_input()
	else:
		_desktop_input()
	link.set_drive(DriveLogic.move_for(cockpit.throttle.value, cockpit.stick.value))
	if head_look:
		link.aim_gimbal(DriveLogic.gimbal_for_head(_head.global_transform.basis.orthonormalized()))
	_move_screen(delta)
	_update_screen()
	_status_timer -= delta
	if _status_timer <= 0.0:
		_status_timer = STATUS_PERIOD
		_update_status()


func _xr_input() -> void:
	for hand: XRController3D in [_left, _right]:
		var grip := hand.get_float(&"grip")
		if not _gripping[hand] and grip > GRIP_ON:
			_gripping[hand] = true
			if cockpit.throttle.try_grab(hand) or cockpit.stick.try_grab(hand):
				hand.trigger_haptic_pulse(&"haptic", 0.0, 0.4, 0.08, 0.0)
		elif _gripping[hand] and grip < GRIP_OFF:
			_gripping[hand] = false
			cockpit.throttle.release(hand)
			cockpit.stick.release(hand)
	var left_stick := _left.get_vector2(&"primary")
	var right_stick := _right.get_vector2(&"primary")
	cockpit.throttle.drive_external(left_stick.y, absf(left_stick.y) > STICK_DEADZONE)
	cockpit.stick.drive_external(right_stick.x, absf(right_stick.x) > STICK_DEADZONE)

	var cap := cockpit.estop.global_transform * Vector3(0, 0.075, 0)
	var nearest := minf(_left.global_position.distance_to(cap),
		_right.global_position.distance_to(cap))
	if _estop_armed and nearest < ESTOP_REACH:
		_estop_armed = false
		_emergency_stop()
		for hand: XRController3D in [_left, _right]:
			hand.trigger_haptic_pulse(&"haptic", 0.0, 1.0, 0.2, 0.0)
	elif nearest > ESTOP_REARM:
		_estop_armed = true


func _desktop_input() -> void:
	var throttle := float(Input.is_key_pressed(KEY_W)) - float(Input.is_key_pressed(KEY_S))
	var turn := float(Input.is_key_pressed(KEY_D)) - float(Input.is_key_pressed(KEY_A))
	cockpit.throttle.drive_external(throttle, throttle != 0.0)
	cockpit.stick.drive_external(turn, turn != 0.0)
	_head.rotation_degrees = Vector3(_mouse_look.y, _mouse_look.x, 0)


func _unhandled_input(event: InputEvent) -> void:
	if xr_mode:
		return
	if event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_RIGHT):
		_mouse_look.x = wrapf(_mouse_look.x - event.relative.x * MOUSE_SENSITIVITY, -180, 180)
		_mouse_look.y = clampf(_mouse_look.y - event.relative.y * MOUSE_SENSITIVITY, -80, 80)
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_SPACE:
				_emergency_stop()
			KEY_H:
				_toggle_head_look()


func _on_button(button: String, hand: XRController3D) -> void:
	match button:
		"ax_button":
			if hand == _right:
				_toggle_head_look()
			else:
				_recenter()
				_flash("视角已回正")
		"by_button":
			_emergency_stop()


func _toggle_head_look() -> void:
	head_look = not head_look
	if head_look:
		# Floating in front of the eyes it would sink into the console and
		# the dome, so it is drawn over them until it is back home.
		cockpit.set_screen_on_top(true)
		_screen_on_top = true
	else:
		link.center_gimbal()
	_flash("头控云台：开" if head_look else "头控云台：关，云台回中")


func _emergency_stop() -> void:
	link.emergency_stop()
	_flash("急停！")


func _notification(what: int) -> void:
	# Taking the headset off or opening the system menu pauses the app.
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_WM_CLOSE_REQUEST:
		link.emergency_stop()


func _flash(text: String) -> void:
	_flash_text = text
	_flash_until_ms = Time.get_ticks_msec() + 1500
	_status_timer = 0.0


## Head-look on: the camera screen floats in front of the eyes. Off: it
## glides back to its place above the console.
func _move_screen(delta: float) -> void:
	if not head_look and not _screen_on_top:
		return
	var screen := cockpit.screen
	var home := (screen.get_parent() as Node3D).global_transform * cockpit.screen_home
	var target := CockpitBuilder.floating_screen(_head.global_transform) if head_look else home
	var weight := 1.0 - exp(-SCREEN_FOLLOW_RATE * delta)
	screen.global_transform = screen.global_transform.interpolate_with(target, weight)
	if not head_look and screen.global_position.distance_to(home.origin) < 0.005:
		screen.global_transform = home
		cockpit.set_screen_on_top(false)
		_screen_on_top = false


func _update_screen() -> void:
	if video.has_frame:
		if cockpit.screen_material.albedo_texture != video.texture:
			cockpit.screen_material.albedo_texture = video.texture
			cockpit.screen_material.albedo_color = Color.WHITE
		cockpit.screen_label.visible = false
		return
	cockpit.screen_label.visible = true
	match link.state:
		RobotLink.State.SEARCHING:
			cockpit.screen_label.text = "NO SIGNAL\n" + link.search_text
		_:
			cockpit.screen_label.text = "NO SIGNAL\n" + video.state_text


func _update_status() -> void:
	var status := link.status
	var lines: PackedStringArray = []
	match link.state:
		RobotLink.State.SEARCHING:
			lines.append("○ " + link.search_text)
		RobotLink.State.CONNECTED:
			lines.append("● 已连接 %s" % link.ip)
		RobotLink.State.LOST:
			lines.append("○ 连接中断，正在重连 %s" % link.ip)
	lines.append("画面　%s · %d fps" % [video.state_text, video.fps])
	if link.camera_module:
		var host := link.camera_host if not link.camera_host.is_empty() else "未上线"
		lines.append("摄像头　ESP32-CAM %s" % host)
	lines.append("驾驶　%s" % DriveLogic.label(link.move))
	if not status.is_empty():
		lines.append("机器人　%s" % DriveLogic.label(String(status.get("currentCommand", "-"))))
		var pan := int(status.get("pan", -1))
		var gimbal := "关闭" if pan < 0 else "水平 %d° 俯仰 %d°" % [pan, int(status.get("tilt", -1))]
		lines.append("云台　%s · 头控%s" % [gimbal, "开" if head_look else "关"])
		var joints: Array = status.get("joints", [])
		cockpit.giant.set_angles(joints)
		cockpit.hologram.set_angles(joints)
	if Time.get_ticks_msec() < _flash_until_ms:
		lines.append(">> " + _flash_text)
	cockpit.status_label.text = "\n".join(lines)
