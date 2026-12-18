extends Node3D
## Hypno Spiral for Meta Quest (Godot 4 / OpenXR). The web version in ../www behaves the same way.
##
## Views: a big curved screen in front of you, or full view (the spiral wraps all around you).
## Backgrounds: black, or your real room (passthrough) showing through the gaps in the spiral.
##
## Quest controls: menu button or left stick click: settings | trigger pause | grip recenter
##   stick up/down speed | A style | B invert | X cycle wobble | Y reverse
##   right stick click screen <-> full view | hold left stick click: exit
## Desktop (no headset): D W N Space R I M + - like the controller buttons, Tab settings,
##   arrows + Enter in the settings, G recenter, drag to look around.

const VRPanel := preload("res://panel.gd")

const DEFAULT_SPEED: float = TAU / 5.0      # one turn every 5 seconds
const MIN_SPEED: float = 0.1
const MAX_SPEED: float = 30.0
const TURNS_DRONE: float = 8.0              # turns centre -> top / shorter edge
const TURNS_CLASSIC: float = 7.0
const LN2: float = 0.6931471805599453

const SCREEN_RADIUS: float = 2.0            # curved wall, metres
const SCREEN_HEIGHT: float = 2.0
const SCREEN_ARC: float = 1.9198621771937625  # 110 degrees
const VIRT_H: float = 1000.0                # the shader works in "pixels"; use ~1000 tall surfaces
const IMM_RES := Vector2(3600.0, 1800.0)
const IMM_K: float = 1500.0
const BOX_SIZE: float = 100.0               # full-view cube around the head (only its direction matters)
const CLEAR_COLOR := Color(0.015, 0.015, 0.015, 1.0)

const PANEL_DISTANCE: float = 1.3
const RENDER_SCALE: float = 1.3             # eye-buffer size vs. the headset default (which is under the display's)
const FADE_IN_S: float = 3.0
const SLEEP_FADE_S: float = 20.0
const WARNING_MIN_S: float = 1.0            # so a trigger already being squeezed cannot skip the warning
const HINT_S: float = 10.0
const EXIT_HOLD_S: float = 1.0
const TAP_MAX_S: float = 0.4                # a left stick click shorter than this opens the settings
const SLEEP_CHOICES: Array = [0, 5, 10, 20, 30, 60]        # minutes
const BRIGHTNESS_CHOICES: Array = [0.3, 0.5, 0.75, 1.0]
const WOBBLE_NAMES := ["Off", "Gentle", "Normal", "Strong"]
const WOBBLE_LEVELS := [0.0, 0.5, 1.0, 1.5]
const DENSITY_NAMES := ["Low", "Medium", "High"]
const DENSITY_SCALES := [0.75, 1.0, 1.25]
const MENU_DIM := 0.25
const POINTER_DEADZONE := 30.0  # panel pixels, to ignore small hand movements after stick input

enum State { WARNING, RUNNING, ASLEEP }
enum Row { STYLE, VIEW, BACKGROUND, COLOURS, BRIGHTNESS, DENSITY, WOBBLE, SPEED, DIRECTION, SLEEP, CLOSE, RESET, QUIT }

var settings_path: String = "user://settings.cfg"          # the self-test points this elsewhere

# remembered settings
var speed: float = DEFAULT_SPEED
var inverted: bool = true                   # white spiral on black: easier on the eyes in a headset
var drone: bool = true
var wobble: int = 2
var density: int = 1
var immersive: bool = false                 # full view; new users start on the curved screen
var room: bool = false                      # passthrough behind the spiral
var brightness: float = 1.0
var room_opacity: float = 1.0
var seen_warning: bool = false

# this run only
var state: State = State.RUNNING
var angle: float = 0.0
var paused: bool = false
var fade: float = 0.0
var run_time: float = 0.0
var sleep_minutes: int = 0
var sleep_left: float = 0.0
var menu_open: bool = false
var selected: int = 0
var hovered: int = -1
var hovered_step: int = 1
var stick_focus: bool = false
var pointer_anchor := Vector2(-1, -1)
var menu_light: float = 1.0
var reset_pending: bool = false
var unfocused: bool = false                 # the Quest system menu is in front of us
var passthrough_ok: bool = false
var nav_dir: Vector2i = Vector2i.ZERO
var nav_wait: float = 0.0
var pointer_hand: StringName = &"right_hand"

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
var shader_black: Shader
var shader_room: Shader
var menu: VRPanel
var warning: VRPanel
var notice: VRPanel
var hint: VRPanel
var hint_left: float = 0.0
var hint_pending: bool = false
var laser: MeshInstance3D
var save_timer: Timer
var persist: bool = true

