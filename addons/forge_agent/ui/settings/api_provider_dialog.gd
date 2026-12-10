@tool
extends ConfirmationDialog
## Diálogo para preconfigurar un agente ACP por API key eligiendo proveedor, CLI compatible
## y origen de la clave (almacén local fuera de git o variable de entorno).

signal profile_created(profile: Dictionary)

const I18n := preload("res://addons/forge_anvil_common/core/i18n.gd")
const AgentTheme := preload("../agent_theme.gd")
const ExtensionsUi := preload("../extensions/extensions_ui.gd")
const ApiKeyPresets := preload("../../core/api_key_presets.gd")
const SecretStore := preload("../../core/secret_store.gd")

## `() -> PackedStringArray`: IDs de perfiles ya cargados en Ajustes.
var existing_ids_provider: Callable
## `(binary: String) -> String`: inyectable para tests; vacío usa CommandResolver.resolve.
var cli_resolver: Callable

var _provider_option: OptionButton
var _cli_option: OptionButton
var _cli_status_label: Label
var _cli_note_label: Label
var _name_edit: LineEdit
var _source_option: OptionButton
var _local_row: VBoxContainer
var _key_edit: LineEdit
var _local_status_label: Label
var _clear_key_button: Button
var _env_row: VBoxContainer
var _env_edit: LineEdit
var _env_status_label: Label
var _model_row: VBoxContainer
var _model_edit: LineEdit
var _preview_label: Label
var _error_label: Label
var _cli_ids: PackedStringArray = []


func _init() -> void:
	title = I18n.t("Add agent by API key")
	ok_button_text = I18n.t("Add")
	cancel_button_text = I18n.t("Cancel")
	dialog_hide_on_ok = false
	wrap_controls = false
	min_size = Vector2i(AgentTheme.px(520), AgentTheme.px(440))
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
	page.add_child(ExtensionsUi.muted(I18n.t("Pick a provider and a compatible ACP CLI. Keys saved locally live outside the project (never committed to git) and profiles only store a reference.")))
	_build_provider_and_cli(page)
	_name_edit = _labeled_line(page, I18n.t("Name"), "ProfileName")
	_build_key_source(page)
	_build_model_and_preview(page)


func _build_provider_and_cli(page: VBoxContainer) -> void:
	page.add_child(ExtensionsUi.muted(I18n.t("Provider")))
	_provider_option = OptionButton.new()
	_provider_option.name = "ProviderOption"
	for provider: Dictionary in ApiKeyPresets.PROVIDERS:
		_provider_option.add_item(I18n.t(str(provider.name)))
	_provider_option.item_selected.connect(_apply_provider)
	page.add_child(_provider_option)
	page.add_child(ExtensionsUi.muted(I18n.t("Agent CLI")))
	_cli_option = OptionButton.new()
	_cli_option.name = "CliOption"
	_cli_option.item_selected.connect(_apply_cli)
	page.add_child(_cli_option)
	_cli_status_label = ExtensionsUi.muted("")
	page.add_child(_cli_status_label)
	_cli_note_label = ExtensionsUi.muted("")
	page.add_child(_cli_note_label)


func _build_key_source(page: VBoxContainer) -> void:
	page.add_child(ExtensionsUi.muted(I18n.t("API key storage")))
	_source_option = OptionButton.new()
	_source_option.name = "KeySourceOption"
	_source_option.add_item(I18n.t("Local vault (stored outside project / git)"))
	_source_option.add_item(I18n.t("Environment variable ($VAR)"))
	_source_option.item_selected.connect(func(_i: int) -> void: _refresh_key_source())
	page.add_child(_source_option)
	_local_row = VBoxContainer.new()
	_local_row.add_theme_constant_override(&"separation", AgentTheme.px(4))
	_key_edit = _labeled_line(_local_row, I18n.t("API key"), "KeyValueEdit")
	_key_edit.secret = true
	_key_edit.text_changed.connect(func(_t: String) -> void: _error_label.text = "")
	var local_bar := HBoxContainer.new()
	local_bar.add_theme_constant_override(&"separation", AgentTheme.px(8))
	_local_status_label = ExtensionsUi.muted("")
	_local_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	local_bar.add_child(_local_status_label)
	_clear_key_button = Button.new()
	_clear_key_button.name = "ClearKeyButton"
	_clear_key_button.text = I18n.t("Remove saved key")
	_clear_key_button.flat = true
	_clear_key_button.pressed.connect(_on_clear_key)
	local_bar.add_child(_clear_key_button)
	_local_row.add_child(local_bar)
	page.add_child(_local_row)
	_env_row = VBoxContainer.new()
	_env_row.add_theme_constant_override(&"separation", AgentTheme.px(4))
	_env_edit = _labeled_line(_env_row, I18n.t("API key environment variable"), "ApiKeyEnvVar")
	_env_edit.text_changed.connect(func(_t: String) -> void: _on_env_changed())
	_env_status_label = ExtensionsUi.muted("")
	_env_row.add_child(_env_status_label)
	page.add_child(_env_row)


