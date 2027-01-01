class_name CockpitBuilder
extends RefCounted
## Builds a mobile-suit style cockpit around the pilot: an all-view monitor
## sphere (see-through, with a panel grid) on the back of a giant Sesame
## robot (models/sesame_robot.glb scaled 60x, legs mirroring the real
## servos), a linear seat on a support arm with the throttle and turn stick
## at the armrest ends, the robot's camera floating ahead in a HUD frame, a
## horseshoe console with the status display, wave button and hologram,
## and side panels with radar and telemetry screens.
##
## Units are metres. The pilot sits at the origin looking along -Z with the
## eyes EYE_HEIGHT above y = 0 (the foot plate). Nothing opaque may sit
## between the eyes and the camera screen (tests/run_tests.gd checks it);
## see-through parts carry the "see_through" meta.

const EYE_HEIGHT := 1.2
## All-view monitor sphere.
const POD_CENTER := Vector3(0, 1.1, 0)
const POD_RADIUS := 2.1
## Giant robot: 60x the real 13 cm robot, its top cover under the sphere.
const GIANT_SCALE := 60.0
const MODEL_TOP := 0.091988
const MODEL_CENTER_X := -0.002383
const HOLOGRAM_SCALE := 1.7
## Hand positions: the grips sit at the front of the armrests.
const LEVER_X := 0.3
const LEVER_Y := 0.66
const LEVER_Z := -0.3
## Button pods beside the pilot at shoulder height, an easy reach sideways
## (the console desk is too far for a poke): wave right, head-look left.
const POD_X := 0.52
const POD_Y := 1.0
const POD_Z := -0.18

const SHADERS := "res://shaders/"
## Distance from the eyes to the camera screen while it follows the head
## (the same as its home position in front of the seat).
const SCREEN_DISTANCE := 1.72
## Camera screen quad dimensions (4:3 landscape).
const SCREEN_SIZE := Vector2(1.6, 1.2)

# Built nodes the cockpit logic needs.
var screen_material: StandardMaterial3D
## The camera screen with its frame and labels, and where it rests.
var screen: Node3D
var screen_home: Transform3D
var _screen_frame: StandardMaterial3D
var _screen_glow: StandardMaterial3D
var screen_label: Label3D
var status_label: Label3D
var hint_label: Label3D
var throttle: GrabLever
var stick: GrabLever
var wave_button: Node3D
## Poke button that toggles head-look (bare hands have no A button).
var head_look_button: Node3D
var _head_look_cap: StandardMaterial3D
var _head_look_on := false
var _wave_cap: StandardMaterial3D
var _button_tweens := {}
var giant: RobotRig
var hologram: RobotRig

var _font: SystemFont
var _white: StandardMaterial3D
var _gunmetal: StandardMaterial3D
var _dark: StandardMaterial3D
var _fabric: StandardMaterial3D
var _blue: StandardMaterial3D
var _red: StandardMaterial3D
var _yellow: StandardMaterial3D
var _chrome: StandardMaterial3D
var _cyan_glow: StandardMaterial3D
var _amber_glow: StandardMaterial3D
var _hazard: StandardMaterial3D
var _grate: StandardMaterial3D


func build(root: Node3D) -> void:
	_font = SystemFont.new()
	# CJK-capable system fonts on Quest (Android), macOS, Windows and Linux.
	_font.font_names = PackedStringArray([
		"Noto Sans CJK SC", "Noto Sans SC", "PingFang SC", "Microsoft YaHei",
		"Source Han Sans SC", "sans-serif"])
	_materials()
	_environment(root)
	_giant_robot(root)
	_monitor_sphere(root)
	_linear_seat(root)
	_controls(root)
	_button_pods(root)
	_front_console(root)
	_side_panels(root)
	_screen(root)


# --- Materials and textures -----------------------------------------------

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