var anchored: bool = false
var need_recenter: bool = true
var anchor_basis: Basis = Basis.IDENTITY
var exit_hold: float = 0.0
var left_click_held: bool = false

# desktop preview / test hooks
var look_yaw: float = 0.0
var look_pitch: float = 0.0
var drag_distance: float = 0.0
var shot_path: String = ""
var shot_frames: int = 0
var frame_count: int = 0


func _ready() -> void:
	_load_settings()
	_build_scene()
	_init_xr()
	_build_panels()                            # after XR, which decides how they are displayed
	_build_pointer()
	var force: Dictionary = _apply_args()      # (test --yaw/--pitch are applied in _process, after anchoring)
	_apply_background()
	if force.get("warning", false) or (not seen_warning and shot_path == ""):
		state = State.WARNING
	else:
		_start_running()
	if force.get("menu", false):
		_set_menu(true)
	if shot_path != "":
		fade = 1.0


# --------------------------------------------------------------- setup ----
func _build_scene() -> void:
	RenderingServer.set_default_clear_color(CLEAR_COLOR)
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

	shader_black = load("res://spiral.gdshader")
	shader_room = load("res://spiral_room.gdshader")
	mat_wall = ShaderMaterial.new()
	mat_box = ShaderMaterial.new()
	_set_shader(shader_black)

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

	save_timer = Timer.new()
	save_timer.one_shot = true
	save_timer.wait_time = 0.5
	save_timer.timeout.connect(_save_settings)
	add_child(save_timer)


func _set_shader(shader: Shader) -> void:
	for m: ShaderMaterial in [mat_wall, mat_box]:
		m.shader = shader
	mat_wall.set_shader_parameter("mode", 0)
	mat_wall.set_shader_parameter("res", Vector2(VIRT_H * SCREEN_RADIUS * SCREEN_ARC / SCREEN_HEIGHT, VIRT_H))
	mat_box.set_shader_parameter("mode", 1)
	mat_box.set_shader_parameter("res", IMM_RES)
	mat_box.set_shader_parameter("k", IMM_K)


func _build_panels() -> void:
	warning = _new_panel()
	warning.start(1.02, 92.0)
	warning.line("HYPNO SPIRAL", "eyebrow")
	warning.gap(20.0)
	warning.line("Before you start", "headline")
	warning.gap(30.0)
	warning.accent()
	warning.gap(42.0)
	warning.paragraph("This app shows large, moving, high-contrast patterns. They can cause dizziness or nausea, and can trigger seizures in people who are photosensitive.")
	warning.gap(28.0)
	warning.paragraph("Do not use it if you have epilepsy or a history of seizures. Stop straight away if you feel unwell.")
	warning.gap(58.0)
	warning.buttons(1, 92.0)
	warning.finish(in_xr)
	warning.set_item(0, "Pull the trigger to start")

	menu = _new_panel()
	menu.start(0.92, 68.0)
	menu.header("SETTINGS", "HYPNO SPIRAL")
	menu.gap(26.0)
	menu.divider()
	menu.gap(8.0)
	menu.line("LOOK", "section")
	for i in range(6):
		menu.option()
	menu.line("MOTION", "section")
	for i in range(3):
		menu.option()
	menu.line("SESSION", "section")
	menu.option()
	menu.gap(34.0)
	menu.buttons(3)
	menu.gap(30.0)
	menu.line("Trigger to choose  ·  Stick to browse  ·  B to close", "footer", true)
	menu.finish(in_xr)

	notice = _new_panel()
	notice.start(0.7, 76.0)
	notice.line("SLEEP TIMER", "eyebrow", true)
	notice.gap(14.0)
	notice.line("Time’s up", "headline", true)
	notice.gap(18.0)
	notice.line("Pull the trigger to carry on", "body", true)
	notice.finish(in_xr)

	hint = _new_panel()
	hint.start(0.66, 56.0)
	hint.line("HYPNO SPIRAL", "title", true)
	hint.gap(30.0)
	hint.pair("Menu button", "Settings")
	hint.pair("Trigger", "Pause")
	hint.pair("Grip", "Recenter")
	hint.pair("Stick", "Speed")
	hint.gap(28.0)
	hint.line("Stop if you feel unwell", "footer", true)
	hint.finish(in_xr)

	for p: Node3D in [warning, menu, notice, hint]:
		p.visible = false


