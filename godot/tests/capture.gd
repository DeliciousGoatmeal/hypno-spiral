extends Node
## Records the store screenshots and trailer from the real app, on a PC without a headset.
##   godot --path godot --resolution 2560x1440 res://tests/capture.tscn -- --stills=<folder>
##   godot --path godot --resolution 1920x1080 --write-movie <out.avi> --fixed-fps 60 \
##       res://tests/capture.tscn -- --trailer --logo=<logo.png>

const FPS: float = 60.0
const FADE: float = 0.6                  # seconds each side of a cut, through black
const CUTS: Array[float] = [3.0, 9.0, 14.5, 20.5, 26.0, 33.0]
const LENGTH: float = 36.0

var app: Node3D
var black: ColorRect
var logo: TextureRect
var frame: int = 0
var trailer: bool = false
var done: Dictionary = {}


func _ready() -> void:
	app = load("res://main.tscn").instantiate()
	app.settings_path = "user://capture-defaults.cfg"      # never exists, so the defaults apply
	app.persist = false
	add_child(app)
	app.set_process_unhandled_input(false)                  # keep the PC's mouse out of the picture
	app.set_process_unhandled_key_input(false)
	app._start_running()
	app.hint_pending = false
	app.fade = 1.0
	var stills: String = ""
	var logo_path: String = ""
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--stills="): stills = a.substr(9)
		elif a.begins_with("--logo="): logo_path = a.substr(7)
		elif a == "--trailer": trailer = true
	if trailer:
		_build_overlay(logo_path)
	else:
		_take_stills(stills)


func _scene(drone: bool, immersive: bool, inverted: bool) -> void:
	app.drone = drone
	app.immersive = immersive
	app.inverted = inverted


func _take_stills(folder: String) -> void:
	# style, full view, white on black, angle, settings open
	var shots: Array = [
		[true, false, true, 0.6, false],
		[false, false, true, 2.2, false],
		[true, true, true, 4.0, false],
		[false, true, false, 1.0, false],
		[true, true, true, 3.0, true],
	]
	for i in range(shots.size()):
		var s: Array = shots[i]
		_scene(s[0], s[1], s[2])
		app.paused = true
		app.angle = s[3]
		app._set_menu(s[4])
		app.menu_light = app.MENU_DIM if s[4] else 1.0  # capture the settled backdrop
		for _f in range(8):
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var image: Image = get_viewport().get_texture().get_image()
		image.convert(Image.FORMAT_RGB8)
		image.save_png(folder.path_join("screenshot_%d.png" % (i + 1)))
		print("screenshot_", i + 1, " ", image.get_size())
	get_tree().quit()


func _build_overlay(logo_path: String) -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	black = ColorRect.new()
	black.color = Color.BLACK
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(black)
	logo = TextureRect.new()
	var image: Image = Image.load_from_file(logo_path)
	image.generate_mipmaps()
	logo.texture = ImageTexture.create_from_image(image)
	logo.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	logo.set_anchors_preset(Control.PRESET_FULL_RECT)
	logo.anchor_left = 0.24
	logo.anchor_right = 0.76
	layer.add_child(logo)


func _once(key: String, at: float, t: float) -> bool:
	if t < at or done.has(key):
		return false
	done[key] = true
	return true


func _process(_delta: float) -> void:
	if not trailer:
		return
	var t: float = frame / FPS
	frame += 1

	if _once("one", 0.0, t): _scene(true, false, true)
	if _once("two", CUTS[1], t): _scene(false, false, true)
	if _once("three", CUTS[2], t): _scene(true, true, true)
	if _once("four", CUTS[3], t): _scene(false, true, false)
	if _once("five", CUTS[4], t):
		_scene(true, true, true)
		app._set_menu(true)
	# use the settings, so they are seen to work
	if _once("style", CUTS[4] + 2.0, t): app._change_row(app.Row.STYLE, 1, true)
	if _once("to_speed", CUTS[4] + 3.2, t): app.selected = app.Row.SPEED
	if _once("faster", CUTS[4] + 4.0, t): app._change_row(app.Row.SPEED, 1, true)
	if _once("faster2", CUTS[4] + 4.6, t): app._change_row(app.Row.SPEED, 1, true)
	if _once("to_close", CUTS[4] + 5.4, t): app.selected = app.Row.CLOSE
	if _once("close", CUTS[5], t):
		app._set_menu(false)

	var dark: float = 0.0
	for cut in CUTS:
		dark = maxf(dark, 1.0 - absf(t - cut) / FADE)
	var title: bool = t < CUTS[0] or t >= CUTS[5]
	black.color.a = 1.0 if title else clampf(dark, 0.0, 1.0)
	var shown: float = 0.0
	if t < CUTS[0]:
		shown = minf(t / 0.8, (CUTS[0] - t) / 0.6)
	elif t >= CUTS[5]:
		shown = minf((t - CUTS[5]) / 0.8, (LENGTH - t) / 0.6)
	logo.modulate.a = clampf(shown, 0.0, 1.0)

	if t >= LENGTH:
		get_tree().quit()