## Panel plating: seams around each tile, a mid seam and corner bolts.
static func panel_texture(base: Color) -> ImageTexture:
	var size := 128
	var image := Image.create(size, size, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var corners: Array[Vector2i] = [Vector2i(8, 8), Vector2i(size - 9, 8), Vector2i(8, size - 9),
		Vector2i(size - 9, size - 9)]
	for y in size:
		for x in size:
			var c := base.darkened(rng.randf() * 0.04)
			if x < 2 or y < 2:
				c = base.darkened(0.45)
			elif x == 2 or y == 2:
				c = base.lightened(0.12)
			elif y == size / 2 and x > 12 and x < size - 12:
				c = base.darkened(0.25)
			for corner in corners:
				if Vector2(x, y).distance_to(Vector2(corner)) < 2.5:
					c = base.darkened(0.35)
			image.set_pixel(x, y, c)
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


## Diagonal yellow and black warning stripes.
static func hazard_texture() -> ImageTexture:
	var image := Image.create(64, 64, false, Image.FORMAT_RGB8)
	for y in 64:
		for x in 64:
			var band := int(floor((x + y) / 16.0)) % 2
			image.set_pixel(x, y, Color(0.95, 0.72, 0.08) if band == 0 else Color(0.06, 0.06, 0.06))
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


## Floor grating: a grid of slots.
static func grate_texture() -> ImageTexture:
	var image := Image.create(64, 64, false, Image.FORMAT_RGB8)
	for y in 64:
		for x in 64:
			var slot := (x % 16) > 3 and (y % 8) > 2
			image.set_pixel(x, y, Color(0.03, 0.03, 0.035) if slot else Color(0.32, 0.33, 0.35))
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


func _plated(base: Color, metallic: float, roughness: float, tiles := 5.0) -> StandardMaterial3D:
	var m := mat(Color.WHITE, metallic, roughness)
	m.albedo_texture = panel_texture(base)
	m.uv1_triplanar = true
	m.uv1_scale = Vector3.ONE * tiles
	return m


func _materials() -> void:
	_white = _plated(Color(0.82, 0.84, 0.86), 0.25, 0.45)
	_gunmetal = _plated(Color(0.2, 0.21, 0.24), 0.7, 0.4)
	_dark = mat(Color(0.07, 0.075, 0.085), 0.5, 0.5)
	_fabric = mat(Color(0.14, 0.16, 0.22), 0.0, 0.92)
	_blue = mat(Color(0.1, 0.25, 0.68), 0.3, 0.4)
	_red = mat(Color(0.78, 0.1, 0.07), 0.2, 0.4)
	_yellow = mat(Color(0.95, 0.74, 0.1), 0.2, 0.45)
	_chrome = mat(Color(0.75, 0.77, 0.8), 0.95, 0.18)
	_cyan_glow = glow(Color(0.25, 0.85, 1.0), 1.4)
	_amber_glow = glow(Color(1.0, 0.6, 0.15), 1.3)
	_hazard = mat(Color.WHITE, 0.1, 0.6)
	_hazard.albedo_texture = hazard_texture()
	_hazard.uv1_triplanar = true
	_hazard.uv1_scale = Vector3.ONE * 8.0
	_grate = mat(Color.WHITE, 0.6, 0.5)
	_grate.albedo_texture = grate_texture()
	_grate.uv1_triplanar = true
	_grate.uv1_scale = Vector3.ONE * 6.0


# --- Primitives -----------------------------------------------------------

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
		material: Material, rotation_deg := Vector3.ZERO, top_radius := -1.0) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius if top_radius < 0.0 else top_radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = 24
	mesh.rings = 1
	return _add(parent, mesh, position, material, rotation_deg)


func _capsule(parent: Node3D, radius: float, height: float, position: Vector3,
		material: Material, rotation_deg := Vector3.ZERO) -> MeshInstance3D:
	var mesh := CapsuleMesh.new()
	mesh.radius = radius
	mesh.height = height
	mesh.radial_segments = 16
	mesh.rings = 6
	return _add(parent, mesh, position, material, rotation_deg)


func _ring(parent: Node3D, radius: float, thickness: float, position: Vector3,
		material: Material, rotation_deg := Vector3.ZERO) -> MeshInstance3D:
	var mesh := TorusMesh.new()
	mesh.inner_radius = radius - thickness / 2.0
	mesh.outer_radius = radius + thickness / 2.0
	mesh.rings = 64
	mesh.ring_segments = 8
	return _add(parent, mesh, position, material, rotation_deg)


## A box of square section [param thickness] from [param from] to [param to].
func _beam(parent: Node3D, from: Vector3, to: Vector3, thickness: float,
		material: Material) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(thickness, thickness, from.distance_to(to))
	var node := _add(parent, mesh, (from + to) / 2.0, material)
	var up := Vector3.UP if absf((to - from).normalized().y) < 0.99 else Vector3.BACK
	node.basis = Basis.looking_at(to - from, up)
	return node


func _screen_quad(parent: Node3D, size: Vector2, position: Vector3, shader_file: String,
		rotation_deg := Vector3.ZERO) -> MeshInstance3D:
	var quad := QuadMesh.new()
	quad.size = size
	var material := ShaderMaterial.new()
	material.shader = load(SHADERS + shader_file)
	return _add(parent, quad, position, material, rotation_deg)