func _new_panel() -> VRPanel:
	var panel := VRPanel.new()
	origin.add_child(panel)
	return panel


func _build_pointer() -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.45, 0.65, 1.0, 0.9)
	mat.no_depth_test = true
	mat.render_priority = 15
	var beam := BoxMesh.new()
	beam.size = Vector3(0.003, 0.003, 1.0)
	beam.material = mat
	laser = MeshInstance3D.new()
	laser.mesh = beam
	laser.visible = false
	add_child(laser)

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
		xr_interface.set("render_target_size_multiplier", RENDER_SCALE)    # before the session starts
		get_viewport().msaa_3d = Viewport.MSAA_4X
		get_viewport().use_xr = true
		xr_interface.pose_recentered.connect(func() -> void: need_recenter = true)   # Quest long-press recenter
		xr_interface.connect("session_begun", _on_session_begun)
		xr_interface.connect("session_visible", func() -> void: unfocused = true)    # system menu open
		xr_interface.connect("session_focussed", _on_session_focussed)               # back / headset put on
		_check_passthrough()
		print("[hypno] OpenXR initialised, passthrough=", passthrough_ok)
	else:
		camera.position = Vector3(0.0, 1.6, 0.0)       # no headset: plain camera at eye height
		passthrough_ok = true                          # lets the desktop preview show see-through areas
		print("[hypno] no OpenXR, using the desktop camera")


func _check_passthrough() -> void:
	passthrough_ok = XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND in xr_interface.get_supported_environment_blend_modes()


func _on_session_begun() -> void:
	var rates: Array = xr_interface.call("get_available_display_refresh_rates")
	if rates.has(90.0):
		xr_interface.call("set_display_refresh_rate", 90.0)
	_check_passthrough()
	_apply_background()
	print("[hypno] session begun, passthrough=", passthrough_ok, " room=", room, " eye=", xr_interface.get_render_target_size(),
		" sharp_panels=", menu.layer != null)


func _on_session_focussed() -> void:
	unfocused = false
	need_recenter = true


func _apply_background() -> void:
	var see_through: bool = room and passthrough_ok
	if in_xr and passthrough_ok:
		xr_interface.environment_blend_mode = (XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND if see_through
			else XRInterface.XR_ENV_BLEND_MODE_OPAQUE)
	get_viewport().transparent_bg = see_through
	RenderingServer.set_default_clear_color(Color(0.0, 0.0, 0.0, 0.0) if see_through else CLEAR_COLOR)
	_set_shader(shader_room if see_through else shader_black)


# --------------------------------------------------------------- frame ----
func _process(delta: float) -> void:
	delta = minf(delta, 0.1)
	frame_count += 1
	run_time += delta
	if not paused and not unfocused and state != State.WARNING:
		angle = fposmod(angle + speed * delta, TAU)
	_update_sleep(delta)
	_update_fade(delta)

	if menu_open:
		_navigate(delta)
	elif state == State.RUNNING:
		var stick_y: float = 0.0                           # stick up = faster (doubles per second at full tilt)
		for hand: StringName in sticks:
			var v: Vector2 = sticks[hand]
			if absf(v.y) > 0.25:
				stick_y += v.y
		if stick_y != 0.0:
			_change_speed(exp(LN2 * stick_y * delta))

	if left_click_held:                                    # hold the left stick click to exit
		exit_hold += delta
		if exit_hold > EXIT_HOLD_S:
			_quit()

	if need_recenter:
		_try_recenter()
	if shot_path != "" and frame_count == 3 and not in_xr:     # test hook: turn the head after anchoring
		camera.rotation = Vector3(look_pitch, look_yaw, 0.0)
	if anchored and immersive:
		box.global_transform = Transform3D(anchor_basis, camera.global_position)   # sits at infinity
	var show_spiral: bool = anchored and state != State.WARNING and fade > 0.0
	wall.visible = show_spiral and not immersive
	box.visible = show_spiral and immersive
	menu_light = move_toward(menu_light, MENU_DIM if menu_open else 1.0, delta * 4.0)
	_update_shader()
	_update_panels(delta)
	_update_pointer()
	if menu_open:
		_refresh_menu()  # draw the selection from this frame's ray
	if frame_count == 1 or frame_count == 60 or frame_count == 240:
		print("[hypno] frame ", frame_count, " cam=", camera.global_transform.origin, " anchored=", anchored,
			" immersive=", immersive, " room=", room, " state=", state,
			" tracking=", (xr_interface.get_tracking_status() if in_xr else -1))

	if shot_path != "" and frame_count >= shot_frames:
		get_viewport().get_texture().get_image().save_png(shot_path)
		get_tree().quit()


