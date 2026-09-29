class_name CockpitBuilder
extends RefCounted
## Builds the cockpit: a glass pod on the back of a giant Sesame robot
## (models/sesame_robot.glb scaled 60x, legs mirroring the real servos),
## with the camera screen ahead, the throttle lever on the left console, the
## turn stick on the right, an emergency-stop button, a status panel and a
## small hologram of the robot.
##
## Units are metres. The pilot sits at the origin looking along -Z with the
## eyes about EYE_HEIGHT above the cockpit floor (y = 0).

const EYE_HEIGHT := 1.2
## The pod's glass sphere; the floor disc closes its lower half.
const POD_RADIUS := 2.2
## Giant robot: 60x the real 13 cm robot, top cover under the pod floor.
const GIANT_SCALE := 60.0
## Height of the model's top cover and its x offset (robot is not centered).
const MODEL_TOP := 0.091988
const MODEL_CENTER_X := -0.002383
const HOLOGRAM_SCALE := 1.6

# Built nodes the cockpit logic needs.
var screen_material: StandardMaterial3D
var screen_label: Label3D
var status_label: Label3D
var hint_label: Label3D
var throttle: GrabLever
var stick: GrabLever
var estop: Node3D
var giant: RobotRig
var hologram: RobotRig

var _font: SystemFont


func build(root: Node3D) -> void:
	_font = SystemFont.new()
	# CJK-capable system fonts on Quest (Android), macOS, Windows and Linux.
	_font.font_names = PackedStringArray([
		"Noto Sans CJK SC", "Noto Sans SC", "PingFang SC", "Microsoft YaHei",
		"Source Han Sans SC", "sans-serif"])
	_environment(root)
	_ground_and_robot(root)
	_pod(root)
	_dashboard(root)
	_screen(root)
	_consoles(root)
	_seat(root)


# --- Materials and primitives ---------------------------------------------

static func mat(color: Color, metallic := 0.2, roughness := 0.6,
		emission := Color.BLACK, emission_energy := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.metallic = metallic
	m.roughness = roughness
	if emission_energy > 0.0:
		m.emission_enabled = true
		m.emission = emission
		m.emission_energy_multiplier = emission_energy
	return m


static func glow(color: Color, energy := 1.5) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = color * energy
	return m


func _add(parent: Node3D, mesh: Mesh, position: Vector3, material: Material,
		rotation_deg := Vector3.ZERO, name := "") -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.position = position
	node.rotation_degrees = rotation_deg
	node.material_override = material
	if not name.is_empty():
		node.name = name
	parent.add_child(node)
	return node


func _box(parent: Node3D, size: Vector3, position: Vector3, material: Material,
		rotation_deg := Vector3.ZERO) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	return _add(parent, mesh, position, material, rotation_deg)


func _cylinder(parent: Node3D, radius: float, height: float, position: Vector3,
		material: Material, rotation_deg := Vector3.ZERO) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = 32
	return _add(parent, mesh, position, material, rotation_deg)


func _ring(parent: Node3D, radius: float, thickness: float, position: Vector3,
		material: Material, rotation_deg := Vector3.ZERO) -> MeshInstance3D:
	var mesh := TorusMesh.new()
	mesh.inner_radius = radius - thickness / 2.0
	mesh.outer_radius = radius + thickness / 2.0
	mesh.rings = 96
	mesh.ring_segments = 8
	return _add(parent, mesh, position, material, rotation_deg)


func _label(parent: Node3D, text: String, position: Vector3, font_size := 32,
		rotation_deg := Vector3.ZERO, color := Color(0.75, 0.95, 1.0)) -> Label3D:
	var label := Label3D.new()
	label.text = text
	label.font = _font
	label.font_size = font_size
	label.pixel_size = 0.0012
	label.outline_size = 0
	label.modulate = color
	label.position = position
	label.rotation_degrees = rotation_deg
	label.shaded = false
	parent.add_child(label)
	return label


# --- Parts ----------------------------------------------------------------

func _environment(root: Node3D) -> void:
	var sky_material := ProceduralSkyMaterial.new()
	sky_material.sky_top_color = Color(0.22, 0.38, 0.62)
	sky_material.sky_horizon_color = Color(0.62, 0.7, 0.78)
	sky_material.ground_horizon_color = Color(0.45, 0.47, 0.5)
	sky_material.ground_bottom_color = Color(0.2, 0.21, 0.23)
	var sky := Sky.new()
	sky.sky_material = sky_material
	var environment := Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.ambient_light_energy = 0.7
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var world := WorldEnvironment.new()
	world.environment = environment
	root.add_child(world)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, -35, 0)
	sun.light_energy = 1.1
	root.add_child(sun)

	var cabin := OmniLight3D.new()
	cabin.position = Vector3(0, 2.0, -0.3)
	cabin.omni_range = 3.5
	cabin.light_energy = 0.6
	cabin.light_color = Color(1.0, 0.93, 0.85)
	root.add_child(cabin)


