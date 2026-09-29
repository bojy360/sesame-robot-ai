class_name MjpegParser
extends RefCounted
## Splits the firmware's multipart MJPEG stream (web_controller.cpp) into
## JPEG frames. Every part carries a Content-Length header:
##   \r\n--sesameframe\r\nContent-Type: image/jpeg\r\nContent-Length: N\r\n\r\n<N bytes>
##
## The body may still carry HTTP chunked framing: esp_http_server sends each
## part header and each JPEG as its own chunk, so a "\r\n<hex>\r\n" size line
## sits between a header and its JPEG. The parser skips it by starting the
## frame at the JPEG start marker (FF D8) right after the header; the JPEG
## itself is one chunk and therefore contiguous.

## Part headers are short; a buffer start without one within this many bytes
## is out of sync.
const HEADER_WINDOW := 256
## Drops the buffer if frames stop parsing, instead of growing forever.
const MAX_BUFFER := 2_000_000
## Chunk framing between a part header and its JPEG ("\r\n" + hex size + "\r\n").
const SOI_WINDOW := 16

var _buffer := PackedByteArray()


## Adds received bytes; returns the complete JPEG frames they finish.
func push(chunk: PackedByteArray) -> Array[PackedByteArray]:
	_buffer.append_array(chunk)
	var frames: Array[PackedByteArray] = []
	while not _buffer.is_empty():
		# Only the header is decoded as text; JPEG bytes after it may hold
		# NULs, which end the string early but never before the header.
		var head := _buffer.slice(0, mini(_buffer.size(), HEADER_WINDOW)).get_string_from_ascii()
		var header_end := head.find("\r\n\r\n")
		if header_end < 0:
			if _buffer.size() >= HEADER_WINDOW:
				_resync()
				continue
			break
		var start := header_end + 4
		var field := head.findn("content-length:")
		if field < 0 or field > header_end:
			# Preamble or a part without a length: skip its header.
			_buffer = _buffer.slice(start)
			continue
		var line_end := head.find("\r\n", field)
		var length := head.substr(field + 15, line_end - field - 15).strip_edges().to_int()
		if length <= 0:
			_buffer = _buffer.slice(start)
			continue
		var soi := _find_soi(start)
		if soi == -1:
			break
		if soi == -2:
			# No JPEG after this header: skip it.
			_buffer = _buffer.slice(start)
			continue
		if _buffer.size() < soi + length:
			break
		frames.append(_buffer.slice(soi, soi + length))
		_buffer = _buffer.slice(soi + length)
	if _buffer.size() > MAX_BUFFER:
		_buffer.clear()
	return frames


## Index of the JPEG start marker within SOI_WINDOW bytes of [param from];
## -1 if more data is needed, -2 if there is none.
func _find_soi(from: int) -> int:
	var end := mini(_buffer.size() - 1, from + SOI_WINDOW)
	for i in range(from, end):
		if _buffer[i] == 0xFF and _buffer[i + 1] == 0xD8:
			return i
	return -1 if _buffer.size() < from + SOI_WINDOW + 1 else -2


func reset() -> void:
	_buffer.clear()


## Skips to the next part boundary ("--" at a line start).
func _resync() -> void:
	var text := _buffer.slice(1, mini(_buffer.size(), 65536)).get_string_from_ascii()
	var next := text.find("\r\n--")
	if next < 0:
		_buffer.clear()
	else:
		_buffer = _buffer.slice(next + 1)