func _update_shader() -> void:
	var m: ShaderMaterial = mat_box if immersive else mat_wall
	m.set_shader_parameter("angle", angle)
	m.set_shader_parameter("drone", 1.0 if drone else 0.0)
	var turns: float = TURNS_DRONE if drone else TURNS_CLASSIC
	m.set_shader_parameter("turns", turns * DENSITY_SCALES[density])
	m.set_shader_parameter("inverted", 1.0 if inverted else 0.0)
	m.set_shader_parameter("wobble", WOBBLE_LEVELS[wobble])
	# Dimming passthrough makes stripes disappear against real surfaces.
	m.set_shader_parameter("brightness", room_opacity if room and passthrough_ok else brightness * menu_light)
	m.set_shader_parameter("fade", smoothstep(0.0, 1.0, fade))


func _start_running() -> void:
	state = State.RUNNING
	fade = 0.0
	hint_pending = true
	need_recenter = true


func _update_fade(delta: float) -> void:
	match state:
		State.RUNNING: fade = move_toward(fade, 1.0, delta / FADE_IN_S)
		State.ASLEEP: fade = move_toward(fade, 0.0, delta / SLEEP_FADE_S)
		State.WARNING: fade = 0.0


func _update_sleep(delta: float) -> void:
	if state != State.RUNNING or sleep_minutes == 0 or unfocused:
		return
	sleep_left -= delta
	if sleep_left <= 0.0:
		sleep_minutes = 0
		_set_menu(false)
		hint_left = 0.0
		state = State.ASLEEP


func _wake() -> void:
	state = State.RUNNING


func _update_panels(delta: float) -> void:
	if warning.visible != (state == State.WARNING and anchored):
		warning.visible = state == State.WARNING and anchored
		if warning.visible:
			_place(warning, PANEL_DISTANCE, 0.0)
	var asleep_dark: bool = state == State.ASLEEP and fade <= 0.0 and not menu_open
	if notice.visible != asleep_dark:
		notice.visible = asleep_dark
		if asleep_dark:
			_place(notice, PANEL_DISTANCE, 0.1)
	if hint_left > 0.0:
		hint_left -= delta
	hint.visible = hint_left > 0.0 and not menu_open and anchored
	menu.visible = menu_open


# Head orientation with roll removed and pitch kept (so it also works lying down), or null.
func _head_basis() -> Variant:
	var t: Transform3D = camera.global_transform
	var right_v := Vector3(t.basis.x.x, 0.0, t.basis.x.z)  # head's +X, flattened to horizontal
	if right_v.length() < 1e-3:
		return null
	right_v = right_v.normalized()
	var fwd: Vector3 = -t.basis.z
	fwd -= right_v * fwd.dot(right_v)                      # remove any component along "right"
	if fwd.length() < 1e-3:
		return null
	var back: Vector3 = -fwd.normalized()
	return Basis(right_v, back.cross(right_v), back)


func _place(panel: Node3D, distance: float, drop: float) -> void:
	var basis_now: Variant = _head_basis()
	var b: Basis = anchor_basis if basis_now == null else basis_now
	panel.global_transform = Transform3D(b, camera.global_position) * Transform3D(Basis.IDENTITY, Vector3(0.0, -drop, -distance))


