class_name RobotLink
extends Node
## Wi-Fi link to the robot's HTTP API (firmware/espidf/main/web_controller.cpp).
##
## - Finds the robot by probing GET /api/status on the headset's /24 subnet
##   (or the address saved from last time) and remembers it.
## - Polls /api/status for the current command, joint angles and gimbal.
## - Drives with POST /api/drive, repeated while a move is held: the robot
##   stops by itself 600 ms after the last one, so a crash or Wi-Fi drop
##   here cannot leave it walking.
## - Aims the camera gimbal with POST /api/gimbal.
## - Tells where the camera video is: the robot itself, or its ESP32-CAM
##   camera module when /api/status reports `camIp`.
##
## Requests go over two keep-alive connections (control and gimbal) so the
## 20 Hz gimbal stream never delays a stop.

signal robot_found(ip: String)
## The camera's host changed; empty while the ESP32-CAM module is offline.
signal camera_changed(host: String)

enum State { SEARCHING, CONNECTED, LOST }

const HTTP_PORT := 80
const STATUS_PERIOD_MS := 300
const DRIVE_PERIOD_MS := 200
const GIMBAL_PERIOD_MS := 50
## Without a status answer for this long the link counts as lost.
const LOST_AFTER_MS := 2000
## Lost this long: search the network again (the robot may have a new IP).
const RESEARCH_AFTER_MS := 15000
const PROBE_TIMEOUT_S := 1.5
const PROBE_PARALLEL := 32
const CONFIG_PATH := "user://cockpit.cfg"

## API port (the firmware's is 80; tests use a mock).
var http_port := HTTP_PORT
var state := State.SEARCHING
var ip := ""
## Last /api/status answer.
var status := {}
## Local drive request being held ("stop" when none).
var move := "stop"
## Short state for the cockpit display.
var search_text := ""
## Host serving :81/stream (see [method camera_host_for]).
var camera_host := ""
## Whether the robot reports a separate ESP32-CAM camera module.
var camera_module := false

var _control: HttpLane
var _gimbal: HttpLane
var _last_status_ok_ms := 0
var _next_status_ms := 0
var _next_drive_ms := 0
var _next_gimbal_ms := 0
var _gimbal_target := Vector2i(-1, -1)
var _gimbal_sent := Vector2i(-1, -1)
var _lost_since_ms := 0

var _candidates: PackedStringArray = []
var _next_candidate := 0
var _probing := 0
var _rescan_at_ms := 0


func _ready() -> void:
	_control = HttpLane.new(http_port)
	_gimbal = HttpLane.new(http_port)
	var config := ConfigFile.new()
	if config.load(CONFIG_PATH) == OK:
		var saved: String = config.get_value("robot", "ip", "")
		if not saved.is_empty():
			# Tried first; the scan follows if it does not answer.
			_candidates.append(saved)
	_start_scan(false)


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	_control.poll()
	_gimbal.poll()
	match state:
		State.SEARCHING:
			_scan_tick(now)
		State.CONNECTED, State.LOST:
			_link_tick(now)


## Holds a move ("forward", "backward", "left", "right") or releases it
## ("stop"). A new move is sent at once, then refreshed while held.
func set_drive(new_move: String) -> void:
	if new_move == move:
		return
	move = new_move
	_next_drive_ms = 0
	if move == "stop" and state != State.SEARCHING:
		_send_drive()


## Stops walking and interrupts any motion the robot is running.
func emergency_stop() -> void:
	move = "stop"
	if state == State.SEARCHING:
		return
	_send_drive()
	_control.send("command", HTTPClient.METHOD_POST, "/api/command",
		JSON.stringify({"command": "stop"}))


## Runs a one-shot motion such as "wave" (`/api/command`).
func run_command(command: String) -> void:
	if state == State.SEARCHING:
		return
	_control.send("command", HTTPClient.METHOD_POST, "/api/command",
		JSON.stringify({"command": command}))


## Follows a head direction (pan, tilt); sent at most every 50 ms and only
## when it changes.
func aim_gimbal(target: Vector2i) -> void:
	_gimbal_target = target


