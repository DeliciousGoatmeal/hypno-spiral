extends Node3D
## Hypno Spiral for Meta Quest: Godot 4 / OpenXR port of the WebXR app in ../www.
##
## Two VR layouts, same as the web version:
##   screen     a big curved wall in front of you that stays put in the room
##   immersive  the spiral wraps your whole view (spiral centre straight ahead, at infinity)
##
## Quest controls: trigger pause | grip recenter | stick up/down speed | A style | B invert
##                 X wobble | Y reverse | right stick click screen<->immersive | hold left stick click: exit
## Desktop (no headset): same keys as the original script, D W Space R I M + -, drag to look around.

const DEFAULT_SPEED: float = TAU / 5.0      # one turn every 5 seconds (same as the script)
const MIN_SPEED: float = 0.1
const MAX_SPEED: float = 30.0
const TURNS_DRONE: float = 8.0              # turns centre -> top / shorter edge (same as the script)
const TURNS_CLASSIC: float = 7.0
const LN2: float = 0.6931471805599453

const SCREEN_RADIUS: float = 2.0            # curved wall, metres
const SCREEN_HEIGHT: float = 2.0
const SCREEN_ARC: float = 1.9198621771937625  # 110 degrees
const VIRT_H: float = 1000.0                # the shader works in "pixels"; use ~1000 tall surfaces
const IMM_RES := Vector2(3600.0, 1800.0)
const IMM_K: float = 1500.0
const BOX_SIZE: float = 100.0               # immersive cube around the head (only its direction matters)
const SETTINGS_PATH: String = "user://settings.cfg"

var angle: float = 0.0
var speed: float = DEFAULT_SPEED
var paused: bool = false
var inverted: bool = true                   # white spiral on black: easier on the eyes in a headset
var drone: bool = true
var wobble: bool = true
var immersive: bool = true                  # full view (spiral fills your whole field of view); false = curved wall

var in_xr: bool = false
var xr_interface: XRInterface
var origin: XROrigin3D
var camera: XRCamera3D
var controllers: Dictionary = {}            # tracker name -> XRController3D
var sticks: Dictionary = {&"left_hand": Vector2.ZERO, &"right_hand": Vector2.ZERO}
var wall: MeshInstance3D
var box: MeshInstance3D
var mat_wall: ShaderMaterial
var mat_box: ShaderMaterial
var save_timer: Timer
var persist: bool = true

var anchored: bool = false
var need_recenter: bool = true
var hint: Label3D
var hint_until_ms: int = 0
var anchor_basis: Basis = Basis.IDENTITY
var exit_hold: float = 0.0
var left_click_held: bool = false

# desktop preview / test hooks
var look_yaw: float = 0.0
var look_pitch: float = 0.0
var shot_path: String = ""
var shot_frames: int = 0
var frame_count: int = 0


func _ready() -> void:
	_load_settings()
	_build_scene()
	_init_xr()
	_apply_args()                                      # (test --yaw/--pitch are applied in _process, after anchoring)