# Put the screen / spiral centre where the head is looking right now.
func _try_recenter() -> void:
	var t: Transform3D = camera.global_transform
	if in_xr:
		# Wait for the first real head pose (a tracked pose is never exactly the identity), but
		# give up waiting after ~2 s so the spiral always appears.
		var pose_arrived: bool = t.origin.length() > 0.05 or not t.basis.is_equal_approx(Basis.IDENTITY)
		if not pose_arrived and run_time < 2.0:
			return
	var basis_now: Variant = _head_basis()
	if basis_now == null:
		return
	anchor_basis = basis_now
	wall.global_transform = Transform3D(anchor_basis, t.origin)
	anchored = true
	need_recenter = false
	for panel: Node3D in [warning, menu, notice]:
		if panel.visible:
			_place(panel, PANEL_DISTANCE, 0.0)
	if hint_pending:                                       # once per run, not on every recenter
		hint_pending = false
		hint_left = HINT_S
		_place(hint, PANEL_DISTANCE, 0.28)
	print("[hypno] anchored at ", t.origin, " frame ", frame_count, " immersive=", immersive)


# ---------------------------------------------------------------- menu ----
func _set_menu(open: bool) -> void:
	if open and state == State.WARNING:
		return
	if open == menu_open:
		return
	menu_open = open
	reset_pending = false
	stick_focus = false
	menu.set_cursor(Vector2(-1, -1))
	hovered = -1
	nav_dir = Vector2i.ZERO
	left_click_held = false
	exit_hold = 0.0
	if open:
		if state == State.ASLEEP:
			_wake()
		selected = 0
		hint_left = 0.0
		_refresh_menu()
		_place(menu, PANEL_DISTANCE, 0.05)
	menu.visible = open


func _refresh_menu() -> void:
	var sleep_text: String = "Off"
	if sleep_minutes > 0:
		var left: int = int(ceil(sleep_left))
		sleep_text = "%d min  \u00b7  %d:%02d" % [sleep_minutes, left / 60, left % 60]
	var in_room := room and passthrough_ok
	var values: Dictionary = {
		Row.STYLE: ["Style", "Drone" if drone else "Classic"],
		Row.VIEW: ["View", "Full view" if immersive else "Curved screen"],
		Row.BACKGROUND: ["Background", ("Your room" if room else "Black") if passthrough_ok else "Black only"],
		Row.COLOURS: (["Stripe colour", "White" if inverted else "Black"] if in_room
			else ["Colours", "White on black" if inverted else "Black on white"]),
		Row.DENSITY: ["Ring density", DENSITY_NAMES[density]],
		Row.WOBBLE: ["Wobble", WOBBLE_NAMES[wobble] if drone else "Drone only"],
		Row.SPEED: ["Speed", "%.2f×" % (absf(speed) / DEFAULT_SPEED)],
		Row.DIRECTION: ["Direction", "Inward" if speed > 0.0 else "Outward"],
		Row.BRIGHTNESS: ["Stripe opacity" if in_room else "Brightness",
			"%d%%" % roundi((room_opacity if in_room else brightness) * 100.0)],
		Row.SLEEP: ["Sleep timer", sleep_text],
	}
	for row: int in values:
		menu.set_item(row, values[row][0], values[row][1], _enabled(row))
	menu.set_item(Row.CLOSE, "Close")
	if selected != Row.RESET:
		reset_pending = false
	menu.set_item(Row.RESET, "Confirm reset" if reset_pending else "Reset")
	menu.set_item(Row.QUIT, "Quit")
	menu.set_selected(selected)


func _enabled(row: int) -> bool:
	return (row != Row.WOBBLE or drone) and (row != Row.BACKGROUND or passthrough_ok)


func _reset_defaults() -> void:
	speed = DEFAULT_SPEED
	inverted = true
	drone = true
	wobble = 2
	density = 1
	immersive = false
	room = false
	brightness = 1.0
	room_opacity = 1.0
	sleep_minutes = 0
	sleep_left = 0.0
	reset_pending = false
	_apply_background()


func _cycle(choices: Array, current: Variant, dir: int) -> Variant:
	return choices[posmod(choices.find(current) + dir, choices.size())]