func _ground_and_robot(root: Node3D) -> void:
	var ground_y := -MODEL_TOP * GIANT_SCALE - 0.04
	# Grid texture so the ground reads at any distance.
	var image := Image.create(64, 64, false, Image.FORMAT_RGB8)
	image.fill(Color(0.3, 0.32, 0.3))
	for i in 64:
		for line in [0, 1]:
			image.set_pixel(i, line, Color(0.45, 0.5, 0.48))
			image.set_pixel(line, i, Color(0.45, 0.5, 0.48))
	image.generate_mipmaps()
	var ground_material := mat(Color.WHITE, 0.0, 0.95)
	ground_material.albedo_texture = ImageTexture.create_from_image(image)
	ground_material.uv1_scale = Vector3(100, 100, 1)
	var plane := PlaneMesh.new()
	plane.size = Vector2(400, 400)
	_add(root, plane, Vector3(0, ground_y, 0), ground_material, Vector3.ZERO, "Ground")

	giant = RobotRig.new()
	giant.name = "GiantRobot"
	giant.scale = Vector3.ONE * GIANT_SCALE
	giant.position = Vector3(-MODEL_CENTER_X * GIANT_SCALE, ground_y, 0)
	root.add_child(giant)


func _pod(root: Node3D) -> void:
	var metal := mat(Color(0.18, 0.2, 0.23), 0.7, 0.35)
	var floor_mesh := CylinderMesh.new()
	floor_mesh.top_radius = POD_RADIUS
	floor_mesh.bottom_radius = POD_RADIUS * 0.9
	floor_mesh.height = 0.12
	floor_mesh.radial_segments = 64
	_add(root, floor_mesh, Vector3(0, -0.06, 0), metal, Vector3.ZERO, "PodFloor")
	# Deck plate and a glowing edge ring.
	_cylinder(root, 1.2, 0.01, Vector3(0, 0.005, -0.2), mat(Color(0.26, 0.28, 0.3), 0.5, 0.5))
	_ring(root, POD_RADIUS - 0.03, 0.04, Vector3(0, 0.01, 0), glow(Color(0.2, 0.8, 1.0), 1.2))

	var glass := StandardMaterial3D.new()
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.albedo_color = Color(0.55, 0.8, 1.0, 0.07)
	glass.metallic = 0.4
	glass.roughness = 0.05
	glass.cull_mode = BaseMaterial3D.CULL_DISABLED
	var dome := SphereMesh.new()
	dome.radius = POD_RADIUS
	dome.height = POD_RADIUS * 2.0
	dome.radial_segments = 64
	dome.rings = 32
	_add(root, dome, Vector3.ZERO, glass, Vector3.ZERO, "Canopy")

	# Canopy frame: cross arches only. A front-to-back spine would run down
	# the middle of the view in front of the screen (tests check the view).
	var frame := mat(Color(0.3, 0.33, 0.36), 0.8, 0.3)
	for z in [-1.1, 0.7, 1.5]:
		_ring(root, sqrt(POD_RADIUS * POD_RADIUS - z * z), 0.06, Vector3(0, 0, z), frame,
			Vector3(90, 0, 0)).name = "CanopyArch"


