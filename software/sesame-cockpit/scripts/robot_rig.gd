class_name RobotRig
extends Node3D
## An instance of models/sesame_robot.glb whose legs follow servo angles.
##
## Same rig as the App's viewer (app/flutter_sesame/web_viewer/src/viewer.js):
## joint nodes carry glTF extras sesame_joint, sesame_stand and sesame_sign,
## and a joint at logical angle `a` is rotated about its local +Y by
## sign * (a - stand) degrees from its rest (stand) pose.

const MODEL := preload("res://models/sesame_robot.glb")
## Channel order of the firmware's joint angles (BLE `joints`, /api/status).
const JOINT_ORDER: Array[String] = ["R1", "R2", "L1", "L2", "R4", "R3", "L3", "L4"]
## Servo-like speed for easing between status updates (degrees per second).
const SPEED_DPS := 360.0

var model: Node3D
var _joints := {}


func _init(material_override: Material = null) -> void:
	model = MODEL.instantiate()
	add_child(model)
	for node in model.find_children("*", "Node3D", true, false):
		var extras: Variant = node.get_meta("extras", null)
		if extras is Dictionary and extras.has("sesame_joint"):
			var stand := float(extras["sesame_stand"])
			_joints[String(extras["sesame_joint"])] = {
				"node": node, "base": node.transform.basis,
				"sign": float(extras["sesame_sign"]),
				"stand": stand, "current": stand, "target": stand,
			}
	if material_override != null:
		for mesh in model.find_children("*", "MeshInstance3D", true, false):
			(mesh as MeshInstance3D).material_override = material_override


func joint_names() -> Array:
	return _joints.keys()


## Angles in JOINT_ORDER; -1 (output off) or missing entries keep the
## joint where it is.
func set_angles(angles: Array) -> void:
	for i in mini(angles.size(), JOINT_ORDER.size()):
		var joint: Variant = _joints.get(JOINT_ORDER[i])
		var angle := float(angles[i])
		if joint != null and angle >= 0.0:
			joint["target"] = clampf(angle, 0.0, 180.0)


## Jumps to the targets without easing (tests, first status).
func snap() -> void:
	for joint in _joints.values():
		joint["current"] = joint["target"]
		_apply(joint)


func angle(joint_name: String) -> float:
	return _joints[joint_name]["current"]


func _process(delta: float) -> void:
	var step := SPEED_DPS * delta
	for joint in _joints.values():
		if joint["current"] != joint["target"]:
			joint["current"] = move_toward(joint["current"], joint["target"], step)
			_apply(joint)


func _apply(joint: Dictionary) -> void:
	var node: Node3D = joint["node"]
	var radians := deg_to_rad(joint["sign"] * (joint["current"] - joint["stand"]))
	var base: Basis = joint["base"]
	node.transform = Transform3D(base * Basis(Vector3.UP, radians), node.transform.origin)
