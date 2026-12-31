class_name UiThemeHelper
extends RefCounted

## Minimalist prehistoric dark-stone & warm-ochre UI styling helpers.

const BG_PANEL: Color = Color(0.12, 0.11, 0.10, 0.93)
const BG_CARD: Color = Color(0.16, 0.15, 0.13, 0.95)
const BORDER_STONE: Color = Color(0.33, 0.30, 0.25, 0.90)
const ACCENT_OCHRE: Color = Color(0.82, 0.62, 0.28, 1.0)
const ACCENT_PAUSED: Color = Color(0.82, 0.36, 0.26, 1.0)
const TEXT_PRIMARY: Color = Color(0.93, 0.90, 0.84, 1.0)
const TEXT_MUTED: Color = Color(0.70, 0.66, 0.59, 1.0)
const CHECKBOX_OFF_WHITE: Color = Color(0.92, 0.89, 0.83, 1.0)

static var _checkbox_unchecked_tex: Texture2D = null
static var _checkbox_checked_tex: Texture2D = null
static var _swatch_cache: Dictionary = {} # rgba32 int -> ImageTexture


static func make_swatch_icon(fill_col: Color, sz: int = 10) -> Texture2D:
	var key: int = fill_col.to_rgba32() ^ (sz << 1)
	if _swatch_cache.has(key):
		return _swatch_cache[key]
	var img := Image.create(sz, sz, false, Image.FORMAT_RGBA8)
	var border_col: Color = fill_col.darkened(0.45)
	border_col.a = fill_col.a
	for y in range(sz):
		for x in range(sz):
			var is_border: bool = (x == 0 or x == sz - 1 or y == 0 or y == sz - 1)
			img.set_pixel(x, y, border_col if is_border else fill_col)
	var tex: ImageTexture = ImageTexture.create_from_image(img)
	_swatch_cache[key] = tex
	return tex


static func make_panel_style(bg: Color = BG_PANEL, border: Color = BORDER_STONE, radius: int = 6, pad: int = 10) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = float(pad)
	sb.content_margin_right = float(pad)
	sb.content_margin_top = float(pad)
	sb.content_margin_bottom = float(pad)
	return sb


static func make_button_style(bg: Color, border: Color, pad_x: int = 8, pad_y: int = 5) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = float(pad_x)
	sb.content_margin_right = float(pad_x)
	sb.content_margin_top = float(pad_y)
	sb.content_margin_bottom = float(pad_y)
	return sb


static func style_button(btn: Button, active: bool = false, accent: Color = ACCENT_OCHRE, pad_x: int = 8, pad_y: int = 5) -> void:
	# FOCUS_NONE ensures pressing Spacebar NEVER clicks a focused UI button instead of toggling Pause.
	btn.focus_mode = Control.FOCUS_NONE
	var base_bg: Color = accent.darkened(0.45) if active else Color(0.19, 0.18, 0.16, 1.0)
	var base_border: Color = accent if active else BORDER_STONE
	btn.add_theme_stylebox_override("normal", make_button_style(base_bg, base_border, pad_x, pad_y))
	btn.add_theme_stylebox_override("hover", make_button_style(base_bg.lightened(0.12), base_border.lightened(0.15), pad_x, pad_y))
	btn.add_theme_stylebox_override("pressed", make_button_style(accent.darkened(0.35), accent, pad_x, pad_y))
	btn.add_theme_stylebox_override("disabled", make_button_style(Color(0.14, 0.13, 0.12, 0.6), Color(0.24, 0.22, 0.20, 0.5), pad_x, pad_y))
	btn.add_theme_color_override("font_color", TEXT_PRIMARY)
	btn.add_theme_color_override("font_hover_color", Color.WHITE)
	btn.add_theme_color_override("font_pressed_color", Color.WHITE)


static func make_section_label(text_val: String, font_size: int = 14) -> Label:
	var lbl := Label.new()
	lbl.text = text_val
	lbl.add_theme_font_size_override("font_size", font_size)
	lbl.add_theme_color_override("font_color", ACCENT_OCHRE)
	return lbl


static func style_checkbox(chk: CheckBox) -> void:
	chk.focus_mode = Control.FOCUS_NONE
	chk.add_theme_icon_override("unchecked", _get_checkbox_unchecked_icon())
	chk.add_theme_icon_override("checked", _get_checkbox_checked_icon())
	chk.add_theme_icon_override("unchecked_disabled", _get_checkbox_unchecked_icon())
	chk.add_theme_icon_override("checked_disabled", _get_checkbox_checked_icon())


static func _get_checkbox_unchecked_icon() -> Texture2D:
	if _checkbox_unchecked_tex != null:
		return _checkbox_unchecked_tex
	var img: Image = _make_checkbox_base_image(CHECKBOX_OFF_WHITE, Color(0.42, 0.38, 0.32, 1.0))
	_checkbox_unchecked_tex = ImageTexture.create_from_image(img)
	return _checkbox_unchecked_tex


static func _get_checkbox_checked_icon() -> Texture2D:
	if _checkbox_checked_tex != null:
		return _checkbox_checked_tex
	var img: Image = _make_checkbox_base_image(ACCENT_OCHRE, Color(0.96, 0.86, 0.60, 1.0))
	var mark_col := Color(0.10, 0.09, 0.08, 1.0)
	# Crisp 2px-thick checkmark inside the 14x14 icon
	var pts: Array[Vector2i] = [
		Vector2i(3, 7), Vector2i(4, 8), Vector2i(5, 9), Vector2i(6, 10),
		Vector2i(7, 9), Vector2i(8, 8), Vector2i(9, 7), Vector2i(10, 6), Vector2i(11, 5),
	]
	for p in pts:
		img.set_pixel(p.x, p.y, mark_col)
		if p.y - 1 >= 2:
			img.set_pixel(p.x, p.y - 1, mark_col)
	_checkbox_checked_tex = ImageTexture.create_from_image(img)
	return _checkbox_checked_tex


static func _make_checkbox_base_image(fill_col: Color, border_col: Color) -> Image:
	var sz: int = 14
	var img := Image.create(sz, sz, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	for y in range(sz):
		for x in range(sz):
			# 1px corner cutout for subtle rounded look
			var is_corner: bool = (x == 0 or x == sz - 1) and (y == 0 or y == sz - 1)
			if is_corner:
				continue
			var is_border: bool = (x == 0 or x == sz - 1 or y == 0 or y == sz - 1)
			img.set_pixel(x, y, border_col if is_border else fill_col)
	return img


static func commit_active_focus(ctx: Node) -> void:
	## Commits any typed value in a currently focused SpinBox/LineEdit before FOCUS_NONE button actions run.
	if ctx == null or ctx.get_viewport() == null:
		return
	var focused: Control = ctx.get_viewport().gui_get_focus_owner()
	if focused is LineEdit:
		var parent_node: Node = focused.get_parent()
		if parent_node is SpinBox:
			(parent_node as SpinBox).apply()
		focused.release_focus()