func _build_model_and_preview(page: VBoxContainer) -> void:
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
	_source_option.select(0)
	_apply_provider(0)
	_error_label.text = ""
	if is_inside_tree():
		popup_centered_clamped(Vector2i(AgentTheme.px(560), AgentTheme.px(540)), 0.85)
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


func _selected_provider() -> Dictionary:
	var idx := clampi(_provider_option.selected, 0, ApiKeyPresets.PROVIDERS.size() - 1)
	return ApiKeyPresets.PROVIDERS[idx]


func _selected_cli_id() -> String:
	if _cli_ids.is_empty():
		return ""
	var idx := clampi(_cli_option.selected, 0, _cli_ids.size() - 1)
	return _cli_ids[idx]


func _selected_key_source() -> String:
	return ApiKeyPresets.KEY_SOURCE_LOCAL if _source_option.selected == 0 else ApiKeyPresets.KEY_SOURCE_ENV


func _apply_provider(index: int) -> void:
	if index < 0 or index >= ApiKeyPresets.PROVIDERS.size():
		return
	var provider := ApiKeyPresets.PROVIDERS[index]
	_cli_option.clear()
	_cli_ids.clear()
	for entry: Dictionary in provider.get("clis", []):
		var cli_id := str(entry.get("cli", ""))
		_cli_ids.append(cli_id)
		_cli_option.add_item(I18n.t(str(ApiKeyPresets.cli_spec(cli_id).get("name", cli_id))))
	var cli_idx := ApiKeyPresets.default_cli_index(provider, cli_resolver)
	_cli_option.select(cli_idx)
	_env_edit.text = str(provider.get("default_key_name", ""))
	_key_edit.text = ""
	_apply_cli(cli_idx)


func _apply_cli(index: int) -> void:
	if index < 0 or index >= _cli_ids.size():
		return
	var provider := _selected_provider()
	var cli_id := _cli_ids[index]
	var spec := ApiKeyPresets.cli_spec(cli_id)
	var entry := ApiKeyPresets.provider_cli_entry(provider, cli_id)
	var resolved := ApiKeyPresets.resolve_cli(cli_id, cli_resolver)
	_name_edit.text = ApiKeyPresets.default_display_name(provider, cli_id)
	_update_cli_status(spec, resolved)
	_cli_note_label.text = I18n.t(str(spec.get("note", "")))
	_cli_note_label.visible = not _cli_note_label.text.is_empty()
	_model_edit.text = ""
	var has_model := str(spec.get("model_mode", "none")) != "none"
	_model_row.visible = has_model
	_model_edit.placeholder_text = str(entry.get("model_placeholder", ""))
	_error_label.text = ""
	_refresh_key_source()


