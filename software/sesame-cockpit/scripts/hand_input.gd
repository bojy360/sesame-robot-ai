class_name HandInput
extends Node3D
## One bare hand from OpenXR hand tracking (Quest 3), as a grab point for the
## levers: this node sits on the palm, [member fist] closes like a
## controller's grip, and [member index_tip] pokes buttons. The hand is drawn
## as a mobile-suit armour glove: white plates on each finger bone, dark
## joint pins, a blue back plate and a blue and red wrist cuff, with a glowing
## index fingertip marking where pokes land.

## Mean fingertip-to-palm distance (m): below CLOSED the hand is a fist,
## above OPEN it is open again. The gap keeps a half-closed hand from
## flickering between grab and release.
const CLOSED := 0.06
const OPEN := 0.08
const CURL_TIPS: Array[int] = [
	XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP,
	XRHandTracker.HAND_JOINT_MIDDLE_FINGER_TIP,
	XRHandTracker.HAND_JOINT_RING_FINGER_TIP,
	XRHandTracker.HAND_JOINT_PINKY_FINGER_TIP,
]
## Finger bones covered by armour plates: [from joint, to joint, width].
## Metacarpals sit under the back plate.
const BONES := [
	[XRHandTracker.HAND_JOINT_THUMB_METACARPAL, XRHandTracker.HAND_JOINT_THUMB_PHALANX_PROXIMAL, 0.025],
	[XRHandTracker.HAND_JOINT_THUMB_PHALANX_PROXIMAL, XRHandTracker.HAND_JOINT_THUMB_PHALANX_DISTAL, 0.022],
	[XRHandTracker.HAND_JOINT_THUMB_PHALANX_DISTAL, XRHandTracker.HAND_JOINT_THUMB_TIP, 0.02],
	[XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL, XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_INTERMEDIATE, 0.021],
	[XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_DISTAL, 0.019],
	[XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_DISTAL, XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP, 0.017],
	[XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL, XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_INTERMEDIATE, 0.022],
	[XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_DISTAL, 0.02],
	[XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_DISTAL, XRHandTracker.HAND_JOINT_MIDDLE_FINGER_TIP, 0.018],
	[XRHandTracker.HAND_JOINT_RING_FINGER_PHALANX_PROXIMAL, XRHandTracker.HAND_JOINT_RING_FINGER_PHALANX_INTERMEDIATE, 0.02],
	[XRHandTracker.HAND_JOINT_RING_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_RING_FINGER_PHALANX_DISTAL, 0.018],
	[XRHandTracker.HAND_JOINT_RING_FINGER_PHALANX_DISTAL, XRHandTracker.HAND_JOINT_RING_FINGER_TIP, 0.016],
	[XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_PROXIMAL, XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_INTERMEDIATE, 0.017],
	[XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_DISTAL, 0.016],
	[XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_DISTAL, XRHandTracker.HAND_JOINT_PINKY_FINGER_TIP, 0.014],
]
## Plate thickness and how far it sits towards the back of the hand, so the
## plates read as armour over the fingers rather than the fingers themselves.
const PLATE_THICKNESS := 0.016
const PLATE_LIFT := 0.004

## "/user/hand_tracker/left" or "/user/hand_tracker/right".
var tracker_name: StringName
## The runtime sees this hand this frame.
var tracked := false
var fist := false
var index_tip := Vector3.ZERO

var _armor: Node3D
var _plates: Array[MeshInstance3D] = []
var _pins: Array[MeshInstance3D] = []
var _back: Node3D
var _cuff: Node3D
var _tip_light: MeshInstance3D


func _init(tracker: StringName) -> void:
	tracker_name = tracker


func _ready() -> void:
	var white := CockpitBuilder.mat(Color(0.92, 0.93, 0.95), 0.3, 0.35)
	var dark := CockpitBuilder.mat(Color(0.14, 0.14, 0.17), 0.6, 0.4)
	var blue := CockpitBuilder.mat(Color(0.1, 0.25, 0.68), 0.3, 0.35)
	var red := CockpitBuilder.mat(Color(0.8, 0.1, 0.08), 0.3, 0.35)
	var yellow := CockpitBuilder.mat(Color(0.98, 0.76, 0.1), 0.3, 0.4)
	# Joint transforms are in tracking space, not relative to the palm.
	_armor = Node3D.new()
	_armor.top_level = true
	add_child(_armor)

	var plate := BoxMesh.new()
	plate.size = Vector3.ONE  # scaled per bone in _apply
	var pin := CylinderMesh.new()
	pin.top_radius = 0.5
	pin.bottom_radius = 0.5
	pin.height = 1.0
	pin.radial_segments = 10
	for bone in BONES:
		_plates.append(_part(plate, white))
		_pins.append(_part(pin, dark))

	# Back of the hand: white shell, blue armour plate, yellow vents.
	_back = Node3D.new()
	_armor.add_child(_back)
	_box(_back, Vector3(0.082, 0.024, 0.085), Vector3(0, 0.002, 0.0), white)
	_box(_back, Vector3(0.062, 0.008, 0.06), Vector3(0, 0.017, -0.004), blue)
	for x in [-0.02, 0.0, 0.02]:
		_box(_back, Vector3(0.012, 0.004, 0.022), Vector3(x, 0.022, 0.012), yellow)
	# Knuckle guard, standing 2 mm proud of the shell: coplanar faces of two
	# overlapping boxes z-fight and flicker.
	_box(_back, Vector3(0.07, 0.018, 0.012), Vector3(0, 0.007, -0.044), dark)

	# Wrist cuff: blue band with a red stripe and a dark inner ring.
	_cuff = Node3D.new()
	_armor.add_child(_cuff)
	_box(_cuff, Vector3(0.066, 0.042, 0.036), Vector3(0, 0, 0.02), blue)
	_box(_cuff, Vector3(0.068, 0.044, 0.008), Vector3(0, 0, 0.0), red)
	_box(_cuff, Vector3(0.058, 0.034, 0.014), Vector3(0, 0, 0.044), dark)

	var tip := SphereMesh.new()
	tip.radius = 0.006
	tip.height = 0.012
	_tip_light = _part(tip, CockpitBuilder.glow(Color(0.35, 0.85, 1.0), 2.0))
	_armor.visible = false