func _dashboard(root: Node3D) -> void:
	var body := mat(Color(0.14, 0.15, 0.17), 0.6, 0.45)
	var trim := glow(Color(0.2, 0.8, 1.0), 1.0)
	_box(root, Vector3(1.6, 0.72, 0.45), Vector3(0, 0.36, -0.95), body)

	# Slanted top panel facing the pilot, carrying the controls below.
	var panel := _box(root, Vector3(1.6, 0.05, 0.55), Vector3(0, 0.76, -0.82),
		mat(Color(0.1, 0.11, 0.13), 0.4, 0.5), Vector3(20, 0, 0))
	_box(panel, Vector3(1.6, 0.012, 0.012), Vector3(0, 0.03, 0.27), trim)

	status_label = _label(panel, "", Vector3(-0.42, 0.03, 0.02), 30, Vector3(-90, 0, 0))
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	status_label.width = 520
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	# Emergency stop: a red mushroom on a yellow collar, poked by hand.
	estop = Node3D.new()
	estop.name = "EmergencyStop"
	estop.position = Vector3(0, 0.025, 0.1)
	panel.add_child(estop)
	_cylinder(estop, 0.075, 0.03, Vector3(0, 0.015, 0), mat(Color(0.95, 0.75, 0.1), 0.2, 0.5))
	_cylinder(estop, 0.02, 0.04, Vector3(0, 0.05, 0), mat(Color(0.2, 0.2, 0.2)))
	var cap := SphereMesh.new()
	cap.radius = 0.055
	cap.height = 0.06
	_add(estop, cap, Vector3(0, 0.075, 0),
		mat(Color(0.85, 0.08, 0.06), 0.1, 0.35, Color(0.9, 0.1, 0.05), 0.4))
	_label(panel, "急停", Vector3(0, 0.03, 0.2), 28, Vector3(-90, 0, 0), Color(1, 0.85, 0.3))

	# Hologram of the robot on a glowing pedestal, right of the screen.
	var pedestal := Node3D.new()
	pedestal.position = Vector3(0.5, 0.82, -0.88)
	root.add_child(pedestal)
	_cylinder(pedestal, 0.13, 0.02, Vector3.ZERO, glow(Color(0.2, 0.8, 1.0), 0.8))
	var holo_material := StandardMaterial3D.new()
	holo_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	holo_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	holo_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	holo_material.albedo_color = Color(0.25, 0.85, 1.0, 0.55)
	holo_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	hologram = RobotRig.new(holo_material)
	hologram.name = "Hologram"
	hologram.scale = Vector3.ONE * HOLOGRAM_SCALE
	hologram.position = Vector3(-MODEL_CENTER_X * HOLOGRAM_SCALE, 0.01, 0)
	pedestal.add_child(hologram)


func _screen(root: Node3D) -> void:
	var mount := Node3D.new()
	mount.name = "CameraScreen"
	mount.position = Vector3(0, 1.38, -1.6)
	mount.rotation_degrees = Vector3(6, 0, 0)
	root.add_child(mount)
	var frame := mat(Color(0.12, 0.13, 0.15), 0.7, 0.35)
	_box(mount, Vector3(1.42, 1.1, 0.06), Vector3(0, 0, -0.035), frame)
	# Arms down to the dashboard.
	for x in [-0.62, 0.62]:
		_box(mount, Vector3(0.05, 0.6, 0.05), Vector3(x, -0.72, -0.05), frame)
	_box(mount, Vector3(1.42, 0.012, 0.01), Vector3(0, 0.556, 0),
		glow(Color(0.2, 0.8, 1.0), 1.0))

	screen_material = StandardMaterial3D.new()
	screen_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	screen_material.albedo_color = Color(0.03, 0.05, 0.06)
	var quad := QuadMesh.new()
	# The OV2640 stream is 4:3.
	quad.size = Vector2(1.28, 0.96)
	_add(mount, quad, Vector3.ZERO, screen_material, Vector3.ZERO, "Picture")

	screen_label = _label(mount, "NO SIGNAL", Vector3(0, 0, 0.01), 64)
	hint_label = _label(mount, "", Vector3(0, -0.53, 0.0), 22, Vector3.ZERO,
		Color(0.6, 0.75, 0.8))
	_label(mount, "SESAME · 小蛛驾驶舱", Vector3(0, 0.6, 0), 36)