func _update_cli_status(spec: Dictionary, resolved: Dictionary) -> void:
	if bool(resolved.get("installed", false)):
		_cli_status_label.text = I18n.t("Installed in PATH: %s") % str(resolved.get("path", ""))
		_cli_status_label.add_theme_color_override(&"font_color", AgentTheme.ADDED)
	elif bool(resolved.get("via_npx", false)) and bool(resolved.get("available", false)):
		_cli_status_label.text = I18n.t("%s not in PATH — will run via npx.") % str(spec.get("binary", ""))
		_cli_status_label.add_theme_color_override(&"font_color", AgentTheme.WARNING)
	elif bool(resolved.get("via_npx", false)):
		_cli_status_label.text = I18n.t("Neither %s nor npx found in PATH. Install Node.js or the CLI first.") % str(spec.get("binary", ""))
		_cli_status_label.add_theme_color_override(&"font_color", AgentTheme.ERROR)
	else:
		_cli_status_label.text = I18n.t("%s not found in PATH. Install it before starting this agent.") % str(spec.get("binary", ""))
		_cli_status_label.add_theme_color_override(&"font_color", AgentTheme.WARNING)


func _refresh_key_source() -> void:
	var is_local := _selected_key_source() == ApiKeyPresets.KEY_SOURCE_LOCAL
	_local_row.visible = is_local
	_env_row.visible = not is_local
	_error_label.text = ""
	if is_local:
		_refresh_local_status()
	else:
		_on_env_changed()
	_refresh_preview()
	if is_inside_tree() and visible:
		ExtensionsUi.refit_dialog(self)


func _refresh_local_status() -> void:
	var key_name := str(_selected_provider().get("default_key_name", ""))
	var saved := SecretStore.has_secret(key_name)
	_clear_key_button.visible = saved
	if saved:
		_key_edit.placeholder_text = I18n.t("Leave empty to keep saved key, or paste a new one to replace")
		_local_status_label.text = I18n.t("Saved locally as %s (0600, outside git).") % key_name
		_local_status_label.add_theme_color_override(&"font_color", AgentTheme.ADDED)
	else:
		_key_edit.placeholder_text = I18n.t("Paste API key (stored locally outside the project)")
		_local_status_label.text = I18n.t("Not saved locally yet. Stored in %s.") % SecretStore.secrets_dir()
		_local_status_label.add_theme_color_override(&"font_color", AgentTheme.WARNING)


func _on_clear_key() -> void:
	var key_name := str(_selected_provider().get("default_key_name", ""))
	SecretStore.delete_secret(key_name)
	_key_edit.text = ""
	_refresh_local_status()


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
	var provider := _selected_provider()
	var cli_id := _selected_cli_id()
	var source := _selected_key_source()
	var key_name := str(provider.get("default_key_name", "")) if source == ApiKeyPresets.KEY_SOURCE_LOCAL else _env_edit.text
	var model := _model_edit.text if _model_row.visible else ""
	var profile := ApiKeyPresets.build_profile(provider, cli_id, source, key_name, model, ApiKeyPresets.default_profile_id(provider, cli_id), _name_edit.text, cli_resolver)
	_preview_label.text = ApiKeyPresets.preview_summary(profile)


func _on_confirmed() -> void:
	var provider := _selected_provider()
	var cli_id := _selected_cli_id()
	var source := _selected_key_source()
	var key_name := str(provider.get("default_key_name", ""))
	if source == ApiKeyPresets.KEY_SOURCE_LOCAL:
		var pasted := _key_edit.text.strip_edges()
		if not pasted.is_empty():
			var save_err := SecretStore.save_secret(key_name, pasted)
			if save_err != OK:
				_error_label.text = I18n.t("Could not save key locally (%s).") % error_string(save_err)
				return
		elif not SecretStore.has_secret(key_name):
			_error_label.text = I18n.t("Paste an API key or switch to Environment variable ($VAR).")
			return
	else:
		var err := ApiKeyPresets.validate_env_var(_env_edit.text)
		if not err.is_empty():
			_error_label.text = err
			return
		key_name = _env_edit.text
	var existing: PackedStringArray = existing_ids_provider.call() if existing_ids_provider.is_valid() else PackedStringArray()
	var id := ApiKeyPresets.unique_id(ApiKeyPresets.default_profile_id(provider, cli_id), existing)
	var model := _model_edit.text if _model_row.visible else ""
	var profile := ApiKeyPresets.build_profile(provider, cli_id, source, key_name, model, id, _name_edit.text, cli_resolver)
	_key_edit.text = ""
	_error_label.text = ""
	profile_created.emit(profile)
	hide()