## Change a settings row. `pressed` is true for trigger / A / Enter, false for a sideways stick push.
func _change_row(row: int, dir: int, pressed: bool, hand: StringName = &"") -> void:
	if not _enabled(row):
		return
	match row:
		Row.STYLE: drone = not drone
		Row.VIEW: immersive = not immersive
		Row.BACKGROUND:
			room = not room
			_apply_background()
		Row.COLOURS: inverted = not inverted
		Row.DENSITY: density = posmod(density + dir, DENSITY_NAMES.size())
		Row.WOBBLE: wobble = posmod(wobble + dir, WOBBLE_NAMES.size())
		Row.SPEED: _change_speed(1.25 if dir > 0 else 0.8)
		Row.DIRECTION: speed = -speed
		Row.BRIGHTNESS:
			var in_room := room and passthrough_ok
			var index := BRIGHTNESS_CHOICES.find(room_opacity if in_room else brightness) + dir
			if index < 0 or index >= BRIGHTNESS_CHOICES.size():
				return
			if in_room:
				room_opacity = BRIGHTNESS_CHOICES[index]
			else:
				brightness = BRIGHTNESS_CHOICES[index]
		Row.SLEEP:
			sleep_minutes = _cycle(SLEEP_CHOICES, sleep_minutes, dir)
			sleep_left = sleep_minutes * 60.0
		Row.CLOSE:
			if not pressed:
				return
			_set_menu(false)
		Row.RESET:
			if not pressed:
				return
			if not reset_pending:
				reset_pending = true
				_buzz(hand)
				return
			_reset_defaults()
		Row.QUIT:
			if pressed:
				_quit()
			return
	_queue_save()
	_buzz(hand)


# Always activate the visible selection. A stationary ray must not override stick input.
func _press_menu(hand: StringName) -> void:
	if stick_focus:
		_change_row(selected, 1, true, hand)
	elif hovered == selected:
		_change_row(selected, hovered_step, true, hand)


func _browse(d: Vector2i) -> void:
	if not stick_focus:
		stick_focus = true
		pointer_anchor = menu.cursor
		menu.set_cursor(Vector2(-1, -1))
		hovered = -1
	if d.y != 0:
		selected = posmod(selected + d.y, Row.size())
		while not _enabled(selected):
			selected = posmod(selected + d.y, Row.size())
	else:
		_change_row(selected, d.x, false)


func _navigate(delta: float) -> void:
	var v: Vector2 = Vector2.ZERO
	for hand: StringName in sticks:
		var s: Vector2 = sticks[hand]
		if s.length() > v.length():
			v = s
	var d := Vector2i.ZERO
	if absf(v.y) > 0.6 and absf(v.y) >= absf(v.x):
		d.y = -1 if v.y > 0.0 else 1                       # stick up = row above
	elif absf(v.x) > 0.6:
		d.x = 1 if v.x > 0.0 else -1
	if d == Vector2i.ZERO:
		nav_dir = d
		return
	if d != nav_dir:
		nav_dir = d
		nav_wait = 0.4
	else:
		nav_wait -= delta
		if nav_wait > 0.0:
			return
		nav_wait = 0.16
	_browse(d)


func _active_panel() -> VRPanel:
	if menu_open:
		return menu
	if warning.visible:
		return warning
	if notice.visible:
		return notice
	return null


func _point_at(panel: VRPanel, from: Vector3, dir: Vector3, hand: StringName) -> Dictionary:
	var hit: Dictionary = panel.ray_hit(from, dir)
	var row: int = hit.get("row", -1)
	var at: Vector2 = hit.get("at", Vector2(-1, -1))
	if panel == menu and stick_focus:
		if at.x < 0 or at.distance_to(pointer_anchor) < POINTER_DEADZONE:
			return hit
		stick_focus = false
	panel.set_cursor(at)
	if panel == menu and not _enabled(row):
		row = -1
	hovered_step = hit.get("step", 1)
	if row != hovered:
		hovered = row
		if panel == menu and row >= 0:
			selected = row
			_buzz(hand, 0.2, 0.01)
	return hit


