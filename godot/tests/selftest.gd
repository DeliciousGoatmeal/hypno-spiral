extends SceneTree
## Logic test, no headset needed:  godot --headless --path godot --script res://tests/selftest.gd
## Drives the app the way the controllers would and checks what changes.

const Main := preload("res://main.gd")
const CFG := "user://selftest.cfg"

var failures: int = 0
var checks: int = 0


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", what)


func launch() -> Node:
	var app: Node = load("res://main.tscn").instantiate()
	app.settings_path = CFG
	root.add_child(app)
	return app


func run(app: Node, seconds: float) -> void:
	for i in range(int(ceil(seconds / 0.1))):
		app._process(0.1)


func press(app: Node, action: String, hand: StringName = &"right_hand") -> void:
	app._on_button_pressed(action, hand)


func stick(app: Node, v: Vector2) -> void:
	app._on_vector2("primary", v, &"right_hand")
	run(app, 0.1)
	app._on_vector2("primary", Vector2.ZERO, &"right_hand")
	run(app, 0.1)


func _initialize() -> void:
	_test.call_deferred()


func _test() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(CFG))
	var app: Node = launch()

	# first run
	check(app.state == Main.State.WARNING, "first run shows the warning")
	check(not app.immersive, "new users start on the curved screen")
	check(not app.room, "new users start with a black background")
	press(app, "trigger_click")
	check(app.state == Main.State.WARNING, "an instant trigger pull does not skip the warning")
	press(app, "menu_button", &"left_hand")
	check(not app.menu_open, "settings stay closed during the warning")
	run(app, 1.5)
	check(not app.wall.visible and not app.box.visible, "no spiral behind the warning")
	check(app.warning.visible, "warning panel visible")
	press(app, "ax_button")
	check(app.state == Main.State.WARNING, "only the trigger accepts the warning")
	press(app, "trigger_click")
	check(app.state == Main.State.RUNNING and app.seen_warning, "trigger accepts the warning")

	# fade-in
	run(app, 0.3)
	check(app.fade > 0.0 and app.fade < 0.3, "spiral starts faded")
	run(app, 3.2)
	check(is_equal_approx(app.fade, 1.0), "fade-in finishes")
	check(app.wall.visible, "curved screen visible")
	check(app.hint.visible, "hint shown after start")
	run(app, 10.0)
	check(not app.hint.visible, "hint goes away")

	# shortcuts still work with the menu closed
	press(app, "trigger_click")
	check(app.paused, "trigger pauses")
	press(app, "trigger_click")
	press(app, "ax_button")
	check(not app.drone, "A changes style")

	# settings menu, stick and buttons
	press(app, "menu_button", &"left_hand")
	check(app.menu_open and app.selected == 0, "menu button opens settings")
	press(app, "ax_button")
	check(app.drone, "A changes the highlighted row")
	stick(app, Vector2(0, -1))
	check(app.selected == Main.Row.VIEW, "stick down moves to the next row")
	stick(app, Vector2(1, 0))
	check(app.immersive, "stick right changes view")
	stick(app, Vector2(0, 1))
	stick(app, Vector2(0, 1))
	check(app.selected == Main.Row.QUIT, "selection wraps upwards")
	stick(app, Vector2(1, 0))
	check(app.menu_open, "a sideways push never quits")

	app._change_row(Main.Row.BACKGROUND, 1, true)
	check(app.room and root.transparent_bg, "room background turns on")
	check(app.mat_wall.shader == app.shader_room, "see-through shader in use")
	check(app.mat_box.get_shader_parameter("res") == Main.IMM_RES, "shader settings survive the swap")
	app._change_row(Main.Row.BACKGROUND, 1, true)
	check(not app.room and not root.transparent_bg, "room background turns off")
	app._change_row(Main.Row.BACKGROUND, 1, true)

	app._change_row(Main.Row.COLOURS, 1, true)
	app._change_row(Main.Row.WOBBLE, 1, true)
	check(not app.inverted and not app.wobble, "colours and wobble toggle")
	var before: float = app.speed
	app._change_row(Main.Row.SPEED, 1, false)
	check(app.speed > before, "speed up")
	app._change_row(Main.Row.DIRECTION, 1, false)
	check(app.speed < 0.0, "reverse")
	app._change_row(Main.Row.BRIGHTNESS, -1, false)
	check(is_equal_approx(app.brightness, 0.75), "brightness down one step")

	# pointing: aim from the head at each item
	run(app, 0.1)
	for row in range(Main.Row.size()):
		var target: Vector3 = app.menu.point_of(app.menu.item_centre(row) - Vector2(200.0 if row < Main.Row.CLOSE else 0.0, 0.0))
		var from: Vector3 = app.camera.global_position
		var hit: Dictionary = app._point_at(app.menu, from, (target - from).normalized(), &"")
		check(hit.get("row", -1) == row and app.selected == row, "pointer hits row %d" % row)
	check(app.menu.ray_hit(app.camera.global_position, Vector3.UP).is_empty(), "pointer can miss")
	check(app.menu.layer == null, "desktop uses the quad fallback")

	# pointing at the left chevron goes down, the right chevron up
	var row_y: float = app.menu.item_centre(Main.Row.BRIGHTNESS).y
	for side: Array in [[app.menu.size_px.x - 480.0, 0.5, "left chevron lowers"], [app.menu.size_px.x - 90.0, 0.75, "right chevron raises"]]:
		var from: Vector3 = app.camera.global_position
		var target: Vector3 = app.menu.point_of(Vector2(side[0], row_y))
		app._point_at(app.menu, from, (target - from).normalized(), &"")
		press(app, "trigger_click")
		check(is_equal_approx(app.brightness, side[1]), side[2])
	app.hovered = -1

	press(app, "by_button")
	check(not app.menu_open, "B closes settings")

	# left stick tap opens and closes the menu
	press(app, "primary_click", &"left_hand")
	run(app, 0.2)
	app._on_button_released("primary_click", &"left_hand")
	check(app.menu_open, "left stick tap opens settings")
	app._change_row(Main.Row.CLOSE, 1, true)
	check(not app.menu_open, "Close closes settings")

	# sleep timer
	app._set_menu(true)
	app._change_row(Main.Row.SLEEP, 1, false)
	check(app.sleep_minutes == 5 and is_equal_approx(app.sleep_left, 300.0), "sleep timer set to 5 min")
	app._set_menu(false)
	app.sleep_left = 0.25
	run(app, 1.0)
	check(app.state == Main.State.ASLEEP and app.sleep_minutes == 0, "timer puts the app to sleep")
	check(app.fade > 0.9, "sleep fades out gently")
	run(app, 21.0)
	check(app.fade == 0.0 and app.notice.visible and not app.wall.visible and not app.box.visible, "dark with a notice")
	press(app, "trigger_click")
	check(app.state == Main.State.RUNNING, "trigger wakes")
	run(app, 3.5)
	check(is_equal_approx(app.fade, 1.0) and not app.notice.visible, "fades back in")

	# settings persist, and the warning is not repeated
	app._save_settings()
	app.free()
	var again: Node = launch()
	check(again.state == Main.State.RUNNING, "second launch skips the warning")
	check(again.room and again.immersive and not again.inverted and not again.wobble, "settings restored")
	check(is_equal_approx(again.brightness, 0.75) and again.speed < 0.0, "brightness and direction restored")
	check(again.sleep_minutes == 0, "sleep timer is not carried over")
	again.free()

	DirAccess.remove_absolute(ProjectSettings.globalize_path(CFG))
	print("selftest: %d checks, %d failed" % [checks, failures])
	quit(1 if failures else 0)
