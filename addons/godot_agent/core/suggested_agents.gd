@tool
extends RefCounted
## Los agentes que se ofrecen cuando no hay ninguno configurado (m12-15, m12-21): los dos que se
## prueban en cada versión, con lo que piden. Cualquier otro se agrega desde el registro de ACP, sin
## soporte declarado. Antigravity va por el ACP de su CLI (`agy acp`): el `antigravity-acp` del
## registro baja ~850 MB y no trae los modelos orquestadores.

const AgentProfile := preload("agent_profile.gd")

## `{key, name, needs, description, profile?, registry_query?}`. `needs` y `description` son textos
## para la UI (se traducen; el registro de ACP solo trae descripciones en inglés, m12-28). `key`
## marca como sugerido al agente del registro que lo contiene en su id o nombre.
const AGENTS: Array[Dictionary] = [
	{
		"key": "claude", "name": "Claude Code", "profile": AgentProfile.CLAUDE_CODE,
		"needs": "Node.js (npx) and a Claude account or an Anthropic API key",  # i18n
		"description": "Anthropic's coding agent: reads and edits the project, runs commands and uses the editor tools.",  # i18n
	},
	{
		# «agy» y no «antigravity»: el antigravity-acp del registro no es el sugerido.
		"key": "agy", "name": "Google Antigravity", "profile": AgentProfile.ANTIGRAVITY,
		"needs": "The Antigravity CLI (agy) and a Google account",  # i18n
		"description": "Google's coding agent, with Gemini, Claude and GPT models in its plan.",  # i18n
	},
]


## El sugerido que corresponde a un agente del registro (por id o nombre), o {}.
static func matching(agent_id: String, agent_name: String) -> Dictionary:
	var text := ("%s %s" % [agent_id, agent_name]).to_lower()
	for suggested: Dictionary in AGENTS:
		if text.contains(str(suggested.key)):
			return suggested
	return {}


## El perfil listo para guardar, o {} si este agente se agrega desde el registro.
static func profile_of(agent: Dictionary) -> Dictionary:
	if not agent.has("profile"):
		return {}
	var data: Dictionary = (agent.profile as Dictionary).duplicate(true)
	data.merge({"env": {}, "default": false})
	return data
