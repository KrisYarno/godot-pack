# godot_pack_channel.gd — godot-pack command channel autoload.
#
# Implements a file-based command channel that the godot-pack-run CLI
# wrapper writes commands to. Polls at 50ms for command.json; on receive,
# atomic-renames to command.processing, parses, dispatches, writes
# result.json atomically (via .tmp + rename).
#
# Screenshots are deferred to RenderingServer.frame_post_draw so the
# captured image reflects a fully-drawn frame (no torn or null textures).
#
# Channel directory:
#   GODOT_PACK_CHANNEL_DIR env var if set, else user://godot-pack-channel/
#
# Commands (v1):
#   ping              — liveness check, returns {pong: true}
#   heartbeat         — alias for ping
#   get_state         — scene path, node count, viewport/window sizes, fps, pid
#   wait_frames       — awaits N frames before returning
#   screenshot        — captures viewport to PNG, returns path
#   goto_scene        — loads and changes to a packed scene
#   click_at          — simulates a left-click at viewport (x, y)
#   type_text         — simulates typing text via Input.parse_input_event
#   quit              — clean shutdown
#
# Result format:
#   { seq: N, cmd: "...", ok: bool, result: ..., error: ..., duration_ms: int, ts: float }

extends Node

const POLL_INTERVAL_SEC := 0.05       # 20 Hz polling
const HEARTBEAT_INTERVAL_SEC := 1.0
const IDLE_TIMEOUT_SEC := 1800.0      # 30 min, mirrors gstack /browse

var _channel_dir: String = ""
var _last_command_time: float = 0.0
var _pending_screenshot: Dictionary = {}


func _ready() -> void:
	# Test-run guard: when /godot-test invokes GUT headless, it sets
	# GODOT_PACK_DISABLE_CHANNEL=1 so this autoload stays dormant. Without
	# this, the channel would spin up a 50ms polling timer and write
	# heartbeat files alongside test runs, creating pointless background
	# noise in projects that have both /godot-run and /godot-test installed.
	if OS.get_environment("GODOT_PACK_DISABLE_CHANNEL") == "1":
		print("[godot-pack] channel disabled via GODOT_PACK_DISABLE_CHANNEL env var")
		return

	_channel_dir = _resolve_channel_dir()
	if _channel_dir == "":
		push_error("[godot-pack] could not resolve channel directory")
		get_tree().quit(1)
		return
	_ensure_dir(_channel_dir)
	_clear_stale_files()
	_write_ready_marker()
	_start_timers()
	RenderingServer.frame_post_draw.connect(_on_frame_post_draw)
	_last_command_time = Time.get_unix_time_from_system()
	print("[godot-pack] channel ready at %s (pid %d)" % [_channel_dir, OS.get_process_id()])


func _resolve_channel_dir() -> String:
	var env := OS.get_environment("GODOT_PACK_CHANNEL_DIR")
	if env != "":
		return env
	return ProjectSettings.globalize_path("user://godot-pack-channel")


func _ensure_dir(path: String) -> void:
	DirAccess.make_dir_recursive_absolute(path)


func _clear_stale_files() -> void:
	# Remove any leftover state from a previous run so the CLI wrapper
	# doesn't pick up results from a ghost session.
	for f in ["ready", "heartbeat", "command.json", "command.processing", "result.json", "result.json.tmp"]:
		var p := "%s/%s" % [_channel_dir, f]
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)


func _write_ready_marker() -> void:
	var path := "%s/ready" % _channel_dir
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("[godot-pack] failed to write ready marker at %s" % path)
		return
	f.store_string(JSON.stringify({
		"pid": OS.get_process_id(),
		"godot_version": Engine.get_version_info().get("string", "unknown"),
		"channel_dir": _channel_dir,
		"ts": Time.get_unix_time_from_system()
	}))
	f.close()