## A bank of lit and unlit buttons as one MultiMesh (one draw call).
func _buttons(parent: Node3D, position: Vector3, rotation_deg: Vector3, cols: int,
		rows: int, pitch := 0.034, seed := 1) -> void:
	var cap := BoxMesh.new()
	cap.size = Vector3(0.022, 0.012, 0.022)
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = cap
	multimesh.instance_count = cols * rows
	var palette: Array[Color] = [
		Color(0.3, 0.9, 1.0) * 1.3, Color(1.0, 0.62, 0.15) * 1.3, Color(0.35, 1.0, 0.45) * 1.2,
		Color(1.0, 0.18, 0.12) * 1.3, Color(0.16, 0.17, 0.19), Color(0.16, 0.17, 0.19)]
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	for i in cols * rows:
		var col := i % cols
		var row := i / cols
		var offset := Vector3((col - (cols - 1) / 2.0) * pitch, 0, (row - (rows - 1) / 2.0) * pitch)
		multimesh.set_instance_transform(i, Transform3D(Basis.IDENTITY, offset))
		multimesh.set_instance_color(i, palette[rng.randi() % palette.size()])
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	var node := MultiMeshInstance3D.new()
	node.multimesh = multimesh
	node.material_override = material
	node.position = position
	node.rotation_degrees = rotation_deg
	parent.add_child(node)


func _label(parent: Node3D, text: String, position: Vector3, font_size := 32,
		rotation_deg := Vector3.ZERO, color := Color(0.75, 0.95, 1.0)) -> Label3D:
	var label := Label3D.new()
	label.text = text
	label.font = _font
	label.font_size = font_size
	label.pixel_size = 0.0011
	label.outline_size = 0
	label.modulate = color
	label.position = position
	label.rotation_degrees = rotation_deg
	label.shaded = false
	parent.add_child(label)
	return label


# --- World ----------------------------------------------------------------

func _environment(root: Node3D) -> void:
	var sky_material := ProceduralSkyMaterial.new()
	sky_material.sky_top_color = Color(0.04, 0.07, 0.17)
	sky_material.sky_horizon_color = Color(0.62, 0.4, 0.3)
	sky_material.sky_curve = 0.3
	sky_material.ground_horizon_color = Color(0.3, 0.24, 0.22)
	sky_material.ground_bottom_color = Color(0.08, 0.08, 0.09)
	sky_material.sun_angle_max = 20.0
	var sky := Sky.new()
	sky.sky_material = sky_material
	var environment := Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.ambient_light_energy = 0.4
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var world := WorldEnvironment.new()
	world.environment = environment
	root.add_child(world)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-18, -40, 0)
	sun.light_color = Color(1.0, 0.82, 0.65)
	sun.light_energy = 1.2
	root.add_child(sun)

	# Cabin lights: cool key light over the consoles, warm fill behind.
	var key := OmniLight3D.new()
	key.position = Vector3(0, 1.9, -0.6)
	key.omni_range = 2.6
	key.light_energy = 0.7
	key.light_color = Color(0.75, 0.9, 1.0)
	root.add_child(key)
	var fill := OmniLight3D.new()
	fill.position = Vector3(0, 1.4, 0.9)
	fill.omni_range = 2.2
	fill.light_energy = 0.35
	fill.light_color = Color(1.0, 0.75, 0.5)
	root.add_child(fill)
	var console_light := OmniLight3D.new()
	console_light.position = Vector3(0, 0.55, -0.45)
	console_light.omni_range = 1.0
	console_light.light_energy = 0.5
	console_light.light_color = Color(0.3, 0.8, 1.0)
	root.add_child(console_light)


func _giant_robot(root: Node3D) -> void:
	var sphere_bottom := POD_CENTER.y - POD_RADIUS
	var ground_y := sphere_bottom - MODEL_TOP * GIANT_SCALE
	var image := Image.create(64, 64, false, Image.FORMAT_RGB8)
	image.fill(Color(0.28, 0.28, 0.27))
	for i in 64:
		for line in [0, 1]:
			image.set_pixel(i, line, Color(0.42, 0.44, 0.43))
			image.set_pixel(line, i, Color(0.42, 0.44, 0.43))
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

	# Hatch collar holding the sphere on the robot's back.
	_ring(root, 1.75, 0.22, Vector3(0, sphere_bottom + 0.55, 0), _gunmetal)
	_ring(root, 1.62, 0.05, Vector3(0, sphere_bottom + 0.7, 0), _yellow)


func _monitor_sphere(root: Node3D) -> void:
	var sphere := SphereMesh.new()
	sphere.radius = POD_RADIUS
	sphere.height = POD_RADIUS * 2.0
	sphere.radial_segments = 64
	sphere.rings = 32
	var material := ShaderMaterial.new()
	material.shader = load(SHADERS + "allview_monitor.gdshader")
	var monitor := _add(root, sphere, POD_CENTER, material, Vector3.ZERO, "AllViewMonitor")
	monitor.set_meta("see_through", true)


# --- Seat -----------------------------------------------------------------

