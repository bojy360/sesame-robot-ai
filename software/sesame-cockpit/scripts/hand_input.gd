class_name HandInput
extends Node3D
## One bare hand from OpenXR hand tracking (Quest 3), as a grab point for the
## levers: this node sits on the palm, [member fist] closes like a
## controller's grip, and [member index_tip] pokes buttons. The joints are
## drawn as small spheres so the pilot sees where the hand is.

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

## "/user/hand_tracker/left" or "/user/hand_tracker/right".
var tracker_name: StringName
## The runtime sees this hand this frame.
var tracked := false
var fist := false
var index_tip := Vector3.ZERO

var _joints: MultiMeshInstance3D


func _init(tracker: StringName) -> void:
	tracker_name = tracker


func _ready() -> void:
	var sphere := SphereMesh.new()
	sphere.radius = 0.008
	sphere.height = 0.016
	sphere.radial_segments = 8
	sphere.rings = 4
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = sphere
	multimesh.instance_count = XRHandTracker.HAND_JOINT_MAX
	_joints = MultiMeshInstance3D.new()
	_joints.multimesh = multimesh
	_joints.material_override = CockpitBuilder.glow(Color(0.35, 0.85, 1.0))
	# Joint transforms are in tracking space, not relative to the palm.
	_joints.top_level = true
	add_child(_joints)


## Reads the tracker; [param origin] is the XROrigin3D's global transform.
func update(origin: Transform3D) -> void:
	var hand := XRServer.get_tracker(tracker_name) as XRHandTracker
	tracked = hand != null and hand.has_tracking_data \
		and hand.get_hand_joint_flags(XRHandTracker.HAND_JOINT_PALM) \
			& XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID
	_joints.visible = tracked
	if not tracked:
		fist = false
		return
	var joints: Array[Vector3] = []
	for joint in XRHandTracker.HAND_JOINT_MAX:
		var at := origin * hand.get_hand_joint_transform(joint)
		joints.append(at.origin)
		_joints.multimesh.set_instance_transform(joint, Transform3D(Basis(), at.origin))
	global_position = joints[XRHandTracker.HAND_JOINT_PALM]
	index_tip = joints[XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP]
	fist = is_fist(curl(joints), fist)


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
