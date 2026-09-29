class_name DriveLogic
extends RefCounted
## Maps cockpit controls to robot commands. Pure functions, unit tested in
## tests/run_tests.gd.

## Throttle lever travel (of -1..1) before the robot starts walking.
const THROTTLE_DEADZONE := 0.35
## Turn stick travel before the robot turns; turning wins when the stick is
## deflected at least as far as the throttle.
const TURN_DEADZONE := 0.5


## `/api/drive` move for the throttle (forward positive) and turn stick
## (right positive), both in -1..1. The gait cannot walk and turn at once.
static func move_for(throttle: float, turn: float) -> String:
	if absf(turn) >= TURN_DEADZONE and absf(turn) >= absf(throttle):
		return "right" if turn > 0.0 else "left"
	if throttle >= THROTTLE_DEADZONE:
		return "forward"
	if throttle <= -THROTTLE_DEADZONE:
		return "backward"
	return "stop"


## Gimbal (pan, tilt) for a head orientation relative to the cockpit, where
## looking straight ahead is -Z: 90/90 is center, pan grows to the left and
## tilt upward, matching the firmware's logical angles.
static func gimbal_for_head(head: Basis) -> Vector2i:
	var forward := -head.z
	var yaw := rad_to_deg(atan2(-forward.x, -forward.z))
	var pitch := rad_to_deg(asin(clampf(forward.y, -1.0, 1.0)))
	return Vector2i(
		clampi(roundi(90.0 + yaw), 0, 180),
		clampi(roundi(90.0 + pitch), 0, 180))


## Chinese label for a move, for the cockpit display.
static func label(move: String) -> String:
	match move:
		"forward": return "前进"
		"backward": return "后退"
		"left": return "左转"
		"right": return "右转"
		"stop": return "停止"
		"stand": return "站立"
		"rest": return "休息"
	return move