# --------------------------------------------------------------- setup ----
func _build_scene() -> void:
	origin = XROrigin3D.new()
	add_child(origin)
	camera = XRCamera3D.new()
	camera.near = 0.05
	camera.far = 200.0
	origin.add_child(camera)
	for tracker: StringName in [&"left_hand", &"right_hand"]:
		var c := XRController3D.new()
		c.tracker = tracker
		origin.add_child(c)
		c.button_pressed.connect(_on_button_pressed.bind(tracker))
		c.button_released.connect(_on_button_released.bind(tracker))
		c.input_vector2_changed.connect(_on_vector2.bind(tracker))
		controllers[tracker] = c

	var shader: Shader = load("res://spiral.gdshader")
	mat_wall = ShaderMaterial.new()
	mat_wall.shader = shader
	mat_wall.set_shader_parameter("mode", 0)
	mat_wall.set_shader_parameter("res", Vector2(VIRT_H * SCREEN_RADIUS * SCREEN_ARC / SCREEN_HEIGHT, VIRT_H))
	mat_box = ShaderMaterial.new()
	mat_box.shader = shader
	mat_box.set_shader_parameter("mode", 1)
	mat_box.set_shader_parameter("res", IMM_RES)
	mat_box.set_shader_parameter("k", IMM_K)

	wall = MeshInstance3D.new()
	wall.mesh = _make_wall_mesh()
	wall.material_override = mat_wall
	wall.visible = false
	add_child(wall)

	var cube := BoxMesh.new()
	cube.size = Vector3.ONE * BOX_SIZE
	box = MeshInstance3D.new()
	box.mesh = cube
	box.material_override = mat_box
	box.visible = false
	add_child(box)

	# A short on-screen hint after start-up (also proves the app is alive and positioned).
	hint = Label3D.new()
	hint.text = "Hypno Spiral\nTrigger: pause    Grip: recenter\nA: style    B: invert    Stick: speed\nRight stick click: full view / screen\n\nMoving high-contrast pattern. Stop if you feel unwell."
	hint.font_size = 64
	hint.pixel_size = 0.0012
	hint.outline_size = 16
	hint.modulate = Color.WHITE
	hint.outline_modulate = Color.BLACK
	hint.shaded = false
	hint.double_sided = true
	hint.no_depth_test = true
	hint.render_priority = 10
	hint.outline_render_priority = 9
	hint.visible = false
	add_child(hint)

	var backing_mat := StandardMaterial3D.new()          # dark panel so the text reads over the stripes
	backing_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	backing_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	backing_mat.albedo_color = Color(0.0, 0.0, 0.0, 0.85)
	backing_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	backing_mat.no_depth_test = true
	backing_mat.render_priority = 8
	var quad := QuadMesh.new()
	quad.size = Vector2(2.15, 0.64)
	quad.material = backing_mat
	var backing := MeshInstance3D.new()
	backing.mesh = quad
	hint.add_child(backing)

	save_timer = Timer.new()
	save_timer.one_shot = true
	save_timer.wait_time = 0.5
	save_timer.timeout.connect(_save_settings)
	add_child(save_timer)