func _consoles(root: Node3D) -> void:
	var body := mat(Color(0.14, 0.15, 0.17), 0.6, 0.45)
	var top := mat(Color(0.09, 0.1, 0.11), 0.4, 0.5)
	var slot := mat(Color(0.02, 0.02, 0.02), 0.0, 0.9)
	var trim := glow(Color(0.2, 0.8, 1.0), 1.0)
	for side in [-1.0, 1.0]:
		var x: float = 0.42 * side
		_box(root, Vector3(0.26, 0.62, 0.6), Vector3(x, 0.31, -0.28), body)
		_box(root, Vector3(0.28, 0.02, 0.62), Vector3(x, 0.63, -0.28), top)
		_box(root, Vector3(0.28, 0.01, 0.01), Vector3(x, 0.645, 0.03), trim)

	# Left: throttle lever in a fore-aft slot, forward walks forward.
	_box(root, Vector3(0.04, 0.012, 0.3), Vector3(-0.42, 0.645, -0.28), slot)
	throttle = GrabLever.new()
	throttle.name = "Throttle"
	throttle.tilt_dir = Vector3.FORWARD
	throttle.max_angle_deg = 30.0
	throttle.handle_height = 0.2
	throttle.position = Vector3(-0.42, 0.64, -0.28)
	root.add_child(throttle)
	var metal := mat(Color(0.6, 0.62, 0.65), 0.9, 0.25)
	_cylinder(throttle, 0.012, 0.2, Vector3(0, 0.1, 0), metal)
	_box(throttle, Vector3(0.13, 0.035, 0.045), Vector3(0, 0.2, 0),
		mat(Color(0.15, 0.15, 0.16), 0.2, 0.7))
	_box(throttle, Vector3(0.02, 0.036, 0.046), Vector3(0.05, 0.2, 0),
		mat(Color(0.2, 0.8, 1.0), 0.2, 0.4, Color(0.2, 0.8, 1.0), 0.6))
	_label(root, "前进 ▲", Vector3(-0.42, 0.652, -0.5), 26, Vector3(-90, 0, 0))
	_label(root, "▼ 后退", Vector3(-0.42, 0.652, -0.05), 26, Vector3(-90, 0, 0))
	_label(root, "推杆", Vector3(-0.42, 0.45, 0.021), 30)

	# Right: turn stick in a rubber boot, tilt left/right to turn.
	_cylinder(root, 0.06, 0.03, Vector3(0.42, 0.65, -0.28), mat(Color(0.05, 0.05, 0.05), 0.0, 0.95))
	stick = GrabLever.new()
	stick.name = "TurnStick"
	stick.tilt_dir = Vector3.RIGHT
	stick.max_angle_deg = 25.0
	stick.handle_height = 0.19
	stick.position = Vector3(0.42, 0.65, -0.28)
	root.add_child(stick)
	_cylinder(stick, 0.014, 0.16, Vector3(0, 0.08, 0), metal)
	var grip := CapsuleMesh.new()
	grip.radius = 0.028
	grip.height = 0.11
	_add(stick, grip, Vector3(0, 0.19, 0), mat(Color(0.15, 0.15, 0.16), 0.2, 0.7))
	_cylinder(stick, 0.01, 0.012, Vector3(0, 0.25, 0), mat(Color(0.85, 0.1, 0.08)))
	_label(root, "◀ 左转        右转 ▶", Vector3(0.42, 0.652, -0.08), 26, Vector3(-90, 0, 0))
	_label(root, "转向", Vector3(0.42, 0.45, 0.021), 30)



func _seat(root: Node3D) -> void:
	var cushion := mat(Color(0.2, 0.22, 0.26), 0.0, 0.85)
	var frame := mat(Color(0.25, 0.27, 0.3), 0.8, 0.3)
	_cylinder(root, 0.07, 0.37, Vector3(0, 0.185, 0.32), frame)
	_box(root, Vector3(0.55, 0.1, 0.5), Vector3(0, 0.42, 0.32), cushion)
	_box(root, Vector3(0.55, 0.8, 0.1), Vector3(0, 0.86, 0.6), cushion, Vector3(-12, 0, 0))
	_box(root, Vector3(0.3, 0.2, 0.08), Vector3(0, 1.36, 0.7), cushion, Vector3(-12, 0, 0))