func _linear_seat(root: Node3D) -> void:
	var seat := Node3D.new()
	seat.name = "LinearSeat"
	root.add_child(seat)
	# Support arm from the back of the sphere, with a hydraulic ram.
	_beam(seat, Vector3(0, -0.95, 1.75), Vector3(0, 0.38, 0.42), 0.16, _gunmetal)
	_beam(seat, Vector3(0, -0.7, 1.6), Vector3(0, 0.25, 0.3), 0.05, _chrome)
	_box(seat, Vector3(0.24, 0.12, 0.24), Vector3(0, 0.36, 0.38), _dark)

	# Seat pan: white shell, cushion and side bolsters.
	_box(seat, Vector3(0.56, 0.08, 0.52), Vector3(0, 0.4, 0.2), _white)
	_box(seat, Vector3(0.46, 0.07, 0.46), Vector3(0, 0.47, 0.2), _fabric)
	for side in [-1.0, 1.0]:
		_box(seat, Vector3(0.07, 0.1, 0.46), Vector3(0.245 * side, 0.49, 0.2), _fabric,
			Vector3(0, 0, -12.0 * side))
		# Thigh edge in hazard stripes.
		_box(seat, Vector3(0.02, 0.09, 0.5), Vector3(0.29 * side, 0.41, 0.2), _hazard)

	# Backrest: shell, cushion, bolsters, harness and headrest.
	var back := Node3D.new()
	back.position = Vector3(0, 0.5, 0.46)
	back.rotation_degrees = Vector3(-14, 0, 0)
	seat.add_child(back)
	_box(back, Vector3(0.56, 0.86, 0.1), Vector3(0, 0.42, 0.04), _white)
	_box(back, Vector3(0.44, 0.74, 0.06), Vector3(0, 0.42, -0.03), _fabric)
	for side in [-1.0, 1.0]:
		_box(back, Vector3(0.08, 0.6, 0.12), Vector3(0.25 * side, 0.36, -0.04), _fabric,
			Vector3(0, 18.0 * side, 0))
		_box(back, Vector3(0.05, 0.7, 0.012), Vector3(0.1 * side, 0.4, -0.065), _red)
		_box(back, Vector3(0.012, 0.1, 0.04), Vector3(0.1 * side, 0.12, -0.075), _chrome)
	_box(back, Vector3(0.32, 0.22, 0.1), Vector3(0, 0.98, 0.0), _white)
	_box(back, Vector3(0.26, 0.16, 0.05), Vector3(0, 0.98, -0.06), _fabric)
	for side in [-1.0, 1.0]:
		_box(back, Vector3(0.05, 0.2, 0.12), Vector3(0.17 * side, 0.98, -0.03), _blue,
			Vector3(0, 20.0 * side, 0))
	_box(back, Vector3(0.5, 0.012, 0.012), Vector3(0, 0.84, -0.05), _cyan_glow)

	# Armrests running forward to the grips.
	for side in [-1.0, 1.0]:
		var x: float = LEVER_X * side
		_box(seat, Vector3(0.1, 0.06, 0.52), Vector3(x, 0.58, 0.02), _white)
		_box(seat, Vector3(0.08, 0.025, 0.4), Vector3(x, 0.62, 0.05), _fabric)
		_box(seat, Vector3(0.06, 0.2, 0.06), Vector3(x, 0.48, 0.2), _gunmetal)
		# Grip pod at the front of the armrest.
		_box(seat, Vector3(0.15, 0.09, 0.16), Vector3(x, 0.6, LEVER_Z), _gunmetal)
		_box(seat, Vector3(0.155, 0.012, 0.165), Vector3(x, 0.648, LEVER_Z), _dark)
		_box(seat, Vector3(0.155, 0.008, 0.008), Vector3(x, 0.61, LEVER_Z - 0.082), _cyan_glow)
		_buttons(seat, Vector3(x + 0.05 * side, 0.657, LEVER_Z + 0.05), Vector3.ZERO, 2, 2, 0.028,
			3 if side < 0 else 4)

	# Foot plate with pedals.
	_box(root, Vector3(0.62, 0.04, 0.42), Vector3(0, 0.0, -0.42), _grate)
	_box(root, Vector3(0.66, 0.05, 0.02), Vector3(0, 0.0, -0.64), _hazard)
	_beam(root, Vector3(0, -0.02, -0.25), Vector3(0, 0.36, 0.12), 0.08, _gunmetal)
	for side in [-1.0, 1.0]:
		_box(root, Vector3(0.11, 0.025, 0.2), Vector3(0.15 * side, 0.1, -0.5), _dark,
			Vector3(28, 0, 0))
		_box(root, Vector3(0.1, 0.004, 0.17), Vector3(0.15 * side, 0.115, -0.505), _grate,
			Vector3(28, 0, 0))


