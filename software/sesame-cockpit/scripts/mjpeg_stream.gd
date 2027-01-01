class_name MjpegStream
extends Node
## Live video from the robot's MJPEG server (port 81, /stream) into
## [member texture]. JPEGs are decoded on the worker thread pool so the
## headset keeps its frame rate; a frame arriving while one is decoding
## replaces the waiting one, so the picture never lags behind.
##
## The robot serves one viewer at a time: while the phone App shows the
## camera, this waits until the App closes it.

const PORT := 81
const PATH := "/stream"
const CONNECT_TIMEOUT_MS := 5000
## Treats the stream as stalled after this long without data.
const STALL_TIMEOUT_MS := 3000
const RETRY_DELAY_MS := 1000
## Clockwise 90-degree turns applied to decoded frames (3 = 90 deg CCW for the
## robot's sideways-mounted camera).
const DEFAULT_QUARTER_TURNS := 3

## Stream server port (the firmware's is 81; tests use a mock).
var port := PORT
## Clockwise 90-degree turns (0-3) applied on the decode worker thread.
var quarter_turns := DEFAULT_QUARTER_TURNS
var texture := ImageTexture.new()
var fps := 0
## Short state for the cockpit display.
var state_text := "等待机器人"
var has_frame := false

var _host := ""
# A raw TCP connection rather than HTTPClient: Godot's chunked decoder
# rejected the robot's stream on the Quest ("HTTP Invalid chunk hex len"),
# and MjpegParser copes with the chunk framing itself.
var _tcp := StreamPeerTCP.new()
var _parser := MjpegParser.new()
var _state := _State.IDLE
var _response_head := PackedByteArray()
var _since_ms := 0
var _retry_at_ms := 0
var _decoding := false
var _waiting := PackedByteArray()
var _frames_this_second := 0
var _second_start_ms := 0

enum _State { IDLE, CONNECTING, HEADERS, BODY }


func start(host: String) -> void:
	if host == _host:
		return
	_host = host
	_restart(0)


func stop() -> void:
	_host = ""
	_tcp.disconnect_from_host()
	_state = _State.IDLE
	state_text = "等待机器人"


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if now - _second_start_ms >= 1000:
		fps = _frames_this_second
		_frames_this_second = 0
		_second_start_ms = now
	if _host.is_empty() or now < _retry_at_ms:
		return
	_tcp.poll()
	var status := _tcp.get_status()
	match _state:
		_State.IDLE:
			if _tcp.connect_to_host(_host, port) != OK:
				_fail("无法连接摄像头")
				return
			_state = _State.CONNECTING
			_since_ms = now
			state_text = "正在连接摄像头"
		_State.CONNECTING:
			if status == StreamPeerTCP.STATUS_CONNECTED:
				var request := "GET %s HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n" % [PATH, _host]
				_tcp.put_data(request.to_ascii_buffer())
				_state = _State.HEADERS
				_since_ms = now
			elif status == StreamPeerTCP.STATUS_ERROR or now - _since_ms > CONNECT_TIMEOUT_MS:
				_fail("无法连接摄像头")
		_State.HEADERS, _State.BODY:
			if status != StreamPeerTCP.STATUS_CONNECTED:
				_fail("视频流已断开")
				return
			_read(now)


func _read(now: int) -> void:
	var available := _tcp.get_available_bytes()
	if available <= 0:
		if now - _since_ms > (CONNECT_TIMEOUT_MS if _state == _State.HEADERS else STALL_TIMEOUT_MS):
			_fail("摄像头无响应（手机 App 是否正在看画面？）" if _state == _State.HEADERS
				else "视频流卡住，正在重连")
		return
	var result: Array = _tcp.get_partial_data(mini(available, 262144))
	if result[0] != OK:
		_fail("视频流读取出错")
		return
	_since_ms = now
	var data: PackedByteArray = result[1]
	if _state == _State.HEADERS:
		_response_head.append_array(data)
		var text := _response_head.get_string_from_ascii()
		var end := text.find("\r\n\r\n")
		if end < 0:
			if _response_head.size() > 4096:
				_fail("摄像头响应无效")
			return
		if not text.begins_with("HTTP/1.1 200") and not text.begins_with("HTTP/1.0 200"):
			_fail("摄像头返回错误：%s" % text.get_slice("\r\n", 0))
			return
		data = _response_head.slice(end + 4)
		_response_head = PackedByteArray()
		_state = _State.BODY
		# Kept in the device log to diagnose stream format problems.
		print("camera stream %s: %s | %s" % [_host, text.substr(0, end).replace("\r\n", " / "),
			data.slice(0, 64).get_string_from_ascii().c_escape()])
		state_text = "正在接收画面"
	var frames := _parser.push(data)
	if not frames.is_empty():
		_decode(frames[-1])


static func rotate_image(image: Image, turns: int) -> void:
	match posmod(turns, 4):
		1:
			image.rotate_90(CLOCKWISE)
		2:
			image.rotate_180()
		3:
			image.rotate_90(COUNTERCLOCKWISE)


func _decode(jpeg: PackedByteArray) -> void:
	if _decoding:
		_waiting = jpeg
		return
	_decoding = true
	WorkerThreadPool.add_task(_decode_task.bind(jpeg, quarter_turns), false, "decode camera frame")


func _decode_task(jpeg: PackedByteArray, turns: int) -> void:
	var image := Image.new()
	var ok := image.load_jpg_from_buffer(jpeg) == OK
	if ok:
		rotate_image(image, turns)
	_show.call_deferred(image if ok else null)


func _show(image: Image) -> void:
	_decoding = false
	if image != null and not _host.is_empty():
		if has_frame and texture.get_size() == Vector2(image.get_size()):
			texture.update(image)
		else:
			texture.set_image(image)
		has_frame = true
		_frames_this_second += 1
		state_text = "画面正常"
	if not _waiting.is_empty():
		var next := _waiting
		_waiting = PackedByteArray()
		_decode(next)


func _fail(reason: String) -> void:
	state_text = reason
	_restart(RETRY_DELAY_MS)


func _restart(delay_ms: int) -> void:
	_tcp.disconnect_from_host()
	_parser.reset()
	_state = _State.IDLE
	_response_head = PackedByteArray()
	_waiting = PackedByteArray()
	_retry_at_ms = Time.get_ticks_msec() + delay_ms
