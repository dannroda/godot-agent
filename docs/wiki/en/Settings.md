# Settings and profiles

[Home](Home.md) · [Español](../es/Settings.md)

Open **Settings** from the dock header's **⋯** menu. Each block is tagged **This project** (saved in the project's config and shared through git) or **You, every project** (saved in this machine's editor settings).

| Section | What's there |
|---|---|
| **General** | Accent color, dock position, language, what to show when the editor opens, notifications when the editor is in the background, [updates](#updating-the-addon). |
| **Agents** | Agent profiles (see below), second opinion, model by mode. |
| **Permissions** | The [permission matrix](Modes-and-permissions.md#permissions) per mode, the timeout to answer, the [Auto mode](Modes-and-permissions.md#auto-mode) lists of shell commands, and folders outside the project the agent may use. |
| **After each turn** | Checking the scripts, rules by file, a snapshot of the project on each turn, the project's checks and hooks, verifying a plan's criteria by playing, the notice for a game you run that stops with an error, and the pull request when closing a separate copy. |
| **One-shot** | The starting values of each One-shot (budgets, checkpoints, spec review), loop repeats, QA rounds, game criteria (weight and minimum), and the plan quota (warning and pause thresholds, what to do when it resets, reserve accounts with a warning about the providers' terms: see [One-shot](One-shot#reserve-accounts)). |
| **Code completion** | [Inline completion](Inline-completion.md). |
| **Advanced** | The addon's own MCP server (port, **Regenerate token**), result limits, the compact tool list, and the export filter. |

What you add lives in [Extensions](#extensions), not in Settings: other MCP servers, and the folders of recipes, project modes and project tools (**Change folder…** in their tabs).

## Where everything is stored

| What | Where | Scope |
|---|---|---|
| Agent profiles, MCP port, MCP servers for all your projects, quota, accent color, dock position, language, completion (including LLM profiles, without keys) | `EditorSettings`, prefix `godot_agent/` (lists such as profiles and servers are arrays of dictionaries; up to 0.1.15 they were JSON text and are converted on load) | you, all projects |
| Permissions, MCP servers of the project, budgets, checkpoints, loop threshold, criteria, tool limits, extra folders, project completion options | `res://addons/forge_agent/config/project_config.tres` | the project (can be committed) |
| Project modes, recipes, project tools | `res://agent_modes/`, `res://agent_recipes/`, `res://agent_tools/` (folders set in the Recipes, Modes and Tools tabs of Extensions) | the project (shared through git, left out of exports) |
| Approved plans, handoffs, reports, playtests and regressions | `.godot_agent/` in the project | the project |
| Session history | `user://godot_agent/sessions/` | you, this project |
| One-shot runs (state, last capture, reports; the last 20) | `user://godot_agent/oneshot/` | you, this project |
| Spec, progress and QA of each run | `.godot_agent/oneshot/<id>/` in the project | the project (travels in the agent's branch) |

The port, the accent color, the dock position and the language apply when you reopen the editor. Since Godot 4.8 the editor remembers where you left the dock, so the setting is only the initial position.

## Agent profiles

**Settings → Agents**: add, edit, remove and set the default. Each profile has a command, its arguments (one per line) and environment variables.

- **Keys**: in the environment, `NAME=$VARIABLE` takes the value of `VARIABLE` from the editor's environment when the agent starts. Settings refuses a literal value in variables with a secret-looking name (`*KEY*`, `*TOKEN*`, `*SECRET*`, `*PASSWORD*`). Example: `ANTHROPIC_API_KEY=$ANTHROPIC_API_KEY`.
- No agent comes preset. With none, the dock and this page suggest **Claude Code** (`npx -y @agentclientprotocol/claude-agent-acp`) and **Google Antigravity** (`agy acp`, the ACP server of its CLI, which brings the orchestrator models). These two are the supported agents; others from the ACP registry work through the same protocol but aren't verified. A program downloaded from the registry shows its version next to its name.
- The agent always receives `GODOT`/`GODOT_BIN` with the editor's binary; a profile can override them.
- **Second opinion**: the agent that reviews the work read only when you or the agent ask for one; **None** turns it off. See [Modes and permissions](Modes-and-permissions.md#second-opinion).
- **Model by mode**: the models remembered for each mode of the harness, picked in the composer; **Forget** stops that mode from changing the model. See [Modes and permissions](Modes-and-permissions.md#a-model-for-each-mode).
- **One account per tab**: the agent chip at the top of each dock tab picks that tab's agent and its account. An account is the agent's configuration folder, where it keeps its login, passed in an environment variable: `CLAUDE_CONFIG_DIR` (Claude Code), `GEMINI_HOME` (Google Antigravity) or `CODEX_HOME` (Codex). For another agent, set **Account folder variable** in its profile. The menu lists the agent's default folder and each folder in `~/.<folder>-profiles/` (for example `~/.claude-profiles/work` or `~/.gemini-profiles/work`), with the email for Claude Code accounts; **Other folder…** adds any other (an empty folder is a new account: the session asks you to sign in). So one tab can work with your personal account and another with your work account at the same time. A new tab starts with the last agent and account you picked, and a session from the history reopens with its account. In a profile's environment, `~/` is your home folder.

### From the ACP registry

**+ From the ACP registry…** lists the agents of the public [ACP registry](https://agentclientprotocol.com/registry) that Zed and JetBrains use (Claude, Codex, Gemini CLI, Copilot, Cursor, Google Antigravity, Goose, OpenCode…), with a filter. **Add** creates the profile: agents published on npm or PyPI run with `npx` or `uvx`, and the rest download a program for this platform into the editor's data folder (`godot_agent/agents/<id>/<version>/`), shared by all projects. The download is checked against the registry's sha256; when the registry has none, **Add** asks for a second click (**Add without checksum**). When the registry has a newer version of an agent you added, its card offers **Update to …**: it downloads the new version and changes only the profile's command, keeping its environment, account and name. **Add again** replaces the whole profile with the registry's. Some agents are big: the registry's `antigravity-acp` is about 900 MB (the suggested `agy acp` needs no download).

Google Antigravity asks you to sign in the first time (Google account, Gemini Enterprise, a Gemini API key or Agent Platform); the dock offers the methods it publishes.

### By API key

**+ By API key…** separates the **provider** (Google AI Studio, Anthropic API, OpenAI API, OpenRouter, DeepSeek API) from the **compatible ACP CLI** (`agy`, `gemini-cli`, `claude-agent-acp`, `codex-acp`, `opencode`). It prefers binaries already installed in `PATH` and only falls back to `npx` when needed. For Google Antigravity (`agy`), it adds `--app-data-dir antigravity-cli-api` so API key authentication does not overwrite your subscription login.

For key storage, you can pick:

- **Local vault (stored outside project / git)** (default): saves the key in `<editor_data_dir>/godot_agent/secrets/<NAME>.key` with `0600` permissions on Unix. The profile only stores a `secret:NAME` reference, so keys never enter the project, git or `EditorSettings` exports.
- **Environment variable (`$VAR`)**: reads the key from the editor's environment at launch.

Both `secret:NAME` and `$VAR` values are masked automatically in the Agent Log, chat, permission cards and session history.

## Other MCP servers

**Extensions → MCP servers** (dock **⋯** → **Extensions…**) lists the servers the agent has and, below, lets you edit the MCP servers of other programs (Blender, a database, a web service…). The addon passes them to the agent when a session opens, next to its own `godot` server, so they work with any ACP agent. Changes apply from the next session.

- **+ Add server**: a name (letters, digits, `-` and `_`), where it's saved, and either a command with arguments and environment (stdio) or a URL with headers (HTTP; only for agents that accept HTTP servers, otherwise it's left out with a notice).
- **Saved in**: *This project* goes into `project_config.tres` (it can be committed); *All my projects* goes into `EditorSettings`. If both have a server with the same name, the project's wins.
- **Keys**: in arguments, environment and headers, `$VARIABLE` or `${VARIABLE}` takes the value from the editor's environment when the session opens, for example `Authorization: Bearer $SENTRY_TOKEN`. Values with a secret-looking name must use a variable, and the Agent Log hides the resolved values.
- **Import .mcp.json** adds the servers of the project's `.mcp.json` that aren't on the list yet.
- **Approval on each machine**: a *This project* server comes with the project, so it only starts on a machine where its definition (command, arguments, environment, URL and headers) was approved. A server you add or edit here is approved when you save. One that came with the project, or that you imported from `.mcp.json`, shows **Not approved on this machine** and an **Allow on this machine** box. Until you allow it, the agent doesn't get it: when a session starts, a notice names the servers left out, with **Approve «name»…** for each and **Approve all…**, and each one shows exactly what it runs before you allow it. They start from the next session. If the definition changes, it asks again. Approvals are kept per user, in the editor settings. *All my projects* servers don't need it.
- The checkbox turns a server off without removing it.
- **Save servers** saves the list; **Discard changes** goes back to the saved one. Their permission rows are in **Settings → Permissions**.

Claude Code also loads the servers of its own configuration (`claude mcp add`, `.mcp.json`, `~/.claude.json`). Type `/mcp` in the chat to see their status, reconnect them or turn them off.

The tools of each server ask for permission until you allow them: see [MCP servers of other programs](Modes-and-permissions.md#mcp-servers-of-other-programs).

### Scope Compass

If the project has the [Scope Compass](https://github.com/dannroda/scope-compass) plugin enabled and its board (`compass/`), the board is how the project is organized, and you don't have to set anything up:

- The agent gets the `scompass` MCP server (tasks, milestones, documents) when a session opens, without `scompass mcp install`. It isn't on the list above and needs no approval: scompass comes from the install Scope Compass records, the plugin's path setting or the PATH, never from a folder inside the project. If no scompass is found, the session opens without it. A server of your own called `scompass` takes its place.
- The agent's context says the board is there and that `compass/AGENTS.md` has its rules. Starting from a task is just «look at m5-02»: the agent reads it first and keeps its steps, notes and status up to date as it works.
- `@` in the composer also lists the board: open tasks, milestones, documents and, last, done tasks. Type the id or words of the title (`@m5`, `@jump`); it inserts `@compass://task/m5-02` and the agent reads it with `show_task`.
- Reading the board never asks; writing to it is its own row in the permission matrix: see [MCP servers of other programs](Modes-and-permissions.md#mcp-servers-of-other-programs).

## Extensions

**Extensions** in the dock header's **⋯** menu opens a window with Claude Code's plugins, marketplaces, every MCP server the agent sees, skills, the project's Godot addons and instructions, and the list of the agent's editor tools. Changes apply right away through the Claude Code CLI (`claude`), with the agent profile's environment (for example `CLAUDE_CONFIG_DIR`). If `claude` isn't in the `PATH`, the window uses the one the ACP adapter downloads with npx.

- **Plugins**: the installed ones with an on/off switch, **Update** and **Uninstall**, their scope and the MCP servers each one brings (colored by their status); below, the available ones from your marketplaces, the most installed first, with a search box and **Install** (in the scope chosen at the top: user, project or local). If a plugin needs to run a command of its marketplace to install, the window shows the command and asks first.
- **Marketplaces**: add one (a GitHub `owner/repo`, a URL or a folder), update it or remove it.
- **MCP servers**: the addon's own servers from [Other MCP servers](#other-mcp-servers) and the ones Claude Code loads (user, project `.mcp.json`, local, claude.ai and plugins), each with its status: connected, needs auth, failed, pending approval, not configured. **Authenticate** runs `claude mcp login`, which opens the browser. In a session, `/mcp` in the chat reconnects or turns off a server.
- **Skills**: Claude Code's skills, grouped by where they live: the project's (`.claude/skills`, shared with your team through git), yours (`skills` in Claude Code's config folder, for every project) and the ones installed plugins bring, each with its description, a button to open its `SKILL.md` and one to show its folder. The switch of a project or user skill turns it off **in this project** (saved in the project config): from the next session the agent doesn't see it and it leaves the `/` menu. Plugin skills have no switch: they turn on and off with their plugin in **Plugins**. **+** creates a skill from a template and opens its `SKILL.md`; the folder button imports a skill folder, a folder with several, or a zip; both put it in this project or in your skills, as chosen at the top. A user skill can be copied into the project, and project and user skills can be moved to the trash. **Use with all agents** moves a project or user skill to `.agents/skills` (in the project, or `~/.agents/skills`), the folder Google Antigravity, Codex and other agents read, and leaves a link in Claude Code's folder: one copy, used by every agent; the card says it's shared. **Only for Claude Code** moves it back. Deleting a shared skill removes both the folder and the link. Both options show only in a Claude Code tab, because the link goes in its account's folder. A shared project skill is committed as a symbolic link: a Windows clone needs `core.symlinks=true` (and Developer Mode), or Claude Code won't see it. While the Godot skills of the [godot-agent marketplace](https://github.com/dannroda/godot-agent-plugins) aren't installed, a card offers to add the marketplace and install its `gdscript` and `shaders` plugins. With another agent, the tab lists the skills that agent reads (`.agents/skills` in the project and its user folders, such as `~/.agents/skills` or `~/.gemini/config/skills` for Google Antigravity) and, for Antigravity, its plugins' skills.
- **Project addons**: the editor plugins in the project's `addons/` with an on/off switch (the harness itself has none) and **Update** when the Asset Store has a newer version. **Search the Asset Store…** opens a search of the [Godot Asset Store](https://store.godotengine.org) for this Godot version, sorted by relevance, recent updates, reviews or newest. **Install** downloads the newest stable release and shows what it will write before touching the project: only the `addons/` folder (zips often carry demos, a README or even a `project.godot`; a checkbox adds them), never overwriting a file that already exists, and **Enable its plugins** turns them on once the editor has imported the files. Paid assets are bought on the store website.
  - **Updates**: when the tab opens (and with the ↻ button) it asks the store for newer versions of the project's plugins; a plugin with one shows **Update to X**. Updating replaces the addon's folder (edits you made inside it are lost), removes the files the new version no longer has and leaves its plugins as they were. Each install is recorded in `.godot_agent/assets.json` (commit it so your team gets the same updates); a plugin installed by hand is matched with the store by its name, and only if its `plugin.cfg` has a version.
- **Tools**: everything the agent can do through the addon's editor tools, grouped by function (read the project, edit scenes, files, run and play the game, diagnostics, validation, project settings, resources, TileMaps, animation, API docs, Asset Store, profiler, sessions). Each tool shows the short description the agent sees, its permission group and what it asks for in each mode, in the order Ask, Review, Build, Auto, One-shot (✓ runs without asking · ? asks you · ✗ not allowed). The filter searches by name, description and permission. With the compact tool list on, the tools the agent reaches through `godot.methods` and `godot.run` are marked. It also opens from the dock's **⋯** menu (**What the agent can do (tools)…**) and from Settings → Advanced. The full list with parameters is in [Editor tools](Editor-tools.md).
- **Instructions**: the project's instructions for the agents, to read and edit: `CLAUDE.md` (Claude Code), `AGENTS.md` (Codex, Copilot, Cursor, OpenCode…) and `GEMINI.md` (Gemini CLI). **Add the project facts** writes what the harness can read on its own (Godot version, main scene, autoloads, named layers, input actions other than `ui_*`, top-level folders) between `<!-- godot-agent:project-facts -->` markers: adding it again updates that part and leaves the rest as you wrote it. Switching files saves the one you were editing. Agents read it from their next session. Rule files (`.agents/rules`, `.claude/rules`, `.cursor/rules`…) are listed too; a [rule by file](Modes-and-permissions.md#rules-by-file) shows its patterns and who applies it, **+ Rule or workflow** starts one in that folder's format, and **Test** says which rules apply to a path.
- **Memory**: what is remembered about the project, by entry: what you saved with `/remember <fact>` (alias `/recordar`; a section between `<!-- godot-agent:remembered -->` markers in the active agent's instructions file, the rest of the file untouched), what playtests learned (notes, findings marked not a bug, saved scripts), handoffs and approved plans in `.godot_agent/`, and Claude Code's own memories of this project for the active tab's account. Claude Code's memories are read only when you open this tab (only the `.md` files of `<configuration folder>/projects/<project>/memory/`); they can't be edited here, and deleting one moves it to the trash after asking. Other agents' own memories aren't readable.
- **Recipes**: the project's [recipes](Modes-and-permissions.md#recipes), each with ✓ or how many problems it has, and its `.json` in an editor that checks it as you type. **New** copies a template; **Use in the dock** opens the recipe's form.
- **Modes**: the project's [project modes](Modes-and-permissions.md#project-modes), checked the same way. **New mode** copies a template; **Use in the dock** puts the active tab in that mode.

Plugins load when a session opens: after a change, the window offers **New session**. Plugins and marketplaces are Claude Code's; with another agent profile those tabs say so.

## Export

An export plugin skips all of `addons/forge_agent/` and removes the playtest autoload, so the addon never reaches an exported game.

As a safety net, in case you export with the plugin disabled, add `addons/forge_agent/*` to the **exclude filter** of each preset (Export dialog, Resources tab). **Settings → Advanced → Export** shows which presets lack it and adds it after asking. Restart the editor after using that button, because the editor keeps the presets in memory.

## Updating the addon

When the editor opens (at most once a day), the addon checks the [releases](https://github.com/dannroda/godot-agent/releases) on GitHub. If there's a newer version, a notice shows up at the top of the dock:

- **What's new**: the release notes.
- **Update**: after you confirm, it downloads the release, checks that the zip is that version, saves the open scenes, closes the agent session, replaces `addons/forge_agent/` and restarts the editor. When the editor is back, the agent's tabs reopen with their sessions, as with **Restart and resume**.
- **Later**: hides the notice for that version.

**Settings → General → Updates** has **Check now** and turns off the check when the editor opens. **Check for updates** in the dock's **⋯** menu does the same check and shows the result in an editor notification.

The update keeps `config/project_config.tres` (the project's config). If you edited `config/system_prompt.md` or `config/quota_patterns.txt` and the new version changes them, your copy is saved in `user://godot_agent/update/backup-<previous version>/` before replacing it (the Output panel says where). Files you added to the addon folder that aren't code stay. User settings (`EditorSettings`) and history (`user://`) aren't touched.

If `addons/forge_agent` is a link to a clone of the repository, or `addons/godot_agent_dev/` is next to it, the addon is a development copy: it doesn't update itself, update it with git.

To update by hand: keep `config/project_config.tres` and the `config/` files you edited, delete `addons/forge_agent/`, unzip the new version and put those files back. The version is in **Project Settings → Plugins**.
