@tool
extends ConfirmationDialog
## Diálogo para preconfigurar un agente ACP conocido por su variable de API key
## (Google AI Studio, Anthropic, OpenAI, OpenRouter, DeepSeek).

signal profile_created(profile: Dictionary)

const I18n := preload("res://addons/forge_anvil_common/core/i18n.gd")
const AgentTheme := preload("../agent_theme.gd")
const ExtensionsUi := preload("../extensions/extensions_ui.gd")
const ApiKeyPresets := preload("../../core/api_key_presets.gd")

## `() -> PackedStringArray`: IDs de perfiles ya cargados en Ajustes.
var existing_ids_provider: Callable

var _provider_option: OptionButton
var _needs_label: Label
var _name_edit: LineEdit
var _env_edit: LineEdit
var _env_status_label: Label
var _model_row: VBoxContainer
var _model_edit: LineEdit
var _preview_label: Label
var _error_label: Label


func _init() -> void:
	title = I18n.t("Add agent by API key")
	ok_button_text = I18n.t("Add")
	cancel_button_text = I18n.t("Cancel")
	dialog_hide_on_ok = false
	wrap_controls = false
	min_size = Vector2i(AgentTheme.px(500), AgentTheme.px(380))
	confirmed.connect(_on_confirmed)
	_build()


func _build() -> void:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(scroll)
	var page := VBoxContainer.new()
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.add_theme_constant_override(&"separation", AgentTheme.px(8))
	scroll.add_child(page)
	page.add_child(ExtensionsUi.muted(I18n.t("Pick a known provider to prefill the agent's command, CLI arguments and environment variables. Keys are never saved: the profile reads $VARIABLE from the editor's environment.")))
	_provider_option = OptionButton.new()
	_provider_option.name = "ProviderOption"
	for preset: Dictionary in ApiKeyPresets.PRESETS:
		_provider_option.add_item(I18n.t(str(preset.name)))
	_provider_option.item_selected.connect(_apply_preset)
	page.add_child(_provider_option)
	_needs_label = ExtensionsUi.muted("")
	page.add_child(_needs_label)
	_name_edit = _labeled_line(page, I18n.t("Name"), "ProfileName")
	_env_edit = _labeled_line(page, I18n.t("API key environment variable"), "ApiKeyEnvVar")
	_env_edit.text_changed.connect(func(_t: String) -> void: _on_env_changed())
	_env_status_label = ExtensionsUi.muted("")
	page.add_child(_env_status_label)
	_model_row = VBoxContainer.new()
	_model_row.add_theme_constant_override(&"separation", AgentTheme.px(4))
	_model_edit = _labeled_line(_model_row, I18n.t("Model (optional)"), "ModelEdit")
	_model_edit.text_changed.connect(func(_t: String) -> void: _refresh_preview())
	_model_row.add_child(ExtensionsUi.muted(I18n.t("Leave empty to use the agent's default or pick the model in the dock composer.")))
	page.add_child(_model_row)
	var card := ExtensionsUi.card()
	_preview_label = ExtensionsUi.muted("")
	_preview_label.add_theme_font_override(&"font", AgentTheme.mono_font())
	card.add_child(_preview_label)
	page.add_child(card)
	_error_label = ExtensionsUi.error_label("")
	page.add_child(_error_label)


func open() -> void:
	_provider_option.select(0)
	_apply_preset(0)
	_error_label.text = ""
	if is_inside_tree():
		popup_centered_clamped(Vector2i(AgentTheme.px(540), AgentTheme.px(480)), 0.85)
		_provider_option.grab_focus()
		ExtensionsUi.refit_dialog(self)


func _labeled_line(parent: VBoxContainer, text: String, node_name: String) -> LineEdit:
	var label := ExtensionsUi.muted(text)
	parent.add_child(label)
	var edit := LineEdit.new()
	edit.name = node_name
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(edit)
	register_text_enter(edit)
	return edit


func _selected_preset() -> Dictionary:
	var idx := clampi(_provider_option.selected, 0, ApiKeyPresets.PRESETS.size() - 1)
	return ApiKeyPresets.PRESETS[idx]


func _apply_preset(index: int) -> void:
	if index < 0 or index >= ApiKeyPresets.PRESETS.size():
		return
	var preset := ApiKeyPresets.PRESETS[index]
	_needs_label.text = I18n.t(str(preset.get("needs", "")))
	_name_edit.text = I18n.t(str(preset.get("name", "")))
	_env_edit.text = ApiKeyPresets.source_var_of(preset)
	_model_edit.text = ""
	var has_model := str(preset.get("model_mode", "none")) != "none"
	_model_row.visible = has_model
	_model_edit.placeholder_text = str(preset.get("model_placeholder", ""))
	_error_label.text = ""
	_on_env_changed()
	if is_inside_tree() and visible:
		ExtensionsUi.refit_dialog(self)


func _on_env_changed() -> void:
	_error_label.text = ""
	var raw := _env_edit.text
	var clean := ApiKeyPresets.clean_var_name(raw)
	var err := ApiKeyPresets.validate_env_var(raw)
	if clean.is_empty():
		_env_status_label.text = ""
	elif not err.is_empty():
		_env_status_label.text = err
		_env_status_label.add_theme_color_override(&"font_color", AgentTheme.ERROR)
	elif ApiKeyPresets.env_is_set(raw):
		_env_status_label.text = I18n.t("Found in the editor's environment.")
		_env_status_label.add_theme_color_override(&"font_color", AgentTheme.ADDED)
	else:
		_env_status_label.text = I18n.t("Not set in the editor's environment yet. Export %s before starting Godot.") % clean
		_env_status_label.add_theme_color_override(&"font_color", AgentTheme.WARNING)
	_refresh_preview()


func _refresh_preview() -> void:
	var preset := _selected_preset()
	var model := _model_edit.text if _model_row.visible else ""
	var profile := ApiKeyPresets.build_profile(preset, _env_edit.text, model, str(preset.get("id", "agent")), _name_edit.text)
	_preview_label.text = ApiKeyPresets.preview_summary(profile)


func _on_confirmed() -> void:
	var err := ApiKeyPresets.validate_env_var(_env_edit.text)
	if not err.is_empty():
		_error_label.text = err
		return
	var preset := _selected_preset()
	var existing: PackedStringArray = existing_ids_provider.call() if existing_ids_provider.is_valid() else PackedStringArray()
	var id := ApiKeyPresets.unique_id(str(preset.get("id", "agent")), existing)
	var model := _model_edit.text if _model_row.visible else ""
	var profile := ApiKeyPresets.build_profile(preset, _env_edit.text, model, id, _name_edit.text)
	_error_label.text = ""
	profile_created.emit(profile)
	hide()
