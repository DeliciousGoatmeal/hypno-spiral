extends Node3D
## An in-headset panel, laid out in 2D and shown as an OpenXR composition layer, which the Quest
## samples at full display resolution so text stays sharp. Where layers aren't available (desktop)
## it falls back to a textured quad. The web version (../www/app.js) uses the same design.
##
## Build it top to bottom: start(), then header() / line() / paragraph() / option() ..., then finish().

const PPM: float = 1200.0                 # design pixels per metre
const ROW_H: float = 74.0
const VALUE_W: float = 420.0              # width of the value column, chevrons included
const RADIUS: int = 36

const BG := Color(0.035, 0.035, 0.043, 0.975)
const HAIRLINE := Color(1.0, 1.0, 1.0, 0.10)
const TEXT := Color(0.957, 0.957, 0.961)
const MUTED := Color(0.66, 0.66, 0.70)
const FAINT := Color(0.47, 0.47, 0.52)
const SELECT := Color(1.0, 1.0, 1.0, 0.11)

const DISPLAY_FONT: Font = preload("res://fonts/Jost.ttf")
const TEXT_FONT: Font = preload("res://fonts/Inter.ttf")

# style name -> [font, weight, size, letter spacing, colour, line height]
const STYLES := {
	"eyebrow": [DISPLAY_FONT, 500, 26, 7, FAINT, 40.0],
	"title": [DISPLAY_FONT, 500, 40, 10, TEXT, 56.0],
	"headline": [DISPLAY_FONT, 400, 82, 0, TEXT, 100.0],
	"body": [TEXT_FONT, 400, 35, 0, MUTED, 52.0],
	"section": [DISPLAY_FONT, 500, 23, 6, FAINT, 62.0],
	"label": [TEXT_FONT, 400, 34, 0, MUTED, 0.0],
	"value": [TEXT_FONT, 500, 34, 0, TEXT, 0.0],
	"chevron": [TEXT_FONT, 300, 44, 0, FAINT, 0.0],
	"button": [TEXT_FONT, 600, 32, 0, TEXT, 0.0],
	"footer": [TEXT_FONT, 400, 27, 0, FAINT, 36.0],
}

var size_px := Vector2.ZERO
var size_m := Vector2.ZERO
var items: Array[Dictionary] = []         # selectable things: {kind, rect, label, value}
var selected: int = -1
var cursor := Vector2(-1.0, -1.0)         # pointer position in design pixels, or off-panel
var layer: Node3D                         # the composition layer, when in use

var _pad: float = 72.0
var _y: float = 0.0
var _ops: Array[Callable] = []            # fixed artwork
var _fonts: Dictionary = {}
var _canvas: Control
var _viewport: SubViewport


func start(width_m: float, padding: float = 72.0) -> void:
	size_px.x = roundf(width_m * PPM)
	_pad = padding
	_y = padding


func gap(pixels: float) -> void:
	_y += pixels


## A title on the left with a small label on the right.
func header(title: String, aside: String) -> void:
	var cy: float = _y + 28.0
	_ops.append(func() -> void:
		_draw_text(title, _pad, cy, "title")
		_draw_text(aside, size_px.x - _pad, cy, "eyebrow", HORIZONTAL_ALIGNMENT_RIGHT))
	_y += 56.0


func line(text: String, style: String, centred: bool = false) -> void:
	var cy: float = _y + STYLES[style][5] * 0.5
	var x: float = size_px.x * 0.5 if centred else _pad
	var align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_CENTER if centred else HORIZONTAL_ALIGNMENT_LEFT
	_ops.append(func() -> void: _draw_text(text, x, cy, style, align))
	_y += STYLES[style][5]


## Body text, word-wrapped to the panel.
func paragraph(text: String) -> void:
	var font: Font = _font("body")
	var width: float = size_px.x - _pad * 2.0
	var current: String = ""
	for word: String in text.split(" "):
		var longer: String = word if current == "" else current + " " + word
		if current != "" and font.get_string_size(longer, HORIZONTAL_ALIGNMENT_LEFT, -1, STYLES["body"][2]).x > width:
			line(current, "body")
			current = word
		else:
			current = longer
	line(current, "body")


func accent() -> void:
	var at := Rect2(_pad, _y, 72.0, 4.0)
	_ops.append(func() -> void: _canvas.draw_rect(at, TEXT))
	_y += 4.0