func _make_wall_mesh() -> ArrayMesh:
	# A cylinder section centred on the origin (the viewer), facing -Z. v = 0 at the top.
	var cols: int = 64
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	for i in range(cols + 1):
		var u: float = float(i) / float(cols)
		var az: float = (u - 0.5) * SCREEN_ARC
		var x: float = SCREEN_RADIUS * sin(az)
		var z: float = -SCREEN_RADIUS * cos(az)
		verts.append(Vector3(x, SCREEN_HEIGHT * 0.5, z))
		uvs.append(Vector2(u, 0.0))
		verts.append(Vector3(x, -SCREEN_HEIGHT * 0.5, z))
		uvs.append(Vector2(u, 1.0))
	for i in range(cols):
		var a: int = 2 * i
		idx.append_array(PackedInt32Array([a, a + 1, a + 2, a + 2, a + 1, a + 3]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m


func _init_xr() -> void:
	xr_interface = XRServer.find_interface("OpenXR")
	if xr_interface and xr_interface.is_initialized():
		in_xr = true
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		get_viewport().use_xr = true
		xr_interface.pose_recentered.connect(func() -> void: need_recenter = true)   # Quest long-press recenter
		xr_interface.connect("session_begun", _on_session_begun)
		xr_interface.connect("session_focussed", func() -> void: need_recenter = true)   # headset put back on
		print("[hypno] OpenXR initialised")
	else:
		camera.position = Vector3(0.0, 1.6, 0.0)       # no headset: plain camera at eye height
		print("[hypno] no OpenXR, using the desktop camera")


func _on_session_begun() -> void:
	var rates: Array = xr_interface.call("get_available_display_refresh_rates")
	if rates.has(90.0):
		xr_interface.call("set_display_refresh_rate", 90.0)


# --------------------------------------------------------------- frame ----
func _process(delta: float) -> void:
	delta = minf(delta, 0.1)
	frame_count += 1
	if not paused:
		angle = fposmod(angle + speed * delta, TAU)

	var stick_y: float = 0.0                               # stick up = faster (doubles per second at full tilt)
	for hand: StringName in sticks:
		var v: Vector2 = sticks[hand]
		if absf(v.y) > 0.25:
			stick_y += v.y
	if stick_y != 0.0:
		_change_speed(exp(LN2 * stick_y * delta))

	if left_click_held:                                    # hold the left stick click for 1 s to exit
		exit_hold += delta
		if exit_hold > 1.0:
			_save_settings()
			get_tree().quit()
	else:
		exit_hold = 0.0

	if need_recenter:
		_try_recenter()
	if shot_path != "" and frame_count == 3 and not in_xr:     # test hook: turn the head after anchoring
		camera.rotation = Vector3(look_pitch, look_yaw, 0.0)
	if anchored and immersive:
		box.global_transform = Transform3D(anchor_basis, camera.global_position)   # sits at infinity
	wall.visible = anchored and not immersive
	box.visible = anchored and immersive
	_update_shader()
	if hint.visible and Time.get_ticks_msec() > hint_until_ms:
		hint.visible = false
	if frame_count == 1 or frame_count == 60 or frame_count == 240:
		print("[hypno] frame ", frame_count, " cam=", camera.global_transform.origin, " anchored=", anchored,
			" immersive=", immersive, " drone=", drone, " tracking=", (xr_interface.get_tracking_status() if in_xr else -1))

	if shot_path != "" and frame_count >= shot_frames:
		get_viewport().get_texture().get_image().save_png(shot_path)
		get_tree().quit()


func _update_shader() -> void:
	var m: ShaderMaterial = mat_box if immersive else mat_wall
	m.set_shader_parameter("angle", angle)
	m.set_shader_parameter("drone", 1.0 if drone else 0.0)
	m.set_shader_parameter("turns", TURNS_DRONE if drone else TURNS_CLASSIC)
	m.set_shader_parameter("inverted", 1.0 if inverted else 0.0)
	m.set_shader_parameter("wobble", 1.0 if wobble else 0.0)


# Put the screen / spiral centre where the head is looking right now (roll removed, pitch kept,
# so it also works lying down).
func _try_recenter() -> void:
	var t: Transform3D = camera.global_transform
	if in_xr:
		# Wait for the first real head pose (a tracked pose is never exactly the identity), but
		# give up waiting after ~2 s so the spiral always appears.
		var pose_arrived: bool = t.origin.length() > 0.05 or not t.basis.is_equal_approx(Basis.IDENTITY)
		if not pose_arrived and frame_count < 180:
			return
	var right_v := Vector3(t.basis.x.x, 0.0, t.basis.x.z)  # head's +X, flattened to horizontal
	if right_v.length() < 1e-3:
		return
	right_v = right_v.normalized()
	var fwd: Vector3 = -t.basis.z
	fwd -= right_v * fwd.dot(right_v)                      # remove any component along "right"
	if fwd.length() < 1e-3:
		return
	fwd = fwd.normalized()
	var back: Vector3 = -fwd
	var up_v: Vector3 = back.cross(right_v)
	anchor_basis = Basis(right_v, up_v, back)
	wall.global_transform = Transform3D(anchor_basis, t.origin)
	anchored = true
	need_recenter = false
	hint.global_transform = Transform3D(anchor_basis, t.origin) * Transform3D(Basis.IDENTITY, Vector3(0.0, -0.3, -1.6))
	hint.visible = true
	hint_until_ms = Time.get_ticks_msec() + 10000
	print("[hypno] anchored at ", t.origin, " frame ", frame_count, " immersive=", immersive)


# --------------------------------------------------------------- input ----
func _act(action: String, hand: StringName = &"") -> void:
	match action:
		"pause": paused = not paused
		"style": drone = not drone
		"invert": inverted = not inverted
		"wobble": wobble = not wobble
		"reverse": speed = -speed
		"mode": immersive = not immersive
	_queue_save()
	_buzz(hand)


func _change_speed(factor: float) -> void:
	var sign_v: float = 1.0 if speed >= 0.0 else -1.0
	speed = sign_v * clampf(absf(speed) * factor, MIN_SPEED, MAX_SPEED)
	_queue_save()


func _buzz(hand: StringName, amplitude: float = 0.5, duration: float = 0.03) -> void:
	if controllers.has(hand):
		var c: XRController3D = controllers[hand]
		c.trigger_haptic_pulse("haptic", 0.0, amplitude, duration, 0.0)


func _on_button_pressed(action: String, hand: StringName) -> void:
	var is_right: bool = hand == &"right_hand"
	match action:
		"trigger_click": _act("pause", hand)
		"grip_click":
			need_recenter = true
			_buzz(hand)
		"ax_button": _act("style" if is_right else "wobble", hand)       # A / X
		"by_button": _act("invert" if is_right else "reverse", hand)     # B / Y
		"primary_click":
			if is_right:
				_act("mode", hand)
			else:
				left_click_held = true


func _on_button_released(action: String, hand: StringName) -> void:
	if action == "primary_click" and hand == &"left_hand":
		left_click_held = false


func _on_vector2(action: String, value: Vector2, hand: StringName) -> void:
	if action == "primary":
		sticks[hand] = value


func _unhandled_key_input(event: InputEvent) -> void:
	var e := event as InputEventKey
	if e == null or not e.pressed or e.echo:
		return
	match e.keycode:
		KEY_D: _act("style")
		KEY_W: _act("wobble")
		KEY_SPACE: _act("pause")
		KEY_R: _act("reverse")
		KEY_I: _act("invert")
		KEY_M: _act("mode")
		KEY_G: need_recenter = true
		KEY_EQUAL, KEY_PLUS, KEY_KP_ADD: _change_speed(1.25)
		KEY_MINUS, KEY_KP_SUBTRACT: _change_speed(0.8)
		KEY_ESCAPE, KEY_Q:
			_save_settings()
			get_tree().quit()


func _unhandled_input(event: InputEvent) -> void:
	if in_xr:
		return
	var mm := event as InputEventMouseMotion
	if mm != null and (mm.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
		look_yaw -= mm.relative.x * 0.004
		look_pitch = clampf(look_pitch - mm.relative.y * 0.004, -1.5, 1.5)
		camera.rotation = Vector3(look_pitch, look_yaw, 0.0)


# ------------------------------------------------------------ settings ----
func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	speed = float(cfg.get_value("app", "speed", DEFAULT_SPEED))
	if speed == 0.0:
		speed = DEFAULT_SPEED
	inverted = bool(cfg.get_value("app", "inverted", inverted))
	drone = bool(cfg.get_value("app", "drone", drone))
	wobble = bool(cfg.get_value("app", "wobble", wobble))
	immersive = bool(cfg.get_value("app", "full_view", immersive))


func _queue_save() -> void:
	if persist:
		save_timer.start()


func _save_settings() -> void:
	if not persist:
		return
	var cfg := ConfigFile.new()
	cfg.set_value("app", "speed", speed)
	cfg.set_value("app", "inverted", inverted)
	cfg.set_value("app", "drone", drone)
	cfg.set_value("app", "wobble", wobble)
	cfg.set_value("app", "full_view", immersive)
	cfg.save(SETTINGS_PATH)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_APPLICATION_PAUSED:
		_save_settings()


# Test hooks, e.g.:  godot --path . -- --shot=out.png --frames=20 --immersive --classic --yaw=20
func _apply_args() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--shot="):
			shot_path = a.substr(7)
			persist = false
		elif a.begins_with("--frames="): shot_frames = int(a.substr(9))
		elif a == "--immersive": immersive = true
		elif a == "--screen": immersive = false
		elif a == "--classic": drone = false
		elif a == "--drone": drone = true
		elif a == "--invert=0": inverted = false
		elif a == "--invert=1": inverted = true
		elif a.begins_with("--yaw="): look_yaw = deg_to_rad(float(a.substr(6)))
		elif a.begins_with("--pitch="): look_pitch = deg_to_rad(float(a.substr(8)))
		elif a.begins_with("--angle="):
			angle = float(a.substr(8))
			paused = true
		elif a.begins_with("--gray="):
			mat_wall.set_shader_parameter("debug_gray", float(a.substr(7)))
			mat_box.set_shader_parameter("debug_gray", float(a.substr(7)))