func _start_timers() -> void:
	var poll := Timer.new()
	poll.wait_time = POLL_INTERVAL_SEC
	poll.one_shot = false
	poll.autostart = true
	poll.timeout.connect(_poll_channel)
	add_child(poll)

	var hb := Timer.new()
	hb.wait_time = HEARTBEAT_INTERVAL_SEC
	hb.one_shot = false
	hb.autostart = true
	hb.timeout.connect(_on_heartbeat_tick)
	add_child(hb)


func _on_heartbeat_tick() -> void:
	# Refresh the heartbeat file so the CLI wrapper can detect liveness.
	var path := "%s/heartbeat" % _channel_dir
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"ts": Time.get_unix_time_from_system(), "pid": OS.get_process_id()}))
		f.close()

	# Idle timeout — if no commands for 30 min, shut down cleanly.
	var idle := Time.get_unix_time_from_system() - _last_command_time
	if idle > IDLE_TIMEOUT_SEC:
		print("[godot-pack] idle for %d s, shutting down" % int(idle))
		get_tree().quit(0)


func _poll_channel() -> void:
	var cmd_path := "%s/command.json" % _channel_dir
	if not FileAccess.file_exists(cmd_path):
		return

	# Atomic take: rename command.json → command.processing so the CLI
	# knows we've claimed it and concurrent polls don't double-dispatch.
	var proc_path := "%s/command.processing" % _channel_dir
	var err := DirAccess.rename_absolute(cmd_path, proc_path)
	if err != OK:
		# Another poll got it first, or it vanished between file_exists
		# and rename. Fine — try again next tick.
		return

	var content := _read_text(proc_path)
	if content == "":
		_write_error(-1, "empty command file")
		return

	var parsed = JSON.parse_string(content)
	if typeof(parsed) != TYPE_DICTIONARY:
		_write_error(-1, "command is not a JSON object: %s" % content)
		return

	var seq: int = int(parsed.get("seq", -1))
	var cmd: String = parsed.get("cmd", "")
	var args: Dictionary = parsed.get("args", {})

	_last_command_time = Time.get_unix_time_from_system()
	_dispatch(seq, cmd, args)


func _dispatch(seq: int, cmd: String, args: Dictionary) -> void:
	var start_ms := Time.get_ticks_msec()
	print("[godot-pack] dispatch seq=%d cmd=%s" % [seq, cmd])

	match cmd:
		"ping", "heartbeat":
			_write_result(seq, cmd, true, {"pong": true}, null, start_ms)

		"get_state":
			_write_result(seq, cmd, true, _get_state(), null, start_ms)

		"wait_frames":
			var n := int(args.get("n", 1))
			for _i in n:
				await get_tree().process_frame
			_write_result(seq, cmd, true, {"waited": n}, null, start_ms)

		"screenshot":
			# Stash the command; _on_frame_post_draw executes it after the
			# next frame is fully drawn. No direct capture here because
			# _poll_channel runs during _process, before drawing.
			_pending_screenshot = {
				"seq": seq,
				"args": args,
				"start_ms": start_ms
			}

		"goto_scene":
			var path: String = args.get("path", "")
			if path == "":
				_write_result(seq, cmd, false, null, "missing 'path' arg", start_ms)
				return
			var scene := load(path)
			if scene == null:
				_write_result(seq, cmd, false, null, "failed to load scene: %s" % path, start_ms)
				return
			var err := get_tree().change_scene_to_packed(scene)
			if err != OK:
				_write_result(seq, cmd, false, null, "change_scene_to_packed err=%d" % err, start_ms)
				return
			_write_result(seq, cmd, true, {"scene": path}, null, start_ms)

		"click_at":
			var x: float = float(args.get("x", 0.0))
			var y: float = float(args.get("y", 0.0))
			_simulate_click(Vector2(x, y))
			_write_result(seq, cmd, true, {"x": x, "y": y}, null, start_ms)

		"type_text":
			var text: String = args.get("text", "")
			_simulate_type(text)
			_write_result(seq, cmd, true, {"text_len": text.length()}, null, start_ms)

		"quit":
			_write_result(seq, cmd, true, {"goodbye": true}, null, start_ms)
			# Let the result.json write flush before quitting.
			await get_tree().create_timer(0.3).timeout
			get_tree().quit(0)

		_:
			_write_result(seq, cmd, false, null, "unknown command: %s" % cmd, start_ms)