func divider() -> void:
	var at := Rect2(_pad, _y, size_px.x - _pad * 2.0, 2.0)
	_ops.append(func() -> void: _canvas.draw_rect(at, HAIRLINE))
	_y += 2.0


## A selectable row: label on the left, "< value >" on the right.
func option() -> void:
	items.append({"kind": "option", "rect": Rect2(_pad - 24.0, _y, size_px.x - (_pad - 24.0) * 2.0, ROW_H), "label": "", "value": ""})
	_y += ROW_H


## Pill buttons side by side; the first is the filled (primary) one.
func buttons(count: int, height: float = 84.0) -> void:
	var spacing: float = 24.0
	var width: float = (size_px.x - _pad * 2.0 - spacing * (count - 1)) / count
	for i in range(count):
		items.append({"kind": "primary" if i == 0 else "secondary",
			"rect": Rect2(_pad + i * (width + spacing), _y, width, height), "label": "", "value": ""})
	_y += height


## "Button  action" lines, centred on a gutter.
func pair(key: String, action: String) -> void:
	var cy: float = _y + 25.0
	_ops.append(func() -> void:
		_draw_text(key, size_px.x * 0.5 - 18.0, cy, "label", HORIZONTAL_ALIGNMENT_RIGHT, FAINT)
		_draw_text(action, size_px.x * 0.5 + 18.0, cy, "value"))
	_y += 50.0


## Creates the viewport and puts it on a composition layer (or a quad).
func finish(use_layer: bool) -> void:
	size_px.y = ceilf(_y + _pad)
	size_m = size_px / PPM
	_viewport = SubViewport.new()
	_viewport.size = Vector2i(size_px)
	_viewport.transparent_bg = true
	_viewport.disable_3d = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_viewport)
	_canvas = Control.new()
	_canvas.size = size_px
	_canvas.draw.connect(_paint)
	_viewport.add_child(_canvas)

	if use_layer:
		var quad_layer := OpenXRCompositionLayerQuad.new()
		add_child(quad_layer)
		quad_layer.quad_size = size_m
		quad_layer.alpha_blend = true
		quad_layer.sort_order = 1
		quad_layer.layer_viewport = _viewport
		if quad_layer.is_natively_supported():
			layer = quad_layer
		else:
			quad_layer.queue_free()
	if layer == null:
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_texture = _viewport.get_texture()
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.no_depth_test = true
		mat.render_priority = 10
		var quad := QuadMesh.new()
		quad.size = size_m
		quad.material = mat
		var mesh := MeshInstance3D.new()
		mesh.mesh = quad
		add_child(mesh)


func set_item(i: int, label: String, value: String = "", enabled: bool = true) -> void:
	var item: Dictionary = items[i]
	if item["label"] != label or item["value"] != value or item.get("enabled", true) != enabled:
		item["enabled"] = enabled
		item["label"] = label
		item["value"] = value
		_canvas.queue_redraw()


func set_selected(i: int) -> void:
	if i != selected:
		selected = i
		_canvas.queue_redraw()


func set_cursor(at: Vector2) -> void:
	if not at.is_equal_approx(cursor):
		cursor = at
		_canvas.queue_redraw()


## World position of a point given in design pixels.
func point_of(at: Vector2) -> Vector3:
	return global_transform * Vector3(at.x / PPM - size_m.x * 0.5, size_m.y * 0.5 - at.y / PPM, 0.0)


func item_centre(i: int) -> Vector2:
	var rect: Rect2 = items[i]["rect"]
	return rect.get_center()


## Where a ray meets the panel; empty if it misses.
## {point, at (design pixels), row (-1 = no item), step (-1 on the left chevron side, else 1)}
func ray_hit(from: Vector3, dir: Vector3) -> Dictionary:
	var xf: Transform3D = global_transform
	var normal: Vector3 = xf.basis.z.normalized()
	var facing: float = dir.dot(normal)
	if facing > -0.001:                                   # parallel, or coming from behind
		return {}
	var t: float = (xf.origin - from).dot(normal) / facing
	if t <= 0.0:
		return {}
	var point: Vector3 = from + dir * t
	var local: Vector3 = xf.affine_inverse() * point
	var at := Vector2((local.x + size_m.x * 0.5) * PPM, (size_m.y * 0.5 - local.y) * PPM)
	if not Rect2(Vector2.ZERO, size_px).has_point(at):
		return {}
	var row: int = -1
	var step: int = 1
	for i in range(items.size()):
		var rect: Rect2 = items[i]["rect"]
		if rect.has_point(at):
			row = i
			var value_left: float = size_px.x - _pad - VALUE_W
			if items[i]["kind"] == "option" and at.x >= value_left - 30.0 and at.x < value_left + VALUE_W * 0.5:
				step = -1
	return {"point": point, "at": at, "row": row, "step": step}


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and _viewport != null:
		_viewport.render_target_update_mode = (SubViewport.UPDATE_ALWAYS if is_visible_in_tree()
			else SubViewport.UPDATE_DISABLED)
		_canvas.queue_redraw()