func _controls(root: Node3D) -> void:
	var grip := mat(Color(0.13, 0.13, 0.15), 0.15, 0.75)
	var boot := mat(Color(0.05, 0.05, 0.05), 0.0, 0.95)
	# Left: throttle, tilts forward/back.
	throttle = GrabLever.new()
	throttle.name = "Throttle"
	throttle.tilt_dir = Vector3.FORWARD
	throttle.max_angle_deg = 30.0
	throttle.handle_height = 0.17
	throttle.position = Vector3(-LEVER_X, LEVER_Y, LEVER_Z)
	root.add_child(throttle)
	_cylinder(throttle, 0.03, 0.03, Vector3.ZERO, boot, Vector3.ZERO, 0.02)
	_cylinder(throttle, 0.011, 0.12, Vector3(0, 0.07, 0), _chrome)
	_capsule(throttle, 0.027, 0.12, Vector3(0, 0.17, -0.01), grip, Vector3(-12, 0, 0))
	_box(throttle, Vector3(0.056, 0.03, 0.012), Vector3(0, 0.2, -0.035), _white, Vector3(-12, 0, 0))
	_cylinder(throttle, 0.009, 0.01, Vector3(0.012, 0.232, -0.012), _yellow)
	_cylinder(throttle, 0.009, 0.01, Vector3(-0.012, 0.232, -0.012), _red)
	_label(root, "推进", Vector3(-LEVER_X, 0.61, LEVER_Z - 0.09), 24, Vector3.ZERO, Color(1, 0.8, 0.4))

	# Right: turn stick, tilts left/right, with a trigger.
	stick = GrabLever.new()
	stick.name = "TurnStick"
	stick.tilt_dir = Vector3.RIGHT
	stick.max_angle_deg = 25.0
	stick.handle_height = 0.17
	stick.position = Vector3(LEVER_X, LEVER_Y, LEVER_Z)
	root.add_child(stick)
	_cylinder(stick, 0.03, 0.03, Vector3.ZERO, boot, Vector3.ZERO, 0.02)
	_cylinder(stick, 0.011, 0.12, Vector3(0, 0.07, 0), _chrome)
	_capsule(stick, 0.027, 0.12, Vector3(0, 0.17, -0.01), grip, Vector3(-12, 0, 0))
	_box(stick, Vector3(0.056, 0.03, 0.012), Vector3(0, 0.2, -0.035), _white, Vector3(-12, 0, 0))
	_box(stick, Vector3(0.014, 0.035, 0.02), Vector3(0, 0.155, -0.04), _red, Vector3(20, 0, 0))
	_cylinder(stick, 0.01, 0.01, Vector3(0, 0.232, -0.012), _blue)
	_label(root, "转向", Vector3(LEVER_X, 0.61, LEVER_Z - 0.09), 24, Vector3.ZERO, Color(1, 0.8, 0.4))


# --- Consoles -------------------------------------------------------------

func _button_pods(root: Node3D) -> void:
	for side in [-1.0, 1.0]:
		var at := Vector3(POD_X * side, POD_Y, POD_Z)
		var pod := Node3D.new()
		pod.name = "ButtonPod" + ("Right" if side > 0 else "Left")
		pod.transform = _facing_pilot(at)
		root.add_child(pod)
		# Plate in a white rim, on a strut down to the floor plate.
		_box(pod, Vector3(0.2, 0.025, 0.24), Vector3(0, -0.012, 0), _gunmetal)
		_box(pod, Vector3(0.21, 0.02, 0.012), Vector3(0, -0.005, 0.12), _white)
		_box(pod, Vector3(0.21, 0.02, 0.012), Vector3(0, -0.005, -0.12), _white)
		_box(pod, Vector3(0.2, 0.006, 0.006), Vector3(0, 0.003, 0.127), _cyan_glow)
		_beam(root, at + Vector3(0, -0.04, 0), Vector3(at.x, 0.05, at.z + 0.05), 0.035, _gunmetal)
		if side > 0:
			_wave_button(pod)
		else:
			_head_look_button(pod)


## Plate transform at [param at] whose +Y faces the pilot's eyes and +Z runs
## down the plate towards the pilot, so labels lying on it read upright.
func _facing_pilot(at: Vector3) -> Transform3D:
	var up := (Vector3(0, EYE_HEIGHT, 0) - at).normalized()
	var down := (Vector3.DOWN - up * Vector3.DOWN.dot(up)).normalized()
	return Transform3D(Basis(up.cross(down), up, down), at)