## Reads the tracker; [param origin] is the XROrigin3D's global transform.
func update(origin: Transform3D) -> void:
	var hand := XRServer.get_tracker(tracker_name) as XRHandTracker
	tracked = hand != null and hand.has_tracking_data \
		and hand.get_hand_joint_flags(XRHandTracker.HAND_JOINT_PALM) \
			& XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID
	if not tracked:
		_armor.visible = false
		fist = false
		return
	var points: Array[Vector3] = []
	for joint in XRHandTracker.HAND_JOINT_MAX:
		points.append(origin * hand.get_hand_joint_transform(joint).origin)
	apply_points(points)


## Moves the hand to joint positions in world space, indexed by
## XRHandTracker.HandJoint. Only positions are used: the runtime's joint
## orientations twist from frame to frame, which made the armour spin.
func apply_points(points: Array[Vector3]) -> void:
	global_position = points[XRHandTracker.HAND_JOINT_PALM]
	index_tip = points[XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP]
	fist = is_fist(curl(points), fist)

	var frame := hand_frame(points, is_left())
	_armor.visible = true
	for i in BONES.size():
		var from := points[BONES[i][0]]
		var to := points[BONES[i][1]]
		var width: float = BONES[i][2]
		var plate := bone_plate(from, to, width, frame.basis.y)
		_plates[i].global_transform = plate
		# Joint pin across the knuckle where the plate starts: the cylinder's
		# axis (Y) along the plate's width (X).
		var up := plate.basis.y.normalized()
		var side := plate.basis.x.normalized()
		var pin_basis := Basis(up, side, -plate.basis.z.normalized()) \
			* Basis.from_scale(Vector3(width * 0.55, width + 0.004, width * 0.55))
		_pins[i].global_transform = Transform3D(pin_basis, from)
	_back.global_transform = frame
	_cuff.global_transform = Transform3D(frame.basis, points[XRHandTracker.HAND_JOINT_WRIST])
	_tip_light.global_position = index_tip


func is_left() -> bool:
	return String(tracker_name).ends_with("left")


## Hand orientation from joint positions, at the palm: -Z from the wrist
## towards the fingers, +Y out of the back of the hand.
static func hand_frame(points: Array[Vector3], left: bool) -> Transform3D:
	var forward := (points[XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL]
		- points[XRHandTracker.HAND_JOINT_WRIST]).normalized()
	var across := points[XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL] \
		- points[XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_PROXIMAL]
	# The index finger is on the other side of a left hand.
	var up := forward.cross(across).normalized() * (-1.0 if left else 1.0)
	var back := -forward
	up = (up - back * up.dot(back)).normalized()
	return Transform3D(Basis(up.cross(back), up, back), points[XRHandTracker.HAND_JOINT_PALM])


## Armour plate for the bone from [param from] to [param to]: a box as long
## as the bone, lying along it, lifted towards [param hand_up] (the back of
## the hand).
static func bone_plate(from: Vector3, to: Vector3, width: float, hand_up: Vector3) -> Transform3D:
	var along := to - from
	var length := along.length()
	if length < 0.001:
		return Transform3D(Basis.from_scale(Vector3.ONE * 0.001), from)
	var back := -along / length  # +Z points back towards the knuckle
	var up := hand_up - back * hand_up.dot(back)
	if up.length_squared() < 1e-8:
		# Bone pointing straight out of the back of the hand: any side will do.
		up = back.cross(Vector3.RIGHT if absf(back.x) < 0.9 else Vector3.UP)
	up = up.normalized()
	var side := up.cross(back)
	var basis := Basis(side, up, back) * Basis.from_scale(
		Vector3(width, PLATE_THICKNESS, length * 0.92))
	return Transform3D(basis, from + along * 0.5 + up * PLATE_LIFT)


## Mean distance from the four fingertips to the palm, indexed by
## XRHandTracker.HandJoint.
static func curl(joints: Array[Vector3]) -> float:
	var palm := joints[XRHandTracker.HAND_JOINT_PALM]
	var total := 0.0
	for tip in CURL_TIPS:
		total += joints[tip].distance_to(palm)
	return total / CURL_TIPS.size()


static func is_fist(curl_distance: float, was_fist: bool) -> bool:
	return curl_distance < (OPEN if was_fist else CLOSED)


func _part(mesh: Mesh, material: Material) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = material
	_armor.add_child(node)
	return node


func _box(parent: Node3D, size: Vector3, position: Vector3, material: Material) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.position = position
	node.material_override = material
	parent.add_child(node)