## Moves the gimbal back to center (smoothly, at the firmware's move speed).
func center_gimbal() -> void:
	_gimbal_target = Vector2i(-1, -1)
	_gimbal_sent = Vector2i(-1, -1)
	if state != State.SEARCHING:
		_gimbal.send("gimbal", HTTPClient.METHOD_POST, "/api/gimbal",
			JSON.stringify({"pan": 90, "tilt": 90}))


func joints() -> Array:
	return status.get("joints", [])


## The camera is on the robot unless the firmware reports an ESP32-CAM
## module with `camIp` (empty while the module is offline).
static func camera_host_for(data: Dictionary, robot_ip: String) -> String:
	return String(data["camIp"]) if data.has("camIp") else robot_ip


func _update_camera() -> void:
	camera_module = status.has("camIp")
	var host := camera_host_for(status, ip)
	if host != camera_host:
		camera_host = host
		camera_changed.emit(host)


func _link_tick(now: int) -> void:
	if now >= _next_status_ms:
		_next_status_ms = now + STATUS_PERIOD_MS
		_control.send("status", HTTPClient.METHOD_GET, "/api/status", "", _on_status)
	if move != "stop" and now >= _next_drive_ms:
		_next_drive_ms = now + DRIVE_PERIOD_MS
		_send_drive()
	if _gimbal_target.x >= 0 and _gimbal_target != _gimbal_sent and now >= _next_gimbal_ms:
		_next_gimbal_ms = now + GIMBAL_PERIOD_MS
		_gimbal_sent = _gimbal_target
		_gimbal.send("gimbal", HTTPClient.METHOD_POST, "/api/gimbal", JSON.stringify(
			{"pan": _gimbal_target.x, "tilt": _gimbal_target.y, "track": 1}))
	if state == State.CONNECTED and now - _last_status_ok_ms > LOST_AFTER_MS:
		state = State.LOST
		_lost_since_ms = now
	elif state == State.LOST and now - _lost_since_ms > RESEARCH_AFTER_MS:
		_start_scan(true)


func _send_drive() -> void:
	_control.send("drive", HTTPClient.METHOD_POST, "/api/drive",
		JSON.stringify({"move": move}))


func _on_status(code: int, body: String) -> void:
	if code != 200:
		return
	var data: Variant = JSON.parse_string(body)
	if data is Dictionary and data.has("currentCommand"):
		status = data
		_last_status_ok_ms = Time.get_ticks_msec()
		state = State.CONNECTED
		_update_camera()


# --- Discovery -------------------------------------------------------------

func _start_scan(keep_ip_first: bool) -> void:
	state = State.SEARCHING
	status = {}
	_control.set_host("")
	_gimbal.set_host("")
	if keep_ip_first and not ip.is_empty() and not _candidates.has(ip):
		_candidates.insert(0, ip)
	for address in IP.get_local_addresses():
		if not _is_private_ipv4(address):
			continue
		var prefix := address.substr(0, address.rfind("."))
		for i in range(1, 255):
			var candidate := "%s.%d" % [prefix, i]
			if candidate != address and not _candidates.has(candidate):
				_candidates.append(candidate)
	_next_candidate = 0
	search_text = "正在搜索机器人…"
	if _candidates.is_empty():
		search_text = "头显未连接 Wi-Fi"
		_rescan_at_ms = Time.get_ticks_msec() + 3000


func _scan_tick(now: int) -> void:
	if _candidates.is_empty() or (_next_candidate >= _candidates.size() and _probing == 0):
		if _rescan_at_ms == 0:
			_rescan_at_ms = now + 3000
			search_text = "未找到机器人：请确认它和头显在同一 Wi-Fi，3 秒后重试"
		elif now >= _rescan_at_ms:
			_rescan_at_ms = 0
			_candidates.clear()
			_start_scan(true)
		return
	while _probing < PROBE_PARALLEL and _next_candidate < _candidates.size():
		var candidate := _candidates[_next_candidate]
		_next_candidate += 1
		var probe := HTTPRequest.new()
		probe.timeout = PROBE_TIMEOUT_S
		add_child(probe)
		probe.request_completed.connect(_on_probe.bind(candidate, probe))
		if probe.request("http://%s:%d/api/status" % [candidate, http_port]) == OK:
			_probing += 1
		else:
			probe.queue_free()
	search_text = "正在搜索机器人… %d/%d" % [_next_candidate, _candidates.size()]


