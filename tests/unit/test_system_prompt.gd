extends "test_case.gd"
## System prompt del harness: las convenciones de Godot van en todos los modos (m7-19).

const SessionController := preload("res://addons/forge_agent/session/session_controller.gd")
const SessionModel := preload("res://addons/forge_agent/session/session_model.gd")
const AgentLog := preload("res://addons/forge_anvil_common/core/agent_log.gd")
const GameCriteria := preload("res://addons/forge_agent/oneshot/game_criteria.gd")

const CONVENTIONS: PackedStringArray = [
	"Godot conventions", "scenes saved on disk", "built-in nodes", "Call down, signal up",
	"Statically typed", "Resources", "seed", "Verify after every change", "the project's file wins",
]


func test_conventions_in_every_mode() -> void:
	var model := SessionModel.new()
	var controller := SessionController.new()
	controller.setup(model, AgentLog.new(), "/tmp/project")
	for mode: int in [SessionModel.HarnessMode.ASK, SessionModel.HarnessMode.REVIEW, SessionModel.HarnessMode.BUILD, SessionModel.HarnessMode.ONESHOT]:
		model.set_harness_mode(mode)
		var prompt := controller.system_prompt()
		for text: String in CONVENTIONS:
			assert_true(prompt.contains(text), "modo %d: %s" % [mode, text])
	model.set_harness_mode(SessionModel.HarnessMode.REVIEW)
	assert_true(controller.system_prompt().contains("Departures from the Godot conventions"), "Revisar las reporta como hallazgos")
	var prompt := controller.system_prompt()
	assert_true(prompt.contains(ProjectSettings.globalize_path(SessionController.HEADLESS_GUIDE_PATH)), "la ruta de la guía headless (m14-06)")
	assert_false(RegEx.create_from_string("\\{[a-z_]+\\}").search(prompt) != null, "sin variables sin reemplazar")
	assert_true(FileAccess.get_file_as_string(SessionController.HEADLESS_GUIDE_PATH).contains("owner = root"), "la guía existe")


func test_code_criterion_uses_conventions() -> void:
	var code: Dictionary = GameCriteria.resolve().filter(func(c: Dictionary) -> bool: return c.id == "code")[0]
	for text: String in ["scenes saved on disk", "call down and signal up", "Resources", "seeded"]:
		assert_true(str(code.description).contains(text), text)


## m14-07: las reglas de C# van solo si el proyecto tiene un .csproj.
func test_csharp_rules_only_with_csproj() -> void:
	var dir := ProjectSettings.globalize_path(temp_dir("prompt_csharp"))
	var model := SessionModel.new()
	var controller := SessionController.new()
	controller.setup(model, AgentLog.new(), dir)
	assert_false(controller.system_prompt().contains("C# in this project"), "sin .csproj, sin reglas de C#")
	var file := FileAccess.open(dir.path_join("Game.csproj"), FileAccess.WRITE)
	file.store_string("<Project Sdk=\"Godot.NET.Sdk/4.7.2\" />")
	file.close()
	var prompt := controller.system_prompt()
	assert_true(prompt.contains("C# in this project") and prompt.contains("public partial class"), "con .csproj, las reglas")
	assert_false(RegEx.create_from_string("\\{[a-z_]+\\}").search(prompt) != null, "sin variables sin reemplazar")
	DirAccess.remove_absolute(dir.path_join("Game.csproj"))


## m19-01: las reglas de GDExtension van solo si hay un SConstruct, CMakeLists.txt o Cargo.toml.
func test_native_rules_only_with_build_system() -> void:
	var dir := ProjectSettings.globalize_path(temp_dir("prompt_native"))
	var model := SessionModel.new()
	var controller := SessionController.new()
	controller.setup(model, AgentLog.new(), dir)
	assert_false(controller.system_prompt().contains("GDExtension in this project"), "sin sistema de build, sin reglas")
	var file := FileAccess.open(dir.path_join("SConstruct"), FileAccess.WRITE)
	file.store_string("")
	file.close()
	var prompt := controller.system_prompt()
	assert_true(prompt.contains("GDExtension in this project") and prompt.contains("godot.build_extension"), "con SConstruct, las reglas")
	assert_false(RegEx.create_from_string("\\{[a-z_]+\\}").search(prompt) != null, "sin variables sin reemplazar")
	DirAccess.remove_absolute(dir.path_join("SConstruct"))