func _on_frame_post_draw() -> void:
	if _pending_screenshot.is_empty():
		return
	var job := _pending_screenshot.duplicate()
	_pending_screenshot.clear()

	var seq: int = job["seq"]
	var args: Dictionary = job["args"]
	var start_ms: int = job["start_ms"]
	var cmd := "screenshot"

	var name_raw: String = args.get("name", "screenshot_%d" % seq)
	# Sanitize to a safe filename — no path separators, no traversal.
	# Renamed from "name" to avoid shadowing Node.name.
	var safe_name := name_raw.replace("/", "_").replace("\\", "_").replace("..", "_")

	var out_dir: String = args.get("out_dir", "%s/screenshots" % _channel_dir)
	_ensure_dir(out_dir)
	var out_path := "%s/%s.png" % [out_dir, safe_name]

	var tex := get_viewport().get_texture()
	if tex == null:
		_write_result(seq, cmd, false, null, "get_viewport().get_texture() returned null", start_ms)
		return
	var img := tex.get_image()
	if img == null:
		_write_result(seq, cmd, false, null, "tex.get_image() returned null", start_ms)
		return
	var err := img.save_png(out_path)
	if err != OK:
		_write_result(seq, cmd, false, null, "save_png err=%d" % err, start_ms)
		return

	_write_result(seq, cmd, true, {
		"path": out_path,
		"width": img.get_width(),
		"height": img.get_height(),
		"format": img.get_format()
	}, null, start_ms)


func _write_result(seq: int, cmd: String, ok: bool, result, error, start_ms: int) -> void:
	var payload := {
		"seq": seq,
		"cmd": cmd,
		"ok": ok,
		"result": result,
		"error": error,
		"duration_ms": Time.get_ticks_msec() - start_ms,
		"ts": Time.get_unix_time_from_system()
	}
	_write_json_atomic("%s/result.json" % _channel_dir, payload)


func _write_error(seq: int, msg: String) -> void:
	_write_result(seq, "unknown", false, null, msg, Time.get_ticks_msec())


func _write_json_atomic(path: String, data: Dictionary) -> void:
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_error("[godot-pack] failed to open %s" % tmp)
		return
	f.store_string(JSON.stringify(data))
	f.close()
	var err := DirAccess.rename_absolute(tmp, path)
	if err != OK:
		push_error("[godot-pack] failed to atomic-rename %s -> %s (err=%d)" % [tmp, path, err])


func _read_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var content := f.get_as_text()
	f.close()
	return content


func _get_state() -> Dictionary:
	var scene_path := ""
	var cs := get_tree().current_scene
	if cs != null:
		scene_path = cs.scene_file_path
	var vp_size := get_viewport().get_visible_rect().size
	var win_size := DisplayServer.window_get_size()
	return {
		"scene": scene_path,
		"node_count": get_tree().get_node_count(),
		"viewport_size": [vp_size.x, vp_size.y],
		"window_size": [win_size.x, win_size.y],
		"fps": Engine.get_frames_per_second(),
		"time": Time.get_unix_time_from_system(),
		"pid": OS.get_process_id(),
		"godot_version": Engine.get_version_info().get("string", "unknown")
	}


func _simulate_click(pos: Vector2) -> void:
	var press := InputEventMouseButton.new()
	press.position = pos
	press.global_position = pos
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	Input.parse_input_event(press)

	var release := InputEventMouseButton.new()
	release.position = pos
	release.global_position = pos
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	Input.parse_input_event(release)


func _simulate_type(text: String) -> void:
	for c in text:
		var press := InputEventKey.new()
		press.pressed = true
		press.unicode = c.unicode_at(0)
		Input.parse_input_event(press)

		var release := InputEventKey.new()
		release.pressed = false
		release.unicode = c.unicode_at(0)
		Input.parse_input_event(release)