func _wave_button(pod: Node3D) -> void:
	wave_button = Node3D.new()
	wave_button.name = "WaveButton"
	wave_button.position = Vector3(0, 0, -0.03)
	pod.add_child(wave_button)
	_cylinder(wave_button, 0.075, 0.02, Vector3(0, 0.01, 0), _hazard)
	_cylinder(wave_button, 0.022, 0.035, Vector3(0, 0.035, 0), _dark)
	var cap := SphereMesh.new()
	cap.radius = 0.052
	cap.height = 0.055
	_wave_cap = mat(Color(0.85, 0.07, 0.05), 0.1, 0.3, Color(0.9, 0.1, 0.05), 0.35)
	_add(wave_button, cap, Vector3(0, 0.068, 0), _wave_cap, Vector3.ZERO, "Cap")
	_label(pod, "挥手 WAVE", Vector3(0, 0.002, 0.085), 18, Vector3(-90, 0, 0), Color(1, 0.8, 0.3))


func _head_look_button(pod: Node3D) -> void:
	head_look_button = Node3D.new()
	head_look_button.name = "HeadLookButton"
	head_look_button.position = Vector3(0, 0, -0.03)
	pod.add_child(head_look_button)
	_cylinder(head_look_button, 0.06, 0.02, Vector3(0, 0.01, 0), _dark)
	_ring(head_look_button, 0.058, 0.008, Vector3(0, 0.021, 0), _cyan_glow)
	var cap := SphereMesh.new()
	cap.radius = 0.045
	cap.height = 0.048
	_head_look_cap = mat(Color(0.1, 0.35, 0.6), 0.1, 0.3)
	_add(head_look_button, cap, Vector3(0, 0.035, 0), _head_look_cap, Vector3.ZERO, "Cap")
	_label(pod, "头控 A", Vector3(0, 0.002, 0.085), 18, Vector3(-90, 0, 0))
	set_head_look_lit(false)


func _front_console(root: Node3D) -> void:
	# Pedestal from the foot plate.
	_box(root, Vector3(0.36, 0.5, 0.2), Vector3(0, 0.33, -0.78), _gunmetal)
	_box(root, Vector3(0.38, 0.02, 0.22), Vector3(0, 0.58, -0.78), _dark)

	# Centre desk, tilted toward the pilot: status display.
	var desk := _box(root, Vector3(0.84, 0.05, 0.34), Vector3(0, 0.66, -0.78), _gunmetal,
		Vector3(24, 0, 0))
	desk.name = "CentreDesk"
	_box(desk, Vector3(0.86, 0.03, 0.03), Vector3(0, 0.0, 0.17), _white)
	_box(desk, Vector3(0.84, 0.01, 0.01), Vector3(0, 0.02, 0.185), _cyan_glow)
	# Status screen on the left half, hologram projector on the right.
	_box(desk, Vector3(0.48, 0.006, 0.27), Vector3(-0.15, 0.028, 0), _dark)
	# A wrapped Label3D starts its lines at its position, so this sits at
	# the panel's left edge and the width keeps them on the panel.
	status_label = _label(desk, "", Vector3(-0.37, 0.033, 0.0), 17, Vector3(-90, 0, 0))
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	status_label.width = 400
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hologram_projector(desk)


	# Wings with button banks.
	for side in [-1.0, 1.0]:
		var wing := _box(root, Vector3(0.36, 0.05, 0.3), Vector3(0.56 * side, 0.64, -0.58),
			_gunmetal, Vector3(24, -32.0 * side, 0))
		_box(wing, Vector3(0.37, 0.03, 0.03), Vector3(0, 0.0, 0.15), _white)
		_box(wing, Vector3(0.36, 0.01, 0.01), Vector3(0, 0.02, 0.165), _cyan_glow)
		_box(root, Vector3(0.24, 0.52, 0.18), Vector3(0.56 * side, 0.34, -0.62), _gunmetal,
			Vector3(0, -32.0 * side, 0))
		_buttons(wing, Vector3(-0.02, 0.03, 0.0), Vector3.ZERO, 9, 5, 0.03,
			11 if side < 0 else 12)
		_label(wing, "SYSTEM" if side < 0 else "MOTION", Vector3(-0.04, 0.03, -0.1), 18,
			Vector3(-90, 0, 0))


## Hologram of the robot on the right half of the console desk, its joints
## mirroring the real servos. The base lies on the sloping desk; the beam and
## the robot stand upright.
func _hologram_projector(desk: Node3D) -> void:
	var projector := Node3D.new()
	projector.name = "HologramProjector"
	projector.position = Vector3(0.26, 0.04, 0.0)
	desk.add_child(projector)
	_cylinder(projector, 0.11, 0.03, Vector3.ZERO, _gunmetal)
	_ring(projector, 0.095, 0.012, Vector3(0, 0.017, 0), _cyan_glow)
	var upright := Node3D.new()
	upright.rotation_degrees = -desk.rotation_degrees
	projector.add_child(upright)
	var cone_material := StandardMaterial3D.new()
	cone_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cone_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	cone_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	cone_material.albedo_color = Color(0.2, 0.7, 1.0, 0.12)
	cone_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var cone := _cylinder(upright, 0.09, 0.22, Vector3(0, 0.125, 0), cone_material, Vector3.ZERO,
		0.16)
	cone.set_meta("see_through", true)
	var holo_material := StandardMaterial3D.new()
	holo_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	holo_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	holo_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	holo_material.albedo_color = Color(0.25, 0.85, 1.0, 0.6)
	holo_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	hologram = RobotRig.new(holo_material)
	hologram.name = "Hologram"
	hologram.scale = Vector3.ONE * HOLOGRAM_SCALE
	hologram.position = Vector3(-MODEL_CENTER_X * HOLOGRAM_SCALE, 0.03, 0)
	hologram.rotation_degrees = Vector3(0, 30, 0)
	upright.add_child(hologram)


