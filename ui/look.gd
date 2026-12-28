@tool
extends RefCounted;
## The look of the window. Every color, font and icon comes from the active editor theme.

const BACKGROUND := &"PilotBackground";
const CARD := &"PilotCard";
const WARNING_CARD := &"PilotWarningCard";
const QUESTION_CARD := &"PilotQuestionCard";
const PRIMARY_BUTTON := &"PilotPrimaryButton";
const MUTED := &"PilotMuted";
const TITLE := &"PilotTitle";
const FIGURE := &"PilotFigure";
const CODE := &"PilotCode";
const CODE_CARD := &"PilotCodeCard";
const TABS := &"PilotTabs";
const TIME_BAR := &"PilotTimeBar";

const RADIUS := 6;
const MUTED_ALPHA := 0.65;
## How far a card stands out from the window behind it.
const CARD_CONTRAST := 0.05;
const BAR_HEIGHT := 4;


static func scaled(pixels: float) -> int:
	return roundi(pixels * EditorInterface.get_editor_scale());


static func color(name: StringName) -> Color:
	return EditorInterface.get_editor_theme().get_color(name, &"Editor");


static func text_color() -> Color:
	return EditorInterface.get_editor_theme().get_color(&"font_color", &"Label");


static func muted_color() -> Color:
	return Color(text_color(), text_color().a * MUTED_ALPHA);


static func icon(name: StringName) -> Texture2D:
	return EditorInterface.get_editor_theme().get_icon(name, &"EditorIcons");


## Runs now and again each time the theme changes, for looks that a theme type cannot hold.
static func follow_theme(control: Control, apply: Callable) -> void:
	control.theme_changed.connect(apply);
	apply.call();


static func label(text := "", variation := &"") -> Label:
	var result := Label.new();
	result.text = text;
	result.theme_type_variation = variation;
	result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART;
	result.size_flags_horizontal = Control.SIZE_EXPAND_FILL;

	return result;


static func icon_view(name: StringName) -> TextureRect:
	var view := TextureRect.new();
	view.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED;
	set_icon(view, name);
	follow_theme(view, _refresh_icon.bind(view));

	return view;


static func set_icon(view: TextureRect, name: StringName) -> void:
	view.set_meta(&"icon", name);
	_refresh_icon(view);


static func _refresh_icon(view: TextureRect) -> void:
	view.texture = icon(view.get_meta(&"icon"));


static func button(text: String, action: Callable, variation := &"") -> Button:
	var result := Button.new();

	if (text != ""):
		result.name = text.to_pascal_case();

	result.text = text;
	result.theme_type_variation = variation;
	result.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN;
	result.pressed.connect(action);

	return result;


## A button without text needs a tooltip to say what it does.
static func icon_button(name: StringName, tooltip: String, action: Callable) -> Button:
	var result := button("", action, &"FlatButton");
	result.tooltip_text = tooltip;
	result.accessibility_name = tooltip;
	result.size_flags_vertical = Control.SIZE_SHRINK_BEGIN;
	follow_theme(result, func() -> void: result.icon = icon(name));

	return result;


## Returns the column inside the card, ready to be filled.
static func add_card(parent: Control, variation := CARD) -> VBoxContainer:
	var card := PanelContainer.new();
	card.theme_type_variation = variation;
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL;
	parent.add_child(card);
	var column := VBoxContainer.new();
	card.add_child(column);

	return column;


static func add_row(parent: Control) -> HBoxContainer:
	var row := HBoxContainer.new();
	parent.add_child(row);

	return row;


## Holds only what the window adds. Anything not set here falls through to the editor theme.
static func build_theme() -> Theme:
	var theme := Theme.new();
	_add_background(theme);
	_add_cards(theme);
	_add_texts(theme);
	_add_primary_button(theme);
	_add_tabs(theme);
	_add_bars(theme);

	return theme;


static func _box(background: Color, margin: Vector2, border := Color.TRANSPARENT) -> StyleBoxFlat:
	var box := StyleBoxFlat.new();
	box.bg_color = background;
	box.set_corner_radius_all(scaled(RADIUS));
	box.content_margin_left = scaled(margin.x);
	box.content_margin_right = scaled(margin.x);
	box.content_margin_top = scaled(margin.y);
	box.content_margin_bottom = scaled(margin.y);

	if (border.a > 0.0):
		box.border_color = border;
		box.set_border_width_all(maxi(1, scaled(1)));

	return box;