func _update_pointer() -> void:
	laser.visible = false
	var panel: VRPanel = _active_panel()
	if panel == null:
		hovered = -1
		return
	if not in_xr:
		return
	var hand: StringName = pointer_hand
	var c: XRController3D = controllers[hand]
	if not c.get_has_tracking_data():
		hand = &"left_hand" if hand == &"right_hand" else &"right_hand"
		c = controllers[hand]
		if not c.get_has_tracking_data():
			hovered = -1
			panel.set_cursor(Vector2(-1, -1))
			return
	var from: Vector3 = c.global_position
	var dir: Vector3 = -c.global_transform.basis.z.normalized()
	var hit: Dictionary = _point_at(panel, from, dir, hand)
	if stick_focus:
		return
	pointer_hand = hand
	var end: Vector3 = hit.get("point", from + dir * 0.6)
	var length: float = from.distance_to(end)
	if length > 0.01:
		var up: Vector3 = c.global_transform.basis.y.normalized()
		laser.global_transform = Transform3D(Basis.looking_at(end - from, up), (from + end) * 0.5)
		laser.scale = Vector3(1.0, 1.0, length)
		laser.visible = true


# --------------------------------------------------------------- input ----
func _act(action: String, hand: StringName = &"") -> void:
	match action:
		"pause": paused = not paused
		"style": drone = not drone
		"invert": inverted = not inverted
		"wobble":
			if not drone:
				return
			wobble = (wobble + 1) % WOBBLE_NAMES.size()
		"density": density = (density + 1) % DENSITY_NAMES.size()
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


func _accept_warning(hand: StringName = &"") -> void:
	if run_time < WARNING_MIN_S:
		return
	seen_warning = true
	_start_running()
	_queue_save()
	_buzz(hand)


func _on_button_pressed(action: String, hand: StringName) -> void:
	var is_right: bool = hand == &"right_hand"
	if action == "grip_click":
		need_recenter = true
		_buzz(hand)
		return
	if action == "primary_click" and not is_right:         # tap: settings, hold: exit
		left_click_held = true
		exit_hold = 0.0
		return
	if action == "trigger_click":
		if pointer_hand != hand:
			pointer_hand = hand
			hovered = -1
	if state == State.WARNING:
		if action == "trigger_click":
			_accept_warning(hand)
		return
	if action == "menu_button":
		_set_menu(not menu_open)
		_buzz(hand)
		return
	if menu_open:
		match action:
			"trigger_click": _press_menu(hand)
			"ax_button": _change_row(selected, 1, true, hand)
			"by_button": _set_menu(false)
		return
	if state == State.ASLEEP:
		if action == "trigger_click":
			_wake()
			_buzz(hand)
		return
	match action:
		"trigger_click": _act("pause", hand)
		"ax_button": _act("style" if is_right else "wobble", hand)       # A / X
		"by_button": _act("invert" if is_right else "reverse", hand)     # B / Y
		"primary_click": _act("mode", hand)                              # right stick


func _on_button_released(action: String, hand: StringName) -> void:
	if action == "primary_click" and hand == &"left_hand" and left_click_held:
		left_click_held = false
		if exit_hold < TAP_MAX_S:
			_set_menu(not menu_open)
			_buzz(hand)
		exit_hold = 0.0


func _on_vector2(action: String, value: Vector2, hand: StringName) -> void:
	if action == "primary":
		sticks[hand] = value


func _unhandled_key_input(event: InputEvent) -> void:
	var e := event as InputEventKey
	if e == null or not e.pressed or e.echo:
		return
	if state == State.WARNING:
		if e.keycode in [KEY_SPACE, KEY_ENTER]:
			_accept_warning()
		elif e.keycode in [KEY_ESCAPE, KEY_Q]:
			_quit()
		return
	if menu_open:
		match e.keycode:
			KEY_UP: _browse(Vector2i.UP)
			KEY_DOWN: _browse(Vector2i.DOWN)
			KEY_LEFT: _browse(Vector2i.LEFT)
			KEY_RIGHT: _browse(Vector2i.RIGHT)
			KEY_ENTER, KEY_SPACE: _change_row(selected, 1, true)
			KEY_TAB, KEY_ESCAPE: _set_menu(false)
		return
	if state == State.ASLEEP and e.keycode in [KEY_SPACE, KEY_ENTER]:
		_wake()
		return
	match e.keycode:
		KEY_TAB: _set_menu(true)
		KEY_D: _act("style")
		KEY_W: _act("wobble")
		KEY_N: _act("density")
		KEY_SPACE: _act("pause")
		KEY_R: _act("reverse")
		KEY_I: _act("invert")
		KEY_M: _act("mode")
		KEY_G: need_recenter = true
		KEY_EQUAL, KEY_PLUS, KEY_KP_ADD: _change_speed(1.25)
		KEY_MINUS, KEY_KP_SUBTRACT: _change_speed(0.8)
		KEY_ESCAPE, KEY_Q: _quit()


