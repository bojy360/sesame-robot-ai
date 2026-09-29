class_name GrabLever
extends Node3D
## A lever that pivots at this node's origin and tilts its handle toward
## [member tilt_dir]. Grab it with a controller's grip near the handle and
## move the hand; let go and it springs back to center, so releasing the
## controls always stops the robot. A thumbstick can drive it too
## ([method drive_external]).

signal grabbed(controller: Node3D)
signal released

## Direction (in the parent's space) the handle moves for a positive value.
@export var tilt_dir := Vector3.FORWARD
@export var max_angle_deg := 30.0
## Pivot to handle-knob distance.
@export var handle_height := 0.2
@export var grab_radius := 0.12
## Spring back to center, in value units per second.
@export var return_rate := 5.0

## Current deflection in -1..1.
var value := 0.0
var holder: Node3D = null

var _external := 0.0
var _external_active := false


func handle_position() -> Vector3:
	return global_transform * Vector3(0.0, handle_height, 0.0)


## Takes the lever if [param hand] is close enough to the handle.
func try_grab(hand: Node3D) -> bool:
	if holder != null or hand.global_position.distance_to(handle_position()) > grab_radius:
		return false
	holder = hand
	grabbed.emit(hand)
	return true


func release(hand: Node3D) -> void:
	if holder == hand:
		holder = null
		released.emit()


## Thumbstick input; [param active] false hands control back to the spring.
func drive_external(amount: float, active: bool) -> void:
	_external = clampf(amount, -1.0, 1.0)
	_external_active = active


func _process(delta: float) -> void:
	if holder != null:
		value = value_for_hand(holder.global_position)
	elif _external_active:
		value = move_toward(value, _external, 8.0 * delta)
	else:
		value = move_toward(value, 0.0, return_rate * delta)
	_apply()


## Deflection for a hand at [param hand_global]: the angle of the
## pivot-to-hand direction in the plane of travel.
func value_for_hand(hand_global: Vector3) -> float:
	var parent_space: Transform3D = (get_parent() as Node3D).global_transform
	var offset: Vector3 = parent_space.affine_inverse() * hand_global - position
	var dir := tilt_dir.normalized()
	var tilt := atan2(offset.dot(dir), offset.y)
	return clampf(rad_to_deg(tilt) / max_angle_deg, -1.0, 1.0)


func _apply() -> void:
	var axis := Vector3.UP.cross(tilt_dir.normalized()).normalized()
	transform.basis = Basis(axis, deg_to_rad(value * max_angle_deg))