func _on_probe(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray,
		candidate: String, probe: HTTPRequest) -> void:
	probe.queue_free()
	_probing -= 1
	if state != State.SEARCHING or result != HTTPRequest.RESULT_SUCCESS or code != 200:
		return
	var data: Variant = JSON.parse_string(body.get_string_from_utf8())
	if not (data is Dictionary and data.has("currentCommand") and data.has("camera")):
		return
	ip = candidate
	status = data
	state = State.CONNECTED
	_last_status_ok_ms = Time.get_ticks_msec()
	_candidates.clear()
	_control.set_host(ip)
	_gimbal.set_host(ip)
	var config := ConfigFile.new()
	config.load(CONFIG_PATH)
	config.set_value("robot", "ip", ip)
	config.save(CONFIG_PATH)
	robot_found.emit(ip)
	_update_camera()


static func _is_private_ipv4(address: String) -> bool:
	var parts := address.split(".")
	if parts.size() != 4 or not address.is_valid_ip_address():
		return false
	var a := parts[0].to_int()
	var b := parts[1].to_int()
	return a == 10 or (a == 192 and b == 168) or (a == 172 and b >= 16 and b <= 31)


## One keep-alive HTTP/1.1 connection with a small request queue. Requests
## share a key per purpose; a newer request replaces a queued one with the
## same key (only the latest drive, gimbal or status matters).
class HttpLane:
	const TIMEOUT_MS := 2000
	const RETRY_DELAY_MS := 500
	const HEADERS: PackedStringArray = [
		"Content-Type: application/json", "Connection: keep-alive"]

	var _port: int
	var _host := ""
	var _http := HTTPClient.new()
	var _order: Array[String] = []
	var _pending := {}
	var _current := {}
	var _body := PackedByteArray()
	var _got_response := false
	var _busy_since_ms := 0
	var _retry_at_ms := 0

	func _init(port: int) -> void:
		_port = port

	func set_host(host: String) -> void:
		if host == _host:
			return
		_host = host
		_http.close()
		_order.clear()
		_pending.clear()
		_current = {}

	func send(key: String, method: int, path: String, body := "",
			done := Callable()) -> void:
		if _host.is_empty():
			return
		if not _pending.has(key):
			_order.append(key)
		_pending[key] = {"method": method, "path": path, "body": body, "done": done}

	func poll() -> void:
		if _host.is_empty():
			return
		var now := Time.get_ticks_msec()
		if now < _retry_at_ms:
			return
		if _busy_since_ms > 0 and now - _busy_since_ms > TIMEOUT_MS:
			_fail(now)
			return
		_http.poll()
		match _http.get_status():
			HTTPClient.STATUS_DISCONNECTED:
				if not _current.is_empty():
					# The server may close after answering.
					if _got_response:
						_finish()
					else:
						_fail(now)
						return
				if _order.is_empty():
					return
				if _http.connect_to_host(_host, _port) != OK:
					_fail(now)
					return
				_busy_since_ms = now
			HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING, \
			HTTPClient.STATUS_REQUESTING:
				pass
			HTTPClient.STATUS_CONNECTED:
				if not _current.is_empty():
					_finish()
				if not _order.is_empty():
					_start(now)
				else:
					_busy_since_ms = 0
			HTTPClient.STATUS_BODY:
				_got_response = true
				while _http.get_status() == HTTPClient.STATUS_BODY:
					var chunk := _http.read_response_body_chunk()
					if chunk.is_empty():
						break
					_body.append_array(chunk)
					_http.poll()
			_:
				_fail(now)

	func _start(now: int) -> void:
		var key: String = _order.pop_front()
		_current = _pending[key]
		_pending.erase(key)
		_body.clear()
		_got_response = false
		_busy_since_ms = now
		if _http.request(_current.method, _current.path, HEADERS, _current.body) != OK:
			_fail(now)

	func _finish() -> void:
		var done: Callable = _current.done
		_current = {}
		_busy_since_ms = 0
		if done.is_valid():
			done.call(_http.get_response_code(), _body.get_string_from_utf8())

	func _fail(now: int) -> void:
		if not _current.is_empty():
			var done: Callable = _current.done
			_current = {}
			if done.is_valid():
				done.call(0, "")
		_http.close()
		_busy_since_ms = 0
		_retry_at_ms = now + RETRY_DELAY_MS