func _unhandled_input(event: InputEvent) -> void:
	if in_xr:
		return
	var mm := event as InputEventMouseMotion
	if mm != null:
		if (mm.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
			drag_distance += mm.relative.length()
			look_yaw -= mm.relative.x * 0.004
			look_pitch = clampf(look_pitch - mm.relative.y * 0.004, -1.5, 1.5)
			camera.rotation = Vector3(look_pitch, look_yaw, 0.0)
		elif _active_panel() != null:
			_point_at(_active_panel(), camera.project_ray_origin(mm.position), camera.project_ray_normal(mm.position), &"")
		return
	var mb := event as InputEventMouseButton
	if mb != null and mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			drag_distance = 0.0
		elif drag_distance < 6.0:
			if state == State.WARNING:
				_accept_warning()
			elif menu_open:
				stick_focus = false
				_point_at(menu, camera.project_ray_origin(mb.position), camera.project_ray_normal(mb.position), &"")
				_press_menu(&"")
			elif state == State.ASLEEP:
				_wake()


# ------------------------------------------------------------ settings ----
func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(settings_path) != OK:
		return
	speed = float(cfg.get_value("app", "speed", DEFAULT_SPEED))
	if speed == 0.0:
		speed = DEFAULT_SPEED
	inverted = bool(cfg.get_value("app", "inverted", inverted))
	drone = bool(cfg.get_value("app", "drone", drone))
	# Older installs stored just an on/off switch.
	var old_level := 2 if cfg.get_value("app", "wobble", true) else 0
	wobble = clampi(int(cfg.get_value("app", "wobble_level", old_level)), 0, WOBBLE_NAMES.size() - 1)
	density = clampi(int(cfg.get_value("app", "density", density)), 0, DENSITY_NAMES.size() - 1)
	immersive = bool(cfg.get_value("app", "full_view", immersive))
	room = bool(cfg.get_value("app", "room", room))
	brightness = float(cfg.get_value("app", "brightness", brightness))
	if not BRIGHTNESS_CHOICES.has(brightness):
		brightness = 1.0
	room_opacity = float(cfg.get_value("app", "room_opacity", 1.0))
	if not BRIGHTNESS_CHOICES.has(room_opacity):
		room_opacity = 1.0
	seen_warning = bool(cfg.get_value("app", "seen_warning", seen_warning))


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
	cfg.set_value("app", "wobble_level", wobble)
	cfg.set_value("app", "density", density)
	cfg.set_value("app", "full_view", immersive)
	cfg.set_value("app", "room", room)
	cfg.set_value("app", "brightness", brightness)
	cfg.set_value("app", "room_opacity", room_opacity)
	cfg.set_value("app", "seen_warning", seen_warning)
	cfg.save(settings_path)


func _quit() -> void:
	_save_settings()
	get_tree().quit()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_APPLICATION_PAUSED:
		_save_settings()


# Test hooks, e.g.:  godot --path . -- --shot=out.png --frames=20 --immersive --room --menu
func _apply_args() -> Dictionary:
	var force: Dictionary = {}
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--shot="):
			shot_path = a.substr(7)
			persist = false
		elif a.begins_with("--frames="): shot_frames = int(a.substr(9))
		elif a == "--immersive": immersive = true
		elif a == "--screen": immersive = false
		elif a == "--classic": drone = false
		elif a == "--drone": drone = true
		elif a == "--room": room = true
		elif a == "--black": room = false
		elif a == "--warning": force["warning"] = true
		elif a == "--menu": force["menu"] = true
		elif a == "--invert=0": inverted = false
		elif a == "--invert=1": inverted = true
		elif a.begins_with("--yaw="): look_yaw = deg_to_rad(float(a.substr(6)))
		elif a.begins_with("--pitch="): look_pitch = deg_to_rad(float(a.substr(8)))
		elif a.begins_with("--angle="):
			angle = float(a.substr(8))
			paused = true
	return force
