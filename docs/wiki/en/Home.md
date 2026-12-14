<img src="https://raw.githubusercontent.com/dannroda/forge-agent/main/docs/design/branding/logos/forge_agent_tile.svg" alt="ForgeAgent" width="96">

# ForgeAgent wiki

**English** · [Español](../es/Inicio.md)

Godot Agent Harness puts a coding agent inside the Godot editor. The agent runs as a separate process. Claude Code and Google Antigravity (through its CLI, `agy acp`) are the supported agents, tested on Linux with each release; any other ACP agent can be added but isn't verified, and neither are macOS and Windows yet. GDScript and C# projects both work. The harness talks to it, shows the conversation in a dock, and gives it editor tools: it reads scenes, edits nodes with undo, runs the game and looks at frames. Every change goes through the editor and through a permission policy.

## Pages

| Page | What it covers |
|---|---|
| [Getting started](Getting-started.md) | Install from the release zip, sign in, the dock, your first prompts, the interface language. |
| [How it works](How-it-works.md) | The pieces: agent process, ACP, MCP server, editor sync, sessions. |
| [Modes and permissions](Modes-and-permissions.md) | Ask, Review, Build, Auto and One-shot, project modes, plans with playable criteria, the checks after each turn, hooks, recipes, rules by file, a turn's changes, the permission matrix, second opinion, messages between sessions and Remote Control. |
| [Editor tools](Editor-tools.md) | The `godot.*` tools the agent can call, what each one does, and the project's own tools. |
| [One-shot](One-shot.md) | Building a whole goal: spec, plan, budgets, checkpoints, quota, switching accounts, report. |
| [Review](Review.md) | Code review with findings in the Script Editor, playtests, regressions and how well they catch bugs. |
| [Inline completion](Inline-completion.md) | Grey suggestions while you type, local or with an LLM. |
| [Settings](Settings.md) | Where every setting lives, agent profiles, one account per tab, other MCP servers, Extensions, export, updating the addon. |
| [Troubleshooting](Troubleshooting.md) | Common problems and limitations by Godot version. |

## Ground rules

- The harness never merges, and never pushes on its own: the one exception is the optional [Push and open a PR](Review.md#comments-from-a-github-pull-request), off by default, and its variant that keeps pushing fixes to that pull request. One-shot works on its own branch, and you decide what to merge.
- It never stores API keys: profiles reference environment variables by name.
- It never reads the agent's credentials. From its configuration it reads only what it needs: for example the email Claude Code keeps there, to label accounts in the agent menu.
- The MCP server listens only on `127.0.0.1`, with a token that changes on every start.
- Nothing from the addon reaches an exported game.
- No telemetry. What goes to the agent and its provider, what the addon stores and how to delete it: [Privacy and data use](https://github.com/dannroda/forge-agent/blob/main/PRIVACY.md).