static func _add_background(theme: Theme) -> void:
	var box := _box(color(&"base_color"), Vector2(8, 8));
	box.set_corner_radius_all(0);
	theme.set_type_variation(BACKGROUND, &"PanelContainer");
	theme.set_stylebox(&"panel", BACKGROUND, box);


static func _add_cards(theme: Theme) -> void:
	var base := color(&"base_color");
	var raised := base.lerp(color(&"mono_color"), CARD_CONTRAST);
	var margin := Vector2(10, 8);
	var styles := {
		CARD: _box(raised, margin),
		WARNING_CARD: _box(raised, margin, Color(color(&"warning_color"), 0.6)),
		QUESTION_CARD: _box(raised, margin, Color(color(&"accent_color"), 0.6)),
		CODE_CARD: _box(color(&"dark_color_1"), Vector2(8, 4)),
	};

	for variation: StringName in styles:
		theme.set_type_variation(variation, &"PanelContainer");
		theme.set_stylebox(&"panel", variation, styles[variation]);


static func _add_texts(theme: Theme) -> void:
	var editor := EditorInterface.get_editor_theme();
	var bold := editor.get_font(&"bold", &"EditorFonts");
	var size := editor.get_font_size(&"main_size", &"EditorFonts");

	for variation: StringName in [MUTED, TITLE, FIGURE, CODE]:
		theme.set_type_variation(variation, &"Label");

	theme.set_color(&"font_color", MUTED, muted_color());
	theme.set_font(&"font", TITLE, bold);
	theme.set_font(&"font", FIGURE, bold);
	theme.set_font_size(&"font_size", FIGURE, size * 2);
	theme.set_font(&"font", CODE, editor.get_font(&"source", &"EditorFonts"));


static func _add_primary_button(theme: Theme) -> void:
	var accent := color(&"accent_color");
	var text := Color.BLACK if (accent.get_luminance() > 0.4) else Color.WHITE;
	theme.set_type_variation(PRIMARY_BUTTON, &"Button");
	var states := {
		&"normal": accent,
		&"hover": accent.lightened(0.15),
		&"pressed": accent.darkened(0.15),
		&"hover_pressed": accent.darkened(0.1),
	};

	for state: StringName in states:
		theme.set_stylebox(state, PRIMARY_BUTTON, _box(states[state], Vector2(12, 4)));

	for state: StringName in [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_focus_color",
			&"font_hover_pressed_color"]:
		theme.set_color(state, PRIMARY_BUTTON, text);


static func _add_tabs(theme: Theme) -> void:
	var clear := Color.TRANSPARENT;
	var margin := Vector2(10, 5);
	theme.set_type_variation(TABS, &"TabContainer");
	theme.set_stylebox(&"tab_selected", TABS, _box(Color(color(&"accent_color"), 0.2), margin));
	theme.set_stylebox(&"tab_hovered", TABS, _box(Color(color(&"mono_color"), 0.07), margin));
	theme.set_stylebox(&"tab_unselected", TABS, _box(clear, margin));
	theme.set_stylebox(&"tabbar_background", TABS, _box(clear, Vector2(0, 2)));
	theme.set_stylebox(&"panel", TABS, _box(clear, Vector2(0, 4)));
	theme.set_color(&"font_selected_color", TABS, text_color());
	theme.set_color(&"font_unselected_color", TABS, muted_color());
	theme.set_constant(&"side_margin", TABS, 0);


static func _add_bars(theme: Theme) -> void:
	var track := _box(Color(color(&"mono_color"), 0.1), Vector2.ZERO);
	theme.set_stylebox(&"background", &"ProgressBar", track);
	theme.set_stylebox(&"fill", &"ProgressBar", _box(color(&"accent_color"), Vector2.ZERO));
	theme.set_type_variation(TIME_BAR, &"ProgressBar");
	theme.set_stylebox(&"fill", TIME_BAR, _box(color(&"warning_color"), Vector2.ZERO));


static func bar(variation := &"") -> ProgressBar:
	var result := ProgressBar.new();
	result.theme_type_variation = variation;
	result.show_percentage = false;
	result.custom_minimum_size.y = scaled(BAR_HEIGHT);

	return result;
