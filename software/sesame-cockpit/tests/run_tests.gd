extends SceneTree
## Headless tests: godot --headless --path . -s tests/run_tests.gd
## Exits with code 1 if any check fails.

var _failures := 0
var _checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_mjpeg_parser()
	_test_camera_rotation()
	_test_drive_logic()
	_test_gimbal_for_head()
	_test_camera_host()
	await _test_levers()
	await _test_robot_rig()
	await _test_main_scene()
	await _test_floating_screen()
	_test_hand_fist()
	_test_glove_plate()
	await _test_glove_no_coplanar_faces()
	await _test_hand_grab()
	await _test_button_press()
	await _test_screen_unobstructed()
	print("%d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(condition: bool, what: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		printerr("FAIL: ", what)


func near(a: float, b: float, what: String, epsilon := 1e-3) -> void:
	check(absf(a - b) <= epsilon, "%s: %s != %s" % [what, a, b])


func _part(jpeg: PackedByteArray) -> PackedByteArray:
	var header := "\r\n--sesameframe\r\nContent-Type: image/jpeg\r\nContent-Length: %d\r\n\r\n" \
		% jpeg.size()
	var bytes := header.to_ascii_buffer()
	bytes.append_array(jpeg)
	return bytes


func _test_mjpeg_parser() -> void:
	# JPEG-like payloads with NULs and bytes that look like boundaries.
	var first := PackedByteArray([0xFF, 0xD8, 0, 1, 2, 13, 10, 45, 45, 0xFF, 0xD9])
	var second := PackedByteArray([0xFF, 0xD8])
	for i in 5000:
		second.append((i * 37) % 256)
	var stream := _part(first)
	stream.append_array(_part(second))
	for chunk_size in [1, 7, 64, 4096, stream.size()]:
		var parser := MjpegParser.new()
		var frames: Array[PackedByteArray] = []
		var at := 0
		while at < stream.size():
			frames.append_array(parser.push(stream.slice(at, at + chunk_size)))
			at += chunk_size
		check(frames.size() == 2, "mjpeg: 2 frames with %d-byte chunks, got %d" % [chunk_size, frames.size()])
		if frames.size() == 2:
			check(frames[0] == first and frames[1] == second, "mjpeg: frame bytes, chunk %d" % chunk_size)
	# esp_http_server chunked framing: every part header and every JPEG is
	# its own chunk ("<hex>\r\n" + data + "\r\n"), as the robot sends it.
	var chunked := PackedByteArray()
	for payload in [first, second, first]:
		var header := _part(payload).slice(0, _part(payload).size() - payload.size())
		for piece in [header, payload]:
			chunked.append_array(("%x\r\n" % piece.size()).to_ascii_buffer())
			chunked.append_array(piece)
			chunked.append_array("\r\n".to_ascii_buffer())
	for chunk_size in [1, 3, 50, 1000, chunked.size()]:
		var parser := MjpegParser.new()
		var frames: Array[PackedByteArray] = []
		var at := 0
		while at < chunked.size():
			frames.append_array(parser.push(chunked.slice(at, at + chunk_size)))
			at += chunk_size
		check(frames.size() == 3 and frames[0] == first and frames[1] == second and frames[2] == first,
			"mjpeg: chunked framing with %d-byte pieces, got %d frames" % [chunk_size, frames.size()])
	# Garbage before the first part is skipped.
	var parser := MjpegParser.new()
	var noisy := PackedByteArray()
	for i in 300:
		noisy.append(0x41)
	noisy.append_array(_part(first))
	check(parser.push(noisy).size() == 1, "mjpeg: resync after garbage")


func _test_camera_rotation() -> void:
	check(MjpegStream.DEFAULT_QUARTER_TURNS == 3, "camera: defaults to 90 deg counter-clockwise")
	var image := Image.create(4, 2, false, Image.FORMAT_RGB8)
	image.fill(Color.BLACK)
	image.set_pixel(0, 0, Color.RED)
	MjpegStream.rotate_image(image, 3)
	check(image.get_size() == Vector2i(2, 4), "camera: 90 deg CCW swaps dimensions")
	check(image.get_pixel(0, 3).is_equal_approx(Color.RED), "camera: top-left moves to bottom-left")
	MjpegStream.rotate_image(image, 1)
	check(image.get_size() == Vector2i(4, 2), "camera: 90 deg CW restores dimensions")
	check(image.get_pixel(0, 0).is_equal_approx(Color.RED), "camera: 90 deg CW restores pixel")

	var cover := CockpitBuilder.cover_uv(Vector2(480, 640), CockpitBuilder.SCREEN_SIZE)
	near((cover["scale"] as Vector3).x, 1.0, "cover uv: portrait width fills")
	near((cover["scale"] as Vector3).y, 9.0 / 16.0, "cover uv: portrait height crops to 4:3")
	near((cover["offset"] as Vector3).y, 7.0 / 32.0, "cover uv: portrait crop centred")
	var same := CockpitBuilder.cover_uv(Vector2(640, 480), CockpitBuilder.SCREEN_SIZE)
	check(same["scale"] == Vector3.ONE and same["offset"] == Vector3.ZERO,
		"cover uv: matching aspect keeps full frame")


func _test_drive_logic() -> void:
	check(DriveLogic.move_for(0, 0) == "stop", "drive: centered stops")
	check(DriveLogic.move_for(0.3, 0) == "stop", "drive: throttle deadzone")
	check(DriveLogic.move_for(0.6, 0) == "forward", "drive: forward")
	check(DriveLogic.move_for(-0.6, 0.2) == "backward", "drive: backward")
	check(DriveLogic.move_for(0, 0.7) == "right", "drive: right")
	check(DriveLogic.move_for(0, -0.7) == "left", "drive: left")
	check(DriveLogic.move_for(0.9, 0.6) == "forward", "drive: larger deflection wins")
	check(DriveLogic.move_for(0.6, -0.9) == "left", "drive: turn wins when larger")


func _test_gimbal_for_head() -> void:
	check(DriveLogic.gimbal_for_head(Basis.IDENTITY) == Vector2i(90, 90), "head: straight ahead")
	check(DriveLogic.gimbal_for_head(Basis(Vector3.UP, deg_to_rad(30))) == Vector2i(120, 90),
		"head: 30 deg left pans left")
	check(DriveLogic.gimbal_for_head(Basis(Vector3.UP, deg_to_rad(-40))) == Vector2i(50, 90),
		"head: 40 deg right")
	check(DriveLogic.gimbal_for_head(Basis(Vector3.RIGHT, deg_to_rad(20))) == Vector2i(90, 110),
		"head: 20 deg up tilts up")
	var both := Basis(Vector3.UP, deg_to_rad(25)) * Basis(Vector3.RIGHT, deg_to_rad(-15))
	check(DriveLogic.gimbal_for_head(both) == Vector2i(115, 75), "head: left and down")
	# Head roll does not move the gimbal.
	var rolled := Basis(Vector3.BACK, deg_to_rad(30))
	check(DriveLogic.gimbal_for_head(rolled) == Vector2i(90, 90), "head: roll ignored")


func _test_levers() -> void:
	var parent := Node3D.new()
	parent.position = Vector3(1, 2, 3)
	parent.rotation_degrees = Vector3(0, 90, 0)
	root.add_child(parent)
	var throttle := GrabLever.new()
	throttle.tilt_dir = Vector3.FORWARD
	throttle.position = Vector3(0.1, 0.5, 0)
	parent.add_child(throttle)
	var stick := GrabLever.new()
	stick.tilt_dir = Vector3.RIGHT
	stick.max_angle_deg = 25.0
	stick.position = Vector3(-0.1, 0.5, 0)
	parent.add_child(stick)
	await process_frame

	var pivot := throttle.global_position
	var to_global := parent.global_transform.basis
	# Hand 15 degrees forward of upright: half of the 30 degree travel.
	var hand := pivot + to_global * Vector3(0, 0.2, -0.2 * tan(deg_to_rad(15)))
	near(throttle.value_for_hand(hand), 0.5, "throttle: 15 deg forward")
	hand = pivot + to_global * Vector3(0, 0.2, 0.2)
	near(throttle.value_for_hand(hand), -1.0, "throttle: clamps back")
	hand = stick.global_position + to_global * Vector3(0.2 * tan(deg_to_rad(10)), 0.2, 0)
	near(stick.value_for_hand(hand), 0.4, "stick: 10 deg right")

	# Full deflection tilts the handle the same way.
	throttle.value = 1.0
	throttle._apply()
	var local_handle: Vector3 = parent.global_transform.affine_inverse() * throttle.handle_position() - throttle.position
	check(local_handle.z < -0.05, "throttle: handle moves forward, got %s" % local_handle)
	stick.value = 1.0
	stick._apply()
	local_handle = parent.global_transform.affine_inverse() * stick.handle_position() - stick.position
	check(local_handle.x > 0.05, "stick: handle moves right, got %s" % local_handle)

	# Grab, follow, release and spring back.
	var hand_node := Node3D.new()
	root.add_child(hand_node)
	hand_node.global_position = Vector3(50, 50, 50)
	check(not throttle.try_grab(hand_node), "throttle: too far to grab")
	throttle.value = 0.0
	throttle._apply()
	hand_node.global_position = throttle.handle_position()
	check(throttle.try_grab(hand_node), "throttle: grab at handle")
	hand_node.global_position = pivot + to_global * Vector3(0, 0.2, -0.2 * tan(deg_to_rad(15)))
	await process_frame
	near(throttle.value, 0.5, "throttle: follows the hand", 0.02)
	throttle.release(hand_node)
	for i in 30:
		await process_frame
	near(throttle.value, 0.0, "throttle: springs back", 0.01)
	parent.queue_free()
	hand_node.queue_free()


func _test_robot_rig() -> void:
	var rig := RobotRig.new()
	root.add_child(rig)
	await process_frame
	var names := rig.joint_names()
	names.sort()
	check(names == ["L1", "L2", "L3", "L4", "R1", "R2", "R3", "R4"], "rig: 8 joints, got %s" % [names])
	# Stand angles (robot_pose.dart standPose) leave the rest pose unchanged.
	var node: Node3D = rig.model.find_child("Joint_R1", true, false)
	var rest := node.transform.basis
	rig.set_angles([135, 45, 45, 135, 0, 180, 0, 180])
	rig.snap()
	check(node.transform.basis.is_equal_approx(rest), "rig: stand pose is the rest pose")
	rig.set_angles([165, -1, 45, 135, 0, 180, 0, 180])
	rig.snap()
	near(rig.angle("R1"), 165, "rig: R1 target")
	near(rig.angle("R2"), 45, "rig: -1 keeps the angle")
	var expected := rest * Basis(Vector3.UP, deg_to_rad(30))
	check(node.transform.basis.is_equal_approx(expected), "rig: R1 rotates about local +Y")
	rig.queue_free()


func _test_main_scene() -> void:
	var main: Node3D = load("res://main.tscn").instantiate()
	root.add_child(main)
	for i in 10:
		await process_frame
	check(not main.xr_mode, "main: desktop mode without a headset")
	check(main.cockpit.throttle != null and main.cockpit.stick != null, "main: levers built")
	check(main.link.move == "stop", "main: idle controls stop")
	# A hand grabs the throttle and pushes it fully forward, then lets go.
	var throttle: GrabLever = main.cockpit.throttle
	var hand := Node3D.new()
	root.add_child(hand)
	hand.global_position = throttle.handle_position()
	check(throttle.try_grab(hand), "main: grab the throttle")
	hand.global_position = throttle.global_position + Vector3(0, 0.15, -0.15)
	for i in 5:
		await process_frame
	check(main.link.move == "forward", "main: throttle forward walks, got %s" % main.link.move)
	throttle.release(hand)
	for i in 30:
		await process_frame
	check(main.link.move == "stop", "main: released throttle stops, got %s" % main.link.move)
	var stick: GrabLever = main.cockpit.stick
	hand.global_position = stick.handle_position()
	check(stick.try_grab(hand), "main: grab the turn stick")
	hand.global_position = stick.global_position + Vector3(-0.15, 0.15, 0)
	for i in 5:
		await process_frame
	check(main.link.move == "left", "main: stick left turns left, got %s" % main.link.move)
	stick.release(hand)
	hand.queue_free()
	main.queue_free()
	await process_frame


## Nothing opaque may sit between the pilot's eyes and the camera screen.
## Rays go from both eyes to a grid over the picture; every opaque cockpit
## mesh except the giant robot outside gets a collision shape.
func _test_screen_unobstructed() -> void:
	var main: Node3D = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var picture: MeshInstance3D = main.find_child("Picture", true, false)
	var giant: Node = main.find_child("GiantRobot", true, false)
	for node in main.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh == picture or giant.is_ancestor_of(mesh) or mesh.has_meta("see_through"):
			continue
		var material := mesh.material_override as BaseMaterial3D
		if material != null and material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			continue
		mesh.create_trimesh_collision()
	await physics_frame
	await physics_frame
	var space := main.get_world_3d().direct_space_state
	var size := (picture.mesh as QuadMesh).size
	var blocked: Dictionary = {}
	for eye_x in [-0.032, 0.032]:
		var eye := Vector3(eye_x, CockpitBuilder.EYE_HEIGHT, 0)
		for ix in 7:
			for iy in 5:
				var local := Vector3((ix / 6.0 - 0.5) * size.x * 0.96, (iy / 4.0 - 0.5) * size.y * 0.96, 0)
				var target := picture.global_transform * local
				# Stop just short of the picture so it does not count.
				var query := PhysicsRayQueryParameters3D.create(eye, eye.lerp(target, 0.99))
				var hit := space.intersect_ray(query)
				if not hit.is_empty():
					var hit_node: Node = hit.collider.get_parent()
					blocked[hit_node.name] = blocked.get(hit_node.name, 0) + 1
	check(blocked.is_empty(), "screen: view blocked by %s" % [blocked])
	main.queue_free()
	await process_frame


func _test_camera_host() -> void:
	var robot := {"currentCommand": "stop", "camera": true}
	check(RobotLink.camera_host_for(robot, "192.168.1.23") == "192.168.1.23",
		"camera on the robot streams from the robot")
	var module := {"currentCommand": "stop", "camera": true, "camIp": "192.168.1.40"}
	check(RobotLink.camera_host_for(module, "192.168.1.23") == "192.168.1.40",
		"ESP32-CAM module streams from its own address")
	var offline := {"currentCommand": "stop", "camera": false, "camIp": ""}
	check(RobotLink.camera_host_for(offline, "192.168.1.23") == "",
		"offline module never falls back to the robot")


## Head-look on: the camera screen floats straight ahead of the eyes, level
## and facing them. Off: it glides back home and stops drawing on top.
func _test_floating_screen() -> void:
	var eye := Vector3(0, CockpitBuilder.EYE_HEIGHT, 0)
	var ahead := CockpitBuilder.floating_screen(Transform3D(Basis(), eye))
	check(ahead.origin.is_equal_approx(eye + Vector3(0, 0, -CockpitBuilder.SCREEN_DISTANCE)),
		"floating screen: straight ahead, got %s" % ahead.origin)
	# Turned 90 degrees left, looking 30 degrees up, head rolled 20 degrees.
	var head := Basis.from_euler(Vector3(deg_to_rad(30), deg_to_rad(90), deg_to_rad(20)))
	var floating := CockpitBuilder.floating_screen(Transform3D(head, eye))
	var forward := -head.z
	check(floating.origin.is_equal_approx(eye + forward * CockpitBuilder.SCREEN_DISTANCE),
		"floating screen: follows yaw and pitch, got %s" % floating.origin)
	near((-floating.basis.z).dot(forward), 1.0, "floating screen: faces the eyes")
	near(floating.basis.x.y, 0.0, "floating screen: stays level when the head rolls")

	var main: Node3D = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var screen: Node3D = main.cockpit.screen
	var home := screen.global_transform
	var head_node: Camera3D = main._head
	head_node.rotation_degrees = Vector3(20, 60, 0)
	main._toggle_head_look()
	for i in 60:
		await process_frame
	var target := CockpitBuilder.floating_screen(head_node.global_transform)
	check(screen.global_position.distance_to(target.origin) < 0.02,
		"floating screen: reaches the eyes' view, %s vs %s" % [screen.global_position, target.origin])
	check(main.cockpit.screen_material.no_depth_test, "floating screen: drawn on top while floating")
	main._toggle_head_look()
	for i in 120:
		await process_frame
	check(screen.global_transform.is_equal_approx(home), "floating screen: back home after head-look off")
	check(not main.cockpit.screen_material.no_depth_test, "floating screen: depth test restored at home")
	main.queue_free()
	await process_frame


func _hand_with_tips(distance: float) -> Array[Vector3]:
	var joints: Array[Vector3] = []
	joints.resize(XRHandTracker.HAND_JOINT_MAX)
	joints.fill(Vector3.ZERO)
	for tip in HandInput.CURL_TIPS:
		joints[tip] = Vector3(0, 0, -distance)
	return joints


## A fist closes below CLOSED and only opens again above OPEN.
func _test_hand_fist() -> void:
	near(HandInput.curl(_hand_with_tips(0.09)), 0.09, "hand: curl is the mean tip distance")
	check(not HandInput.is_fist(0.09, false), "hand: open hand is not a fist")
	check(HandInput.is_fist(0.04, false), "hand: closed hand is a fist")
	check(not HandInput.is_fist(0.07, false), "hand: half-closed does not grab yet")
	check(HandInput.is_fist(0.07, true), "hand: half-open keeps holding")
	check(not HandInput.is_fist(0.09, true), "hand: opening releases")


## A bare hand grabs the throttle like a controller (main._set_grip), and
## the head-look button lights while head-look is on.
func _test_hand_grab() -> void:
	var main: Node3D = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var hand := Node3D.new()
	root.add_child(hand)
	main._gripping[hand] = false
	var throttle: GrabLever = main.cockpit.throttle
	hand.global_position = throttle.handle_position()
	main._set_grip(hand, true)
	check(throttle.holder == hand, "hand grab: fist on the handle takes the throttle")
	hand.global_position = throttle.global_position + Vector3(0, 0.15, -0.15)
	for i in 5:
		await process_frame
	check(main.link.move == "forward", "hand grab: pushing walks, got %s" % main.link.move)
	main._set_grip(hand, false)
	check(throttle.holder == null, "hand grab: opening the hand lets go")
	var far := Node3D.new()
	root.add_child(far)
	main._gripping[far] = false
	far.global_position = throttle.handle_position() + Vector3(0, 0.5, 0)
	main._set_grip(far, true)
	check(throttle.holder == null and main.cockpit.stick.holder == null,
		"hand grab: a fist away from the levers grabs nothing")

	var cap: StandardMaterial3D = main.cockpit._head_look_cap
	var dim := cap.emission_energy_multiplier
	main._toggle_head_look()
	check(cap.emission_energy_multiplier > dim, "head-look button lights when on")
	main._toggle_head_look()
	near(cap.emission_energy_multiplier, dim, "head-look button dims when off")
	hand.queue_free()
	far.queue_free()
	main.queue_free()
	await process_frame


## Pressed console buttons sink and glow, then spring back up.
func _test_button_press() -> void:
	var main: Node3D = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	for button: Node3D in [main.cockpit.wave_button, main.cockpit.head_look_button]:
		var cap := button.get_node("Cap") as MeshInstance3D
		var material := cap.material_override as StandardMaterial3D
		var rest := cap.position.y
		var glow := material.emission_energy_multiplier
		main.cockpit.press_button(button, true)
		await create_timer(0.15).timeout
		check(cap.position.y < rest - 0.01, "%s: cap sinks when pressed" % button.name)
		check(material.emission_energy_multiplier > glow, "%s: glows when pressed" % button.name)
		main.cockpit.press_button(button, false)
		await create_timer(0.5).timeout
		near(cap.position.y, rest, "%s: cap springs back" % button.name)
		near(material.emission_energy_multiplier, glow, "%s: glow settles" % button.name)
	main.queue_free()
	await process_frame


## Each finger bone gets an armour plate as long as the bone, lying along it
## and lifted towards the back of the hand.
func _test_glove_plate() -> void:
	var from := Vector3(0.1, 1.0, -0.3)
	var to := from + Vector3(0, 0, -0.04)
	var plate := HandInput.bone_plate(from, to, 0.02, Vector3.UP)
	var mid := (from + to) / 2.0 + Vector3.UP * HandInput.PLATE_LIFT
	check(plate.origin.is_equal_approx(mid), "glove: plate centred on the bone, %s" % plate.origin)
	near(plate.basis.z.length(), 0.04 * 0.92, "glove: plate as long as the bone")
	near(plate.basis.x.length(), 0.02, "glove: plate as wide as the finger")
	near(plate.basis.z.normalized().dot(Vector3.BACK), 1.0, "glove: plate lies along the bone")
	near(plate.basis.y.normalized().dot(Vector3.UP), 1.0, "glove: plate faces the back of the hand")
	var straight_up := HandInput.bone_plate(from, from + Vector3(0, 0.03, 0), 0.02, Vector3.UP)
	check(straight_up.basis.determinant() > 0.0, "glove: bone along the hand's up still has a plate")

	# Hand orientation comes from joint positions only, so it cannot twist.
	var points: Array[Vector3] = []
	points.resize(XRHandTracker.HAND_JOINT_MAX)
	points.fill(Vector3.ZERO)
	points[XRHandTracker.HAND_JOINT_WRIST] = Vector3(0, 0, 0.05)
	points[XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL] = Vector3(0, 0, -0.04)
	# Right hand palm down: index towards -X, little finger towards +X.
	points[XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL] = Vector3(-0.02, 0, -0.035)
	points[XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_PROXIMAL] = Vector3(0.035, 0, -0.03)
	var right := HandInput.hand_frame(points, false)
	near(right.basis.y.dot(Vector3.UP), 1.0, "glove: right hand back faces up")
	near(right.basis.z.dot(Vector3.BACK), 1.0, "glove: +Z runs back to the wrist")
	# The mirror image is a left hand, also palm down.
	for joint in points.size():
		points[joint].x = -points[joint].x
	near(HandInput.hand_frame(points, true).basis.y.dot(Vector3.UP), 1.0,
		"glove: left hand back faces up")


## Overlapping glove parts must not share a face plane: coplanar faces
## z-fight, which flickered on the back of the hand in the headset.
func _test_glove_no_coplanar_faces() -> void:
	var glove := HandInput.new(&"/user/hand_tracker/right")
	root.add_child(glove)
	await process_frame
	for group: Node3D in [glove._back, glove._cuff]:
		var boxes: Array[AABB] = []
		for node in group.get_children():
			var mesh := (node as MeshInstance3D).mesh as BoxMesh
			boxes.append(AABB(node.position - mesh.size / 2.0, mesh.size))
		for i in boxes.size():
			for j in range(i + 1, boxes.size()):
				_check_not_coplanar(boxes[i], boxes[j], "glove part %d/%d" % [i, j])
	glove.queue_free()
	await process_frame


func _check_not_coplanar(a: AABB, b: AABB, what: String) -> void:
	for axis in 3:
		# The faces can only meet if the boxes overlap on the other two axes.
		var overlap := true
		for other in 3:
			if other != axis:
				overlap = overlap and a.position[other] < b.end[other] - 1e-4 \
					and b.position[other] < a.end[other] - 1e-4
		if not overlap:
			continue
		for plane_a in [a.position[axis], a.end[axis]]:
			for plane_b in [b.position[axis], b.end[axis]]:
				check(absf(plane_a - plane_b) > 5e-4,
					"%s: coplanar faces on axis %d at %.4f" % [what, axis, plane_a])