func _side_panels(root: Node3D) -> void:
	for side in [-1.0, 1.0]:
		var panel := Node3D.new()
		panel.position = Vector3(1.02 * side, 1.02, -0.66)
		panel.rotation_degrees = Vector3(-8, -46.0 * side, 0)
		root.add_child(panel)
		# Dark housing in a white frame, on a strut from below.
		_box(panel, Vector3(0.46, 0.54, 0.06), Vector3(0, 0, -0.03), _gunmetal)
		for y in [-0.28, 0.28]:
			_box(panel, Vector3(0.5, 0.035, 0.08), Vector3(0, y, -0.02), _white)
		for x in [-0.245, 0.245]:
			_box(panel, Vector3(0.035, 0.59, 0.08), Vector3(x, 0, -0.02), _white)
		_box(panel, Vector3(0.42, 0.5, 0.01), Vector3(0, 0, 0.002), _dark)
		_box(panel, Vector3(0.46, 0.01, 0.01), Vector3(0, 0.3, 0.02), _amber_glow)
		_beam(root, Vector3(1.02 * side, -0.2, -0.7), panel.position + Vector3(0, -0.29, 0),
			0.06, _gunmetal)
		if side < 0:
			_screen_quad(panel, Vector2(0.24, 0.24), Vector3(-0.07, 0.08, 0.01), "radar.gdshader")
			_label(panel, "RADAR", Vector3(-0.07, 0.225, 0.01), 18)
			_buttons(panel, Vector3(0.14, 0.08, 0.012), Vector3(90, 0, 0), 2, 7, 0.03, 21)
			_screen_quad(panel, Vector2(0.38, 0.1), Vector3(0, -0.16, 0.01), "waveform.gdshader")
		else:
			_screen_quad(panel, Vector2(0.38, 0.16), Vector3(0, 0.12, 0.01), "waveform.gdshader")
			_label(panel, "SERVO LINK", Vector3(0, 0.225, 0.01), 18, Vector3.ZERO,
				Color(1, 0.75, 0.4))
			_buttons(panel, Vector3(0, -0.11, 0.012), Vector3(90, 0, 0), 10, 4, 0.032, 22)


func _screen(root: Node3D) -> void:
	var mount := Node3D.new()
	mount.name = "CameraScreen"
	mount.position = Vector3(0, 1.26, -SCREEN_DISTANCE)
	mount.rotation_degrees = Vector3(4, 0, 0)
	root.add_child(mount)
	screen = mount
	screen_home = mount.transform
	# Own copies, so drawing the screen on top (set_screen_on_top) leaves
	# the rest of the cockpit alone.
	_screen_frame = _dark.duplicate() as StandardMaterial3D
	_screen_glow = _cyan_glow.duplicate() as StandardMaterial3D

	screen_material = StandardMaterial3D.new()
	screen_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	screen_material.albedo_color = Color(0.02, 0.04, 0.05)
	var quad := QuadMesh.new()
	# The OV2640 stream is 4:3.
	quad.size = SCREEN_SIZE
	_add(mount, quad, Vector3.ZERO, screen_material, Vector3.ZERO, "Picture")
	# Thin frame behind the picture, and HUD corner brackets outside it.
	_box(mount, Vector3(1.66, 1.26, 0.02), Vector3(0, 0, -0.015), _screen_frame)
	for corner in [Vector2(-1, 1), Vector2(1, 1), Vector2(-1, -1), Vector2(1, -1)]:
		var at := Vector3(corner.x * 0.86, corner.y * 0.66, 0.0)
		_box(mount, Vector3(0.14, 0.012, 0.01), at + Vector3(-corner.x * 0.06, 0, 0), _screen_glow)
		_box(mount, Vector3(0.012, 0.12, 0.01), at + Vector3(0, -corner.y * 0.05, 0), _screen_glow)
	_label(mount, "CAM-01  LIVE", Vector3(-0.66, 0.7, 0.0), 26, Vector3.ZERO, Color(1, 0.35, 0.3))
	_label(mount, "SESAME · 小蛛驾驶舱", Vector3(0.52, 0.7, 0.0), 26)

	screen_label = _label(mount, "NO SIGNAL", Vector3(0, 0, 0.01), 60)
	hint_label = _label(mount, "", Vector3(0, -0.72, 0.0), 22, Vector3.ZERO, Color(0.6, 0.78, 0.85))