# ------------------------------------------------------------- drawing ----
func _font(style: String) -> Font:
	if not _fonts.has(style):
		var font := FontVariation.new()
		font.base_font = STYLES[style][0]
		font.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): STYLES[style][1]}
		font.spacing_glyph = STYLES[style][3]
		_fonts[style] = font
	return _fonts[style]


func _draw_text(text: String, x: float, cy: float, style: String,
		align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT, color: Color = Color.TRANSPARENT) -> void:
	var font: Font = _font(style)
	var font_size: int = STYLES[style][2]
	var width: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	if align == HORIZONTAL_ALIGNMENT_CENTER:
		x -= width * 0.5
	elif align == HORIZONTAL_ALIGNMENT_RIGHT:
		x -= width
	var baseline: float = cy + (font.get_ascent(font_size) - font.get_descent(font_size)) * 0.5
	_canvas.draw_string(font, Vector2(x, baseline).round(), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size,
		STYLES[style][4] if color == Color.TRANSPARENT else color)


func _box(rect: Rect2, fill: Color, radius: int, border: Color = Color.TRANSPARENT) -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = fill
	box.set_corner_radius_all(radius)
	box.corner_detail = 16
	if border.a > 0.0:
		box.set_border_width_all(2)
		box.border_color = border
	_canvas.draw_style_box(box, rect)


func _paint() -> void:
	_box(Rect2(Vector2.ZERO, size_px), BG, RADIUS, HAIRLINE)
	for op: Callable in _ops:
		op.call()
	for i in range(items.size()):
		var item: Dictionary = items[i]
		var rect: Rect2 = item["rect"]
		var on: bool = i == selected
		var cy: float = rect.get_center().y
		if item["kind"] == "option":
			if not item.get("enabled", true):
				_draw_text(item["label"], _pad, cy, "label", HORIZONTAL_ALIGNMENT_LEFT, FAINT)
				_draw_text(item["value"], size_px.x - _pad - VALUE_W * 0.5, cy, "value", HORIZONTAL_ALIGNMENT_CENTER, MUTED)
				continue
			if on:
				_box(rect, SELECT, 18)
			var value_left: float = size_px.x - _pad - VALUE_W
			_draw_text(item["label"], _pad, cy, "label", HORIZONTAL_ALIGNMENT_LEFT, TEXT if on else MUTED)
			_draw_text(item["value"], value_left + VALUE_W * 0.5, cy, "value", HORIZONTAL_ALIGNMENT_CENTER)
			_draw_text("‹", value_left, cy - 3.0, "chevron", HORIZONTAL_ALIGNMENT_LEFT, TEXT if on else FAINT)
			_draw_text("›", size_px.x - _pad, cy - 3.0, "chevron", HORIZONTAL_ALIGNMENT_RIGHT, TEXT if on else FAINT)
		else:
			var radius: int = int(rect.size.y * 0.5)
			var filled: bool = item["kind"] == "primary"
			if filled:
				_box(rect, TEXT, radius)
				if on:
					_box(rect.grow(7.0), Color.TRANSPARENT, radius + 7, Color(TEXT, 0.55))
			else:
				_box(rect, SELECT if on else Color.TRANSPARENT, radius, TEXT if on else HAIRLINE)
			_draw_text(item["label"], rect.get_center().x, cy, "button", HORIZONTAL_ALIGNMENT_CENTER,
				Color(0.04, 0.04, 0.05) if filled else TEXT)
	if cursor.x >= 0.0:
		_canvas.draw_circle(cursor, 13.0, Color(0.0, 0.0, 0.0, 0.55), true, -1.0, true)
		_canvas.draw_circle(cursor, 9.0, Color.WHITE, true, -1.0, true)