## UV scale/offset that centre-crops [param image_size] to fill [param screen_size]
## without stretching (same as BoxFit.cover for a sideways-rotated stream).
static func cover_uv(image_size: Vector2, screen_size: Vector2) -> Dictionary:
	if image_size.x <= 0.0 or image_size.y <= 0.0 or screen_size.x <= 0.0 or screen_size.y <= 0.0:
		return {"scale": Vector3.ONE, "offset": Vector3.ZERO}
	var image_aspect := image_size.x / image_size.y
	var screen_aspect := screen_size.x / screen_size.y
	if is_equal_approx(image_aspect, screen_aspect):
		return {"scale": Vector3.ONE, "offset": Vector3.ZERO}
	if image_aspect < screen_aspect:
		var sy := image_aspect / screen_aspect
		return {
			"scale": Vector3(1.0, sy, 1.0),
			"offset": Vector3(0.0, (1.0 - sy) * 0.5, 0.0),
		}
	var sx := screen_aspect / image_aspect
	return {
		"scale": Vector3(sx, 1.0, 1.0),
		"offset": Vector3((1.0 - sx) * 0.5, 0.0, 0.0),
	}


## Adjusts the camera screen material UV so [param image_size] fills the screen
## without distortion.
func fit_screen_image(image_size: Vector2) -> void:
	var uv := cover_uv(image_size, SCREEN_SIZE)
	screen_material.uv1_scale = uv["scale"]
	screen_material.uv1_offset = uv["offset"]


## Where the camera screen floats for a head pose: SCREEN_DISTANCE straight
## ahead, facing the eyes, kept level (head roll does not tilt it).
static func floating_screen(head: Transform3D) -> Transform3D:
	var forward := -head.basis.z.normalized()
	# Looking almost straight up or down has no level orientation.
	var basis := Basis.looking_at(forward, Vector3.UP) if absf(forward.y) < 0.98 \
		else head.basis.orthonormalized()
	return Transform3D(basis, head.origin + forward * SCREEN_DISTANCE)


## Draws the screen over everything else, for when it floats in front of the
## pilot's eyes and would otherwise sink into the console or the dome. Only
## the transparent pass draws after every opaque mesh, so the screen joins it
## (fully opaque alpha) without depth testing, above the glass dome
## (priority 0): frame first, then the picture, then the labels.
func set_screen_on_top(on: bool) -> void:
	var layers := [[_screen_frame, 10], [screen_material, 11], [_screen_glow, 11]]
	for layer in layers:
		var material: BaseMaterial3D = layer[0]
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA if on \
			else BaseMaterial3D.TRANSPARENCY_DISABLED
		material.no_depth_test = on
		material.render_priority = layer[1] if on else 0
	for label in screen.find_children("*", "Label3D", true, false):
		label.no_depth_test = on
		label.render_priority = 12 if on else 0


## Head-look button cap position, for poking.
func head_look_cap() -> Vector3:
	return head_look_button.global_transform * Vector3(0, 0.035, 0)


## The head-look button glows while head-look is on.
func set_head_look_lit(on: bool) -> void:
	_head_look_on = on
	_head_look_cap.emission_enabled = true
	_head_look_cap.emission = Color(0.2, 0.75, 1.0)
	_head_look_cap.emission_energy_multiplier = 1.6 if on else 0.15


## Press feedback for [member wave_button] or [member head_look_button]: the cap
## sinks and flashes when pressed and springs back (with a little overshoot)
## when released.
func press_button(button: Node3D, pressed: bool) -> void:
	var cap := button.get_node("Cap") as MeshInstance3D
	if not cap.has_meta("rest_y"):
		cap.set_meta("rest_y", cap.position.y)
	var rest: float = cap.get_meta("rest_y")
	var wave := button == wave_button
	var material := _wave_cap if wave else _head_look_cap
	var travel := 0.022 if wave else 0.018
	var glow: float
	if pressed:
		glow = 2.5 if wave else 3.0
	else:
		glow = 0.35 if wave else (1.6 if _head_look_on else 0.15)
	if _button_tweens.has(cap):
		(_button_tweens[cap] as Tween).kill()
	var tween := cap.create_tween().set_parallel()
	_button_tweens[cap] = tween
	if pressed:
		tween.tween_property(cap, "position:y", rest - travel, 0.05)
		tween.tween_property(material, "emission_energy_multiplier", glow, 0.05)
	else:
		tween.tween_property(cap, "position:y", rest, 0.25) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tween.tween_property(material, "emission_energy_multiplier", glow, 0.3)
