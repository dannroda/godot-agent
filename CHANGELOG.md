# Changelog

All notable changes to Godot Agent Harness. The release workflow publishes the **Unreleased** section as the release notes and turns it into the new version's section, so write entries here, in English, as changes land.

## [Unreleased]

### Added

- **Code execution** (**Settings → Advanced**, off by default): the agent writes short snippets that call the godot tools and gets back only their result, instead of one tool call per step with every result in its context. Each tool still asks for its own permission.

- **Message times in the chat**: each of your messages and the agent's shows when it was sent (with the date if it wasn't today; the full date and time on hover). Reopened sessions show the original times; sessions saved before this version show none.

- **Standalone Markdown viewer**: `.md` files and long plans can now be opened in their own read-only window (with an **Approve and build** button when the plan is pending).

- **Live and manual quota refresh**: external CLI quota queries (e.g. `agy usage --json`) now run in parallel during active turns (polled every 45 s), and clicking the quota ring manually refreshes the quota indicator.

- **`godot.capture_scene`**: renders any 2D, UI or 3D scene off screen in its own `SubViewport` with scripts stripped on the in-memory instance (no gameplay `_ready()` or `@tool` runs, saved scene untouched). Supports `focus`, `hide`, best-angle selection in 3D, contact sheets (`sheet`), and framing warnings without hiding the image.

- **Scene validation in `godot.validate_scripts`**: when `paths` are provided, also instantiates in memory the scenes referencing each `.gd` script (up to 5 per script, 15 total) to catch attach-time errors.

- **Custom test runner auto-detection in `godot.run_tests`**: automatically detects `tests/run_tests.gd`, `test/run_tests.gd`, `tests/run_all.gd`, and `test/run_all.gd`, and accepts an explicit `runner` argument without shell commands or manual approval setup.

### Changed

- **Long conversation culling**: `ConversationView` hides entries far above the viewport behind a height spacer so switching tabs and laying out long sessions stays responsive.

### Fixed

- **MCP `godot` name collision handling**: detects when an agent already defines a global/project `godot` MCP server, warns on session open/resume, and auto-rejects renamed `godot_<hash>` duplicate servers to preserve session coordination.

- **Nested `EditorProgress` frames in MCP server**: defers MCP dispatch while inside a nested `Main::iteration` frame so tools do not re-enter an in-progress `EditorFileSystem` scan.

### Removed

- **`update-from-0.4-vX.zip`** is no longer published. To update from 0.4.x, install ForgeAgent and AnvilMcp by hand (see the README).

## [0.7.1] - 2026-12-14

### Changed

- **New ForgeAgent logo** in the editor (main screen and dock) and as the standalone app's icon. The documentation now calls the addon ForgeAgent.

## [0.7.0] - 2026-12-14

### Changed

- **ForgeAgent and AnvilMcp now live in separate repositories.** AnvilMcp, the `godot` MCP server, moves to [dannroda/anvil-mcp](https://github.com/dannroda/anvil-mcp), and this repository becomes [dannroda/forge-agent](https://github.com/dannroda/forge-agent). Old links redirect. From the next release, each repository publishes its own zip: `forge-agent-vX.zip` and `anvil-mcp-vX.zip`.
- **ForgeAgent requires AnvilMcp.** If AnvilMcp is missing, or its version is too old or too new, ForgeAgent doesn't load: it offers to download a compatible AnvilMcp release, installs it exactly as published, and restarts the editor. In a project managed by godot-manager, it installs it with `godot-manager plugins add` if the CLI is on the PATH. If AnvilMcp is installed but disabled, ForgeAgent enables it.
- **The shared library moved inside AnvilMcp**, from `addons/forge_anvil_common/` to `addons/anvil_mcp/common/`. Removing AnvilMcp now leaves no stray folder behind. AnvilMcp deletes the old folder on startup, unless godot-manager tracks it.
- **Updates:** ForgeAgent updates itself from its own repository, and updates AnvilMcp from the AnvilMcp repository when a newer release falls in the range the new agent accepts.

## [0.6.7] - 2026-12-14

### Security

- **No more `str_to_var()` on untrusted text.** Values coerced for tools and read by the playtest probe go through a literal parser that only accepts plain data.
- **Safer handling of external files and downloads.** Files from outside the project are no longer loaded with `ConfigFile.load`; ACP registry installs reject unsafe agent ids and versions, and `.tar` archives with links or paths outside their folder; the addon updater validates what it unpacks.
- **One check for protected `res://` paths**, shared by every tool that writes.

### Fixed

- **Git, builds and the separate window no longer run on threads.** They run as child processes read from the main thread, so reloading an addon script while one is running can't crash the editor. Patches from checkpoints keep their exact output.
- **Waits can't hang forever.** Every loop that waits on a frame has a deadline, and playtest steps are bounded.
- **Races in running the game, running tests and the stdio shim**, now driven by explicit state machines.
- **Closing the editor stops export tools**, and project tools must be `RefCounted`.
- **Separate window:** actions that do nothing there are hidden.
- Tested on Godot 4.8-stable (was 4.8-rc1) and 4.7.2.

## [0.6.6] - 2026-12-12

### Fixed

- **Antigravity 1.5: MCP tools ask like shell commands.** `agy acp` 1.5 sends every MCP call as `call_mcp_tool` with the server in its input, and the harness took them for terminal commands: each one asked, with no option to remember it. They are recognized again: board reads (Scope Compass) go to Read, `godot.*` tools are decided by AnvilMcp, and other servers to their own MCP group, where «always» can be chosen. Cards show `server.tool`.

## [0.6.5] - 2026-12-12

### Changed

- **One quota ring instead of two.** The ring next to the mode shows the fuller window, the 5-hour or the weekly one, and the popup marks which one it is. The ring and the popup bars now fill up as you use the quota; the texts still say how much is left («93 % left»).
- **Quota from the first moment.** With Claude Code the ring fills when the session opens, without sending a message: the harness asks `claude -p /usage`, which spends no tokens and leaves no session behind.
- **A notice per window.** When the 5-hour window, the week or the context passes the warning threshold, a notice shows in the chat and as an editor notification, once per window until it resets. It replaces the single «Plan quota at N %» notice.
- **Context chips take you there.** Clicking a chip above the input no longer removes it: the scene opens, the selection shows in the Inspector, a file opens in its editor (or in the file manager if it's outside the project) and an image opens in the viewer. Pasted and captured images show a thumbnail in their chip. The chip's **✕** takes it out of the context.
- **Code selections as chips.** Right-click → **Ask the agent** on selected code in the Script Editor adds a chip («player.gd:12-20») instead of pasting the code into the message; clicking it opens the script at that line.
- **Importing a 3D model from outside the project no longer asks like a shell command.** `godot.import_model` from an absolute path (for example a generated model in `/tmp`) counts as **Edit files**, so Build and Auto don't ask: only a valid glTF/GLB gets in. Replacing a model that's already in the project still asks.
- **Save the Agent Log.** A **Save** button in the Agent Log writes it to a file, and **Settings → Advanced → Also save the Agent Log to disk** (off by default) keeps writing it to `user://godot_agent/logs/` (one file per editor start, the 5 newest kept, without the raw protocol messages and with secrets masked), so it can be read after the editor closes. Each permission card also logs the group and tool the harness saw.

## [0.6.4] - 2026-12-12

### Fixed

- **Agent MCP configs follow Godot upgrades.** When the editor opens, AnvilMcp rewrites any `godot` stdio entry that runs its shim with a Godot binary that no longer exists (for example after replacing 4.8-rc3 with 4.8-stable) so it uses the open editor, including the older per-project entries in `~/.claude.json`. Entries that point to another installed Godot are left alone, so editors of different versions can stay open side by side.
- **Projects that ignore `export/` no longer lose plugin files.** The export plugins and the export-presets patcher moved from `addons/anvil_mcp/export/` and `addons/forge_agent/export/` to each plugin's `editor/` folder, so a common `export/` rule in a game's `.gitignore` no longer drops them (which broke both plugins on load). The built-in updater removes the old files; if you update by copying the folders by hand, delete `addons/anvil_mcp/export/` and `addons/forge_agent/export/`.

## [0.6.3] - 2026-12-10

### Added

- **AnvilMcp status indicator in the editor bottom bar.** A compact `● MCP · Ask / Auto` button next to the notification bell shows the MCP server state and pending project-tool approvals, and opens a quick menu to switch Ask/Auto, run Setup & Doctor, copy the MCP config or approve project tools.
- **Agent MCP auto-setup & Doctor in Project → Tools.** **Project → Tools → AnvilMcp: setup agents & doctor…** registers or updates the `godot` stdio MCP entry in Claude Code, Google Antigravity, Cursor, OpenCode and Codex (preserving sibling servers and refusing to overwrite invalid JSON) and diagnoses the full connection chain.
- **`godot.batch` tool with upfront validation, `dry_run` and automatic rollback.** Agents can run multiple `godot.*` steps in sequence; if a step fails, prior undoable scene edits are reverted in reverse order. The stdio bridge also retries `readOnlyHint` calls once if the editor restarts mid-call and returns compact `initialize.instructions` even before the editor is open.
- **Provider/CLI separation and local API key vault in Settings → Agents.** **+ By API key…** now lets you choose both the provider and a compatible ACP CLI (including Google Antigravity `agy acp --app-data-dir antigravity-cli-api`, local `PATH` binaries before falling back to `npx`, and `opencode acp`), and stores keys in a per-user `0600` local vault outside the project (`secret:NAME` references, never committed to git or saved in `EditorSettings`) alongside `$VAR` environment references.

## [0.6.2] - 2026-12-10

### Added

- **Auto mode for external agents in AnvilMcp.** External MCP clients (Antigravity, Claude Code, Codex, etc.) can now be switched between **Ask** (default) and **Auto** on this machine via **Editor Settings → Anvil Mcp → External Mode**, **Project → Tools → AnvilMcp: toggle external agents Auto mode**, or the **Switch to Auto (allow edits & run)** button in the permission dialog. In **Auto**, scene/file edits, running the game, project settings and approved project tools run without prompting; restarting the editor and installing addons still ask.

## [0.6.1] - 2026-12-09

### Added

- **Add agents by API key preset in Settings → Agents.** **+ By API key…** prefills command, CLI arguments, optional model and environment variables (`$VARIABLE` only, never saved keys) for Google AI Studio (Gemini), Anthropic (Claude Code), OpenAI (Codex), OpenRouter (Claude Code / OpenCode) and DeepSeek (Claude Code).

## [0.6.0] - 2026-12-09

### Added

- **AnvilMcp works with the editor closed, and one MCP entry serves every project.** The stdio entry from **Project → Tools → AnvilMcp: copy the MCP config** now finds the editor of the project the agent runs in on its own, so you add it once, for your user. With no editor open, it starts one without a window that answers the tools that read or diagnose, and the other tools ask you to open the editor; when you open it, the tools move there. With several editors open, in one project or several, the tools use the newest editor of the agent's project, and the new `editors` tool lists them all and switches to another. An entry you copied before also gets this, once the editor updates the bridge.

### Fixed

- **AnvilMcp can approve the project's own tools.** Tools in `res://agent_tools/` only load on a machine where their code was approved, and until now only ForgeAgent could approve them. Now **Project → Tools → AnvilMcp: approve the project's tools…** shows their code and approves them, the editor says so when some are waiting, and an agent that asks for one is told to ask you.

## [0.5.1] - 2026-12-09

### Fixed

- Updating from 0.4.2 no longer shows an "Object was freed while a signal is being emitted" error right before the editor restarts.
- AnvilMcp introduces itself as `AnvilMcp` to MCP clients (it said "Godot Agent Harness").

## [0.5.0] - 2026-12-09

### Changed

- **The editor tools are now a plugin of their own: AnvilMcp.** The `godot.*` MCP server moved from the harness to `addons/anvil_mcp`, which works with any agent that speaks MCP: tell the agent to read `addons/anvil_mcp/CONNECT.md` and it can connect on its own, or copy the entry from **Project → Tools → AnvilMcp: copy the MCP config**. That entry keeps working after the editor restarts and has no secrets. Tools that change the project ask in an editor dialog. The harness works without AnvilMcp too, with the MCP servers you set up. Each release now has two zips, `godot-agent-harness-vX.Y.Z.zip` and `anvil-mcp-vX.Y.Z.zip`, and both bring `addons/forge_anvil_common`. **The agent plugin is now ForgeAgent, in `addons/forge_agent`.** **Updating from 0.4.2:** after **Update** restarts the editor, a dialog offers to download ForgeAgent, AnvilMcp and the shared library from the same release. It moves your project config, enables both plugins, removes `addons/godot_agent` and restarts again. From then on, **Update** updates the three folders together. If you install by hand over 0.4.2, delete `addons/godot_agent` first. Project tools that extend `res://addons/godot_agent/api/agent_tool.gd` are switched to the AnvilMcp path on their own and stay approved. The MCP port setting moves to `anvil/mcp/port` on its own, and the project's own tools keep working.

### Added

- A warning about the providers' terms in the **Switch account** menu, under **reserve accounts** in Settings and in the wiki: rotating subscription accounts to get past usage limits can get them limited or suspended; switch agents or use an API key instead.
- `godot.validate_scene`: checks the structure of one or more scenes without running them. It reports NodePaths that lead to no node, missing scripts and resources, siblings with the same name, scenes that instance each other in a cycle, and empty exports, and groups repeated findings.
- **Move an existing Google Antigravity profile to `agy acp`.** A profile that still runs the `antigravity-acp` downloaded from the ACP registry shows **Switch to agy acp** in Settings → Agents when the Antigravity CLI is installed: it keeps the profile's id, name, environment and account, and brings the orchestrator models and plan mode.

## [0.4.2] - 2026-12-03

### Added

- **Update agents from the ACP registry.** When the registry has a newer version of an agent you added, its card offers **Update to …**: it changes only the profile's command and keeps its environment, account and name. Settings → Agents shows the installed version of a downloaded agent next to its name.

### Changed

- **Supported agents: Claude Code and Google Antigravity.** The dock suggests these two, the ones tested with each release. Google Antigravity now runs through its CLI (`agy acp`), which brings the orchestrator models and plan mode and needs no 900 MB download; its quota comes from `agy usage`, without spending tokens. Codex is no longer suggested; it and any other agent can still be added from the ACP registry, unverified.
- **The quota shows what's left.** Rings, bars and texts say how much of each window remains («72 % left») and empty as you use it; with no quota left, the ring turns fully red. With Google Antigravity, the popup no longer repeats the model group already shown in the rings.

### Fixed

- Downloading an agent from the ACP registry no longer takes minutes when the editor isn't focused (it read one chunk per frame).
- With Google Antigravity through `agy acp`: the plan in Plan mode becomes the plan card, the addon's `godot.*` tools no longer ask for permission as "Other", and no notice claims the agent is answering something from outside the chat when the session opens.
- In a narrow dock, a new session no longer makes the bottom row of the composer wider than the dock (cutting off **Send**): the empty context meter kept the width of «100 %» without being counted.

## [0.4.1] - 2026-11-28

### Added

- **What a session costs.** When the agent reports cost (usually with an API key, not a subscription), the header shows the session's total next to the context, and a turn's footer says what that turn cost.
- **Which session changed what.** With several sessions on the same project, a turn's changes now tell apart the files another session wrote meanwhile: they show with that session's name, the footer counts them separately and **Undo turn** leaves them alone. **⋯ → View this session's changes** (and a button in the separate window's turn panel) shows everything the conversation changed since its first turn, in the same window as a turn's changes.
- **Changes and cost per account in the separate window.** The sidebar's **Accounts** card also lists the accounts of open sessions, with what they cost together when the agent reports it, and **Changes** shows what those sessions changed together (read only).
- **Comment on a turn's changes.** In **View changes**, each change has **Comment**: write what to fix next to it, and **Send N comments to the agent** sends them together, each with its file, line and the changed line (queued if the agent is in a turn).
- **Mention git and terminals.** `@changes` attaches the project's uncommitted diff, `@commit:<sha>` a commit's message and diff (the `@` menu lists the last ones), and `@terminal:<id>` the output of one of the agent's terminals. Long texts are cut.
- **Plan quota before the first message.** A new session shows the quota last seen for that account, saying how long ago it was seen (windows that have reset since show 0 %). It only informs: it doesn't warn or pause One-shot until the agent reports the quota again.

### Fixed

- With Claude Code (claude-agent-acp 0.113 or later), the addon's own `godot.*` tools no longer ask for permission as "Other" in every mode: the adapter now titles them `godot: project_map`, and the harness recognizes them by the tool name it reports.
- The quota popup (hovering the ring next to the mode) has margins again: the text and bars no longer touch its edges.
- The "Working…" line above the composer is visible again while the agent works (it was laid out 1 px wide), now in orange and pulsing.

## [0.4.0] - 2026-11-27

### Added

- **The agent panel outside the editor (experimental).** **⋯ → Open in a separate window** opens the same sessions in a window of their own, with a project of its own so your game's autoloads don't run in it (opened by hand with `godot --path <your project> res://addons/godot_agent/standalone/main.tscn`, it warns about them), without the editor, listed in a sidebar with each one's agent, account, mode and state: several sessions at once, each with its own agent and account (two Claude Code and two Antigravity, for example), with the same permissions, turn snapshots and file locks between tabs. Add `-- --project=<folder>` to work on another folder. If the editor is open on the same project, new sessions in the window also get the editor's Godot tools, with its unsaved state: each call is approved in the window's tab, with its mode and permission card, and then goes to the editor with a token the editor leaves in a file only you can read (agents never see it). Without the editor, agents use their own file and shell tools, and build scenes and resources with headless Godot. A bar at the top shows the folder and whether an editor is open on it. A panel next to the chat lists the files the selected session's turn is changing, live, or those of its last turn, and the files other sessions have taken. The window also runs as its own executable, exported with a Godot export template. Agents downloaded from the ACP registry are shared with the editor; agent profiles are not.
- **Start from a GitHub issue.** **+ → New tab from a GitHub issue…** takes an issue URL or number, reads it with `gh` and opens a separate copy whose agent (same agent, account and mode as your tab, at least Build) starts working on it. The issue and its last comments go to the agent as untrusted data. When you close the tab you choose, as with any copy, whether to apply the changes or open a pull request.
- **Walk through a turn's changes.** **View changes** has **Walk through the changes** at the top: one change at a time, file by file, with **Keep** and **Reject**, the review findings on those lines and **Previous** / **Next**, instead of opening each file.
- **Keep fixing a pull request until it can be merged.** Closing a separate copy now also offers **Push, open a PR and keep fixing it** (with pull requests turned on in Settings). The tab stays open and checks the pull request with `gh` every 90 seconds: when a check fails, the branch has a conflict, or a new review or comment arrives, its agent gets it (GitHub's text as untrusted data) and fixes it, and when its turn ends the harness commits and pushes the fix. It never merges. It stops when the pull request is merged or closed, or when you close the tab, which keeps the branch.
- **See which tabs are waiting for you.** Each tab has a colored dot: amber (and **⚠**) while it waits for you, green while its agent works, blue when it finished a turn while you were in another tab, until you open it. With several tabs, a button next to them counts the ones waiting for you (**⚠ 2** for a permission or an answer, a blue dot and **1** for a finished turn), names them in its tooltip and takes you to the next one, permissions and answers first.
- **Try variants in parallel.** Ask the agent to try a few takes on something ("three versions of the jump") and it proposes them with `godot.propose_variants`. A window lists them: check 2 to 4, edit them or add your own, and each one opens in its own tab and separate copy of the project, with the same agent, account and mode (at least Build), and starts working at once. When a variant ends its turn, its changes are committed on its branch and the project's saved regressions judge it in a separate headless Godot, 3 runs each, from the project and not from the copy, so the agent can't change its own judge: the tab says how many pass, how many are flaky, the worst value of each budget and how many files changed. The tab that proposed them keeps one notice comparing them all, updated as each one is judged, with **Play V1** (opens that copy's game) and **Apply V1** (its changes go into the project, uncommitted, and its tab closes) for each variant that finished a turn. After **Restart and resume** the variants come back with their last result, and the comparison comes back too.
- **`--report` for the regressions command line.** `regression_cli.gd -- --report=results.json` writes the run as JSON: each regression's result, how many runs passed, the first failure's output and the worst value of each declared budget across the runs (`frame_ms_p95`, `draw_calls_max`…), so a script or a CI step can read it without parsing the printed lines.

### Changed

- **Plan, Build and Auto as buttons.** The mode is chosen with three buttons at the left of the composer, next to **+** instead of a dropdown; **More ▾** has the other modes (Ask, Review, One-shot and the project's modes), and shows the one in use when it's one of those. In a narrow dock it goes back to the dropdown.
- **A clearer first run.** The first-run guide shows its three steps (agent, account, first request), lets you pick one of the suggested agents (the recommended one is picked already) and adds it with a single **Add <agent>** button, with a note that the first time its program is downloaded.
- **The separate window follows its design.** It has a dark look of its own, **Godot Agent** and the project at the top with **Session history** and **Settings** at hand, the session's name above the chat, how many sessions are open and each one's mode in the sidebar, and **This turn** with a **live** badge, the file status in a badge, a lock on the files other sessions hold and **View all the changes of the turn** at the bottom. With no session, its text no longer says the agent works from the editor.
- **Open in a separate window at hand.** The dock's top row has its icon before **⋯**.
- **Settings opens fast and has the new look.** Opening Settings took over half a second (the permission matrix used symbols the font doesn't have, and each cell looked for another font); now it's instant. Each block sits in a card under its title, switches replace checkboxes, the permission matrix shows a colored dot per decision and highlights only the cells you changed from the default, and the footer says which sections have unsaved changes next to an accent **Save**.
- **The separate window has the Godot Agent logo** as its window icon instead of Godot's, and looks closer to its design: lines between the columns, the project in a box, section titles in small caps, each session's mode as a badge, accounts in a card, and the composer in a single box.
- **The permission card and the turn summary, redesigned.** The permission card says what the agent wants to do (the group, like **Edit scenes**) with the tool next to it, shows short details in full in a monospaced box, and gives **Deny** and the other options a border. The end-of-turn summary is a card with **View changes** and **Undo turn** as buttons.
- **Search Settings.** A field at the top of Settings shows only the settings that match and the sections where they are.
- **More of the separate window's design.** A dashed **New session** button, how long each session has been in its state (**Working · 2 min**, **Ready · 5 min ago**), a short line next to the mode buttons with what the chosen mode does, **Context 38 % · turn 4** above the chat, and **▾** on the project to open another folder in a new window.
- **The separate window ships its fonts.** Inter and JetBrains Mono come with the addon (SIL Open Font License, the license next to each font in `ui/fonts`), so the window looks the same whether or not they're installed. The dock in the editor keeps the editor's fonts.
- **Undo turn only touches the turn's files.** It used to put the whole project back to before the turn, which with several tabs on the same folder also undid what the other tabs did afterwards. Now it reverts the files the turn changed, and the confirmation names those that changed again after the turn.

## [0.3.0] - 2026-11-24

### Added

- **Import 3D models without the shell.** A new `import_model` tool brings a `.glb`, or a `.gltf` with its `.bin` and textures next to it (a Blender export, for example), into the project. It checks the file before copying anything: glTF 2.0, at most 16 MB, no files outside the model's folder, no `data:` URIs, no required extensions, and a bounded number of nodes, meshes, materials, animations and images. Then it waits for the editor to import the model and tells the agent its meshes, materials, animation names and bounding box, with any import errors. Replacing a model already in the project needs `replace` and asks you first, naming the scenes that use it; it keeps the uid, so those scenes get the new version. `.fbx` is not supported yet.
- **Place what you instance.** `instantiate_scene` takes `position`, `rotation_degrees` and `scale`, applied in the same undo step, and its description now says it also instances imported 3D models (`.glb`, `.gltf`, `.blend`, `.obj`). A model that is still importing, or a file outside the project, gets an error that says what to do.
- **See a model before placing it.** A new `preview_model` tool renders a 3D model of the project on its own, off screen with a neutral background and light, from 1 to 8 angles around it, and the views come to the chat as images with the model's size. `import_model` now suggests it after importing. Scenes with scripts are refused, so no tool code runs.
- **Turn the model around in the chat.** A `preview_model` result is now a 3D card: drag to orbit, Shift+drag to pan, the wheel to zoom, and Frame, Reset and Enlarge buttons. To keep long sessions light, at most three cards hold a loaded model, a card only redraws while it's on screen, and resumed sessions show the first view with a **View in 3D** button.
- **From Blender to the scene, step by step.** The wiki's Editor tools page has a recipe: export a GLB from Blender (glTF Binary, +Y up, modifiers applied) to a temporary folder, then `import_model`, `preview_model` and `instantiate_scene` with a position. The test suite runs it end to end without Blender, with a small model and five broken ones that must be refused.

## [0.2.3] - 2026-11-23

### Added

- **The agent waits in the editor, not in the shell.** A new `editor_wait` tool returns as soon as a project file is written (a bake or a generate that a tool button started), the Output panel prints a given text, or the editor finishes scanning and importing, up to 300 seconds. `press_tool_button` now says when it was pressed, to wait for work that finishes in the background. Before, agents polled with `until [ "$(stat …)" -gt … ]; do sleep 5; done`.
- **The editor first, for any agent.** The editor's MCP server now tells every client (not only the dock's agents) which `godot.*` tool to use instead of each shell habit: `find_in_files` for grep, `find_symbols`/`find_references`/`read_function` for code, `list_files` for ls and find, `scene_tree`/`get_node` for reading `.tscn` text, `get_output` for filtering logs, `run_tests` for headless test runs, `editor_wait` for sleep loops, and the file tools for mv, cp and rm.
- **See what Claude Code got from outside the chat.** When another Claude Code session sends a message, or a background task finishes, Claude Code answers in a turn nobody started from the dock, and the adapter doesn't forward what started it. The dock now reads it from the end of Claude Code's transcript (in the account folder of the tab's profile) and shows it before the answer: "✉ From opus-0" with the message, or "⚑ Background task finished" with its summary, folded when long. It is saved in the session history, so resuming shows it too. Other agents, or a transcript that can't be found, still get the notice.

### Changed

- **A tidier ⋯ menu.** The dock's **⋯** menu now has two titled parts, **This session** (export, restart and resume, Remote Control, sign out) and **Harness** (Settings, Extensions, the tools list, the diagnostic report), and a new **Check for updates** that runs the same check as Settings.
- **The empty dock explains what to do.** With an agent and no session, the dock says what the agent does from the editor, which mode is selected and what it allows, and that you start by writing in the composer or with the button.

## [0.2.2] - 2026-11-23

### Added

- **The agent sees what the Inspector shows.** `editor_state` now says what is open in the Inspector: a node of the scene, a resource file, or a sub-resource (a mesh's material, a StyleBox inside a theme) with the node or resource and the property it comes from. "Change this one I'm looking at" now works.
- **Dependencies of a file.** A new `dependencies` tool lists what a file uses (`forward`) or which files use it (`reverse`), 1 to 3 levels deep: by `res://` path, by uid, and by a script's relative `preload`/`load`/`extends` paths. Agents no longer `grep` the project before changing or deleting a file.
- **Loop warning for every editor tool.** When the agent makes the same `godot.*` call, or the same cycle of up to three calls, three times in a row in one turn and gets the same result every time, the tool result tells it to change approach. Each tab counts on its own and starts over every turn; nonces, the game clock and new-error notes don't count as progress. In One-shot it counts as a loop: the first asks the agent for another approach, the same one again pauses the run. Playtests keep their own check, which now shares the same detector.
- **Read one function.** A new `read_function` tool returns one GDScript function with its line numbers, its `##` comments and annotations: by name (`Inner.jump` for an inner class) or by a line inside it, such as a frame of `game_stack`, in a `res://` script or a `class_name`. If the script has unsaved changes in the Script Editor it reads those. The agent no longer needs to read the whole file or use `sed` in the shell to look at one function.
- **Diagnostic report for bug reports.** **Copy diagnostic report…**, in the dock's ⋯ menu and on the Agent Log's toolbar, shows a short JSON report and copies it to paste in an issue: addon and Godot versions, operating system, the agent adapter and its version, where the connection with the agent was, why the session or the last turn failed (didn't start, no answer to initialize, process exited, plan limit, sign-in…), whether the agent connected to the editor's MCP server and how many of its tool calls failed, and the One-shot phase. Every value comes from a fixed list, so it carries no paths, file names, conversation text, email or account. The bug report template has a field for it.
- **Find declarations and references.** `find_symbols` finds where a `class_name`, function, signal, variable, constant or enum is declared, and `find_references` where a name is used: calls, `.emit`, `.connect` and member access in GDScript (not in comments), strings that are exactly the name (`connect("hit")`), and saved signal connections and animation method tracks in scenes. Both see the Script Editor's unsaved text and leave out `res://addons/` unless asked.

### Changed

- **Shell commands that only read files no longer ask you.** A command like `cd assets && ls -la | head`, `cat`, `grep`, `find` or `sed -n` that would have shown a permission card is rejected on its own: the chat shows "Not asked: … only reads files", and the agent is told to use its own file tools or `godot.list_files` and `godot.find_in_files`, which need no permission. When the shell is allowed, these commands run as before.
- **`list_files` gives image sizes.** Each PNG, JPEG and WebP file comes with its width and height, read from the file header, so the agent doesn't write Python scripts for that. The system prompt also tells the agent not to inspect files with scripts.
- **Settings, by topic.** The sections are now General (interface, language, notifications and updates), Agents, Permissions, After each turn, One-shot (with the plan quota), Code completion and Advanced. Checking for updates was under Interface, and most options (the checks after each turn, snapshots, plan criteria, the run-error notice, notifications) were hidden under MCP servers → Advanced. Each block says whether it belongs to **this project** (shared through git) or to **you, in every project**. The folders outside the project moved to Permissions, and the export filter to Advanced.
- **Extensions is the one place for what you add.** The MCP servers of other programs are edited in Extensions → MCP servers, below the servers the agent has, with **Save servers**; Settings no longer has its own MCP servers section. The folders of recipes, project modes and project tools are changed with **Change folder…** in their Extensions tabs.

### Fixed

- **`delete_file` missed relative paths.** It refused to delete a file named by `res://` path or uid, but deleted one that a script loaded with a relative path (`preload("bullet.tscn")`), breaking that script.
- **↑ in a long message moves the cursor.** In the composer, ↑ recalled the previous prompt as soon as the cursor was on the first line, even when that line wrapped into several rows. Now it moves up through the rows first and only recalls the previous prompt from the top row; ↓ works the same way from the bottom row.

## [0.2.1] - 2026-11-23

### Added

- **Messages go into the running turn.** With Claude Code, what you send while the agent works goes into the turn it is working on, without stopping it, as in the Claude Code extensions: the agent reads it at its next step, and it shows in the chat right away. Agents without it (and `/` commands and plan requests) still use the queue. A message written just as a turn starts waits until the turn reaches the agent and goes into it.
- **Find in Files for the agent.** A new `find_in_files` tool searches the text of the project's files like the editor's Find in Files: the files the editor knows, with Godot's text extensions (`.gd`, `.tscn`, `.tres`, `.gdshader`…; the editor's own search skips scenes by default) plus the ones the project adds, as text or a regular expression, in a folder or only some extensions. Agents without their own search tool no longer need `grep` in the shell.

### Fixed

- **The "Working…" line could stay hidden** above the composer while the agent worked, when the session changed state while the dock was out of the editor's tree (for example, a session resumed as the editor opened).

### Changed

- **Clearer queue buttons.** Each queued message now has **Send**, **Edit** and **Remove** instead of ➤ ✎ ✕, and **Send** also works while the agent is working: it goes into its turn, or stops the turn first with an agent that can't take it. Before, it was disabled until the turn ended.
- **The agent inspects scenes with the editor tools.** The system prompt now tells the agent to look at a scene with `godot.scene_tree` and `godot.get_node` (or to Read the `.tscn`), and not with `sed`, `grep` or `head` in the shell, which asked for permission in Build.

## [0.2.0] - 2026-11-23

### Added

- **Plan mode.** The mode selector has **Plan**, after Ask, like the Plan mode of the Claude Code extensions. In Plan every message is a request for a plan: the agent reads the project and presents a plan card before editing anything, and **Approve and build** switches to Build. It has Ask's permissions (the matrix column is shared) and its own remembered model, so you can plan with one model and build with another. The **Plan** button and `/plan` now switch to Plan instead of Ask. Commands starting with `/` still go as commands.

- **The agent can press inspector buttons.** A new `press_tool_button` tool presses a button that a `@tool` script added with `@export_tool_button` (a bake, a generate, a rebuild), by its property name or its text, as if you clicked it; `get_node` lists a node's buttons. A button that awaits returns when it finishes, and what it prints is in `get_output`. It follows the **Edit scenes** permission.
- **The agent can read the editor's Output.** A new `get_output` tool returns what the editor printed (editor scripts, `@tool` scripts and plugins: the progress of a bake, an import) since a mark, like `get_errors`, with the last `lines` and a `contains` filter. Before, `get_errors` only had errors and warnings, so an agent couldn't follow what a tool of the project printed.

### Changed

- **Build edits without asking.** Build now edits scenes, scripts and project settings and runs the game without a permission card, like *Edit automatically* in the Claude Code extensions; shell commands, Asset Store installs and project tools still ask. Before, every edit asked, and a card nobody answered in time stopped the agent halfway. Restarting the editor (`restart_editor`) always asks, in every mode that can act, Auto included; it isn't in the matrix and **Always allow in this session** isn't offered. Opening a scene (`open_scene`) no longer asks in any mode: it only opens an editor tab. To get the old behavior, set those rows back to **Ask** in Settings → Permissions by mode.

## [0.1.32] - 2026-11-19

### Fixed

- **Updating the addon reopens your agent tabs.** After **Update and restart**, the editor came back with an empty dock and you had to reopen each conversation from the history. Now the tabs reopen with their sessions, names and modes, as with **Restart and resume** in the ⋯ menu; a running One-shot comes back paused. This works from the update after this one, since the version you update from is the one that saves the tabs.

## [0.1.31] - 2026-11-19

### Added

- **A logo.** Godot Agent Harness now has its own icon: a chat bubble with a prompt. It shows on the **Agent** dock tab, the plugin's main screen button and at the top of the wiki, instead of Godot's generic script icon. The README opens with a banner with the logo and the name, in English and Spanish.
- **The agent runs the project's tests with `godot.run_tests`.** Before, it launched Godot from the shell to run them, so it asked for permission, built the test filter by hand and read the whole output. The new tool runs them in a separate headless process with the editor's own binary, without the shell, and returns how many passed and each failure with its `file:line` and message. Click a failure in the chat to open it in the Script Editor. It works with GUT and gdUnit4 out of the box. For your own test runner, tick **godot.run_tests** on its project check (Settings → MCP servers → Advanced → **Project checks after each turn**). The check doesn't have to run after each turn, and `{paths}`, `{files}` or `{test}` in its command let the agent run only some tests.

## [0.1.30] - 2026-11-18

### Fixed

- **Auto mode judges the commands inside loops, `if` blocks and `xargs`.** A command like `for f in *.gd; do grep foo $f; done` was split into «for…», «do grep…» and «done», so Auto asked once per piece and **Always allow** offered rules like `do *` or `done`. Worse, with `do *` on the allowlist, `do rm …` inside a loop ran without asking, and `xargs *` did the same for `… | xargs rm`. Now Auto looks at the command that actually runs (`grep`, `rm`) inside `for`, `while`, `if`, subshells, `{ }` and wrappers like `xargs`, `env` or `timeout`, never suggests a shell keyword as a rule, and always asks for `case` and function definitions. Rules like `do *` or `xargs *` that are already on your list no longer let anything through; you can remove them in **Settings → Permissions**.
- **See the subagents that keep working after the turn.** Background subagents keep working after the agent's turn ends, but the dock only counted them while the turn was running, so once it said **Ready** there was no way to tell they were there or what they were doing. They also kept asking for permissions. Now a **⧉ N subagents** button next to the status line shows them in every state and says how many are waiting for you. Click it to list each one with what it's doing, and pick one to scroll the chat to it with its tools open. Their permission cards now start with the subagent's name (**Subagent «Explore the map» · …**). Before, the name came after the command, so a long command cut it off.
- **Fewer permission cards for searching the project.** The agent's instructions said to use the shell to read, so the agent often searched with commands like `cd <project> && f=$(grep -rl "class_name Projectile" .); cat $f`, and the `$(…)` made it ask for permission each time. Now the instructions tell it to use its own Read, Grep and Glob tools, which never ask, and `godot.project_map` to find where a `class_name` is defined. They also tell it the shell already starts in the project folder, so it doesn't need to `cd` into it.
- **Review findings fold in every mode.** When the agent reviewed code outside **Review** mode, for example in Auto with subagents, it ended its answer with the findings as a long JSON block, and the chat showed all of it. Now any answer with a findings block is handled as in **Review**: the block folds into **▸ N findings**, and the findings go to the Review panel and the Script Editor. Outside **Review**, an empty block doesn't clear the current review.

## [0.1.29] - 2026-11-18

### Fixed

- **A playtest game closes when the editor dies.** If the editor crashed or was killed while the agent's game was running, the game kept running on its own: on Windows it stayed open, using CPU and memory, until you closed it by hand. Now the games the agent launches, extra instances included, close within a second or two of the editor going away.

## [0.1.28] - 2026-11-17

### Added

- **Choose the One-shot's agent, account and model in its form.** The form used to say only which agent the run would use: the one in the active dock tab. It now has **Agent**, **Account** and **Model** selectors, which start with the active tab's agent and account and follow it until you change one. The run's tab opens its session with what you picked, and a run resumed after restarting the editor comes back with the same agent and account. Before a session is open the agent hasn't listed its models, so **Model** offers the one remembered for One-shot and the ones you already used with that agent, or the agent's full list if a tab has a session open with it. The model you pick is remembered for One-shot, as if you picked it in the composer.
- **Other agents for the One-shot's spec and QA.** Turn on **Other agents for the spec and QA** in the form to give each of those stages its own agent, account or model, to spread a run across subscriptions or have a different model check the builder's work. Another agent for the spec only writes the spec, and the builder starts a new session from it (after you approve it, if **Review the spec** is on). Another agent or account for QA runs each QA round in its own process, and the builder's session is resumed afterwards. Off, the whole run uses one agent as before. The form remembers the last assignment for the next run.
- **Scope Compass board built in.** If the project has the Scope Compass plugin enabled and its board (`compass/`), the agent gets the `scompass` MCP server without installing it in Claude Code, and the context tells it the board is how the project is organized: read `compass/AGENTS.md`, and when you name a task or milestone (`m5-02`), read it first and keep its steps, notes and status up to date. `@` in the composer lists the board's tasks, milestones and documents. One-shot can start **From the board…**: a task or milestone becomes the goal, and the agent keeps it up to date during the run (plan as its steps, the spec linked, test and notes and review at the end). The task's `agent:<name>` tag or its assignee picks the run's agent. Reading the board never asks; writing to it (moving tasks, checking steps, notes) asks in Ask and Review and is allowed from Build on, and the permission matrix has a row for it. scompass is taken from the install Scope Compass records, the plugin's path setting or the PATH, never from a folder inside the project. A server of your own named `scompass` takes its place.
- **Switch to another account or agent when the quota runs out.** **Switch account** in the One-shot screen now lists the accounts and agents you set up, with the one in use marked and the last quota seen for each one (**62 % used**, **exhausted, resets in 2 h**). Another account of the same agent restarts the agent and resumes the same session; for Claude Code, the harness first copies the session to that account's folder, so the agent keeps its context. Another agent asks first and continues the run in a new session with the plan summary, since it can't load the conversation. Outside a One-shot, the dock shows the same button next to the quota ring when you hit the limit.
- **Reserve accounts for the One-shot.** With **Settings → Plan quota → When an account runs out, continue the One-shot with the next account of the same agent** on, a run that reaches the pause threshold or the plan limit doesn't pause: it continues with the next account of the same agent and resumes the same session, skipping accounts that are still exhausted. It only pauses when none is left, and the activity says which account took each stretch. Off by default.

### Fixed

- **The status chips next to the dock state say what they mean.** The game's chip said «Game · running · 1503 s» and the One-shot's was cut off right before the part that mattered. Now they read «▶ Game running · 25 min» and «⏸ One-shot paused · resumes in 1 h 12 min» (or «out of quota» when there is no resume time), with ages as minutes and hours. Only the chips that do something look like a pill: the One-shot's opens the One-shot screen, and the game's opens the Debugger when the game is stopped in it. The others are plain text, and the full state is still in the tooltip.
- **The game no longer hangs if the editor dies while a `godot.game_script` runs.** The game registered a Logger to collect the script's errors. If the editor died while the game had ever had that Logger, the game hung on its way out instead of closing, and was left running. The game no longer uses a Logger when the editor is attached. When the game stops on one of the script's errors, compile errors included, the editor sends it the error before continuing. The agent sees the same "Script error at line N" lines as before.
- **Resuming a long session reads only its end.** The dock used to read and rebuild the whole history before you could type, in a single frame of almost a second for a 20,000-event session. Now it reads the last 3,000 events, from a point where no tool call is left half-done, and **Show earlier messages** reads the previous part from the history file when you reach the top. At the end of a turn, the dock lets go of hidden messages beyond a margin, so the editor's memory no longer grows with the length of the session. **Export session…** still writes the whole conversation.
- **Long sessions take much less memory in the dock.** Every tool call kept its collapsed output already laid out, which cost about 340 KB per output: resuming a session with 8,000 events added about 430 MB to the editor, and one with 20,000 more than 1.3 GB. The output is now laid out when you open it, and a call only builds the subagent rows if it is a subagent. The same sessions now add about 145 MB and 310 MB.

## [0.1.27] - 2026-11-13

### Added

- **Restart and resume.** The agent can restart the editor in any project with `godot.restart_editor`, for example after enabling a plugin or changing a setting that only applies after a restart. Before, only projects with a GDExtension had it. The agent has to give a reason, and the permission card shows it. The card also warns when another tab is in the middle of a turn, since the restart cuts that turn short. A running One-shot pauses, and **Resume One-shot** continues it. After the restart, every tab that had a session comes back with its session, mode and name, separate copies included. The tab that asked continues with the reason, and the others come back without a message. You can do the same from **⋯ → Restart and resume**.
- **Per-model weekly limits in the quota panel.** If your plan has a weekly limit for a single model (Fable), the panel shows it as **Week · Fable**, next to the 5-hour window and the general week. When you're using that model, the inner ring shows the fuller of the two weeks. With another model it's shown in grey as **(another model)**. Plans without it look the same as before.

### Fixed

- **Tooltips in the composer bar** could still close right away with some editor themes (seen on Godot 4.8-beta3): the context percentage kept changing width. It now keeps the width of "100 %" measured with the editor's style, and the machine chips next to the state keep the width of their longest age, so nothing moves under the mouse while the agent works.
- **Shell commands that work in `/tmp` are no longer rejected as writes to the project.** The guard that stops shell writes skipping the editor read every relative path as a project path and ignored `cd`, so `cd /tmp && … > file` was rejected without a card. Relative paths now count from the last `cd` or `pushd` in the command (a `cd` inside `( … )`, `$( … )` or before a `|` doesn't count after it; `cd $DIR`, `cd ~` and `cd -` leave the paths after them unchecked), for redirections, `tee`, `sed -i`, `mv`, `cp` and `rm` alike. Commands the agent runs through the editor's terminal start from their own folder, and Antigravity's commands from the folder it reports.
- **Rejections without a card now tell the agent why.** The agent only heard that the user refused the tool, so it retried blindly. When the harness rejects a call on its own (a write that skips the editor, Godot without `--headless`, a file another session is editing, the project mode's files, a mode that denies the tool, the subagent limit), the agent gets the reason and what to use instead, like with **Deny with reason…**. In a One-shot run, the reason (and the one from **Deny with reason…**) waits for the turn to end, like your guidance, instead of cutting the turn, which the run reads as a stop.
- **The plan quota warning and One-shot pause counted Fable's weekly limit even when you used another model.** With Fable's week at 95 % and Opus selected, the run paused. Now the thresholds only count the windows that limit the model in use: Fable's week counts with Fable, and the general week with every model.
- **A double click from the agent didn't reach the game's UI as one.** `godot.game_input` had no way to send a double click: two click steps arrive as two separate clicks, so a Control that checks `double_click` in `_gui_input` (a list row that opens on double click, say) never reacted. A click step now takes `double: true`, which sends a click and then a second press marked as a double click. The `double_click` action of `godot.game_ui_act` also sends the first click before the marked press, the way the system sends it, instead of a single marked press.
- **Export warned that a preset doesn't exclude the addon when its exclude filter already did**, with a broader pattern such as `addons/*`. The check compared the text against `addons/godot_agent/*` instead of evaluating the pattern. It now evaluates each pattern the way Godot does, so `addons/*`, `addons/**`, `res://addons/*` or `*/godot_agent/*` count. **Add to the presets** no longer adds a redundant filter either. The same applies to the project tools folder.
- **An error in the harness's own playtest code no longer leaves the game stopped in the debugger.** The playtest detector that reads the HUD could fail on a control without a viewport (`get_visible_rect` on a null value in `game_ui.gd`); with the editor's debugger attached, every such error paused the game, and after a `game_script` the pause stayed: `capture_game_frame` and the `game_*` tools got no frames until the scene was restarted. The UI reading now skips controls without a viewport; a break whose error is in the addon's code is continued on its own and listed among the errors the game went past, marked as the harness's; and a detector that hits an error in the harness's code turns itself off for the rest of the run instead of pausing the game every frame.
- **The composer row widened the dock** instead of compacting. A project mode with a long name, such as «Level design (Build)», could make the dock a few pixels wider than you left it, with **Send** still spelled out. The row underestimated the width of the **Send** button by 6 px, so in that margin it thought it fit. And when you moved the divider quickly, a needed compaction was skipped and nothing checked again. Both are fixed. When even the shortest row doesn't fit (a long mode name on a narrow dock with a larger editor scale), the mode pill is shortened with «…» too, and its tooltip shows the whole name.

## [0.1.26] - 2026-11-12

### Changed

- New screenshots in the README and the wiki: the project modes in the mode selector, the mode switch card, a plan with playable criteria before and after they're verified, and the ✓/✗ marks of the last turn in the Script Editor. The dock overview shows the session tabs. All of them come from `tests/docs_shots.sh` with the demo project.

### Fixed

- **The mode switch card** (`godot.request_mode`) showed **Allow once** and **Deny** instead of **Switch to …** and **Stay in …**, and folded the **More permissions** warning under **Show all**. It now shows its own buttons and the whole text, and the result says what you chose. With **Deny with reason…**, the agent gets your reason.

## [0.1.25] - 2026-11-12

### Added

- **The agent asks to switch modes**: with the new `godot.request_mode`, the agent proposes moving its session to another mode, fixed or one of the [project modes](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Modes-and-permissions.md#the-agent-asks-to-switch-modes), with a one-line reason. You decide on a card that shows in every mode, Auto included, with no "always"; it warns when the target can do more without asking (Ask → Build, a mode that limits files → one that doesn't). On **Switch**, the agent gets the new mode's rules in the same turn. Denied in One-shot. The system prompt lists the modes with their "when to use" line.

### Changed

- **The main session's tab shows that it stays**: with more than one tab, the first one (which has no close button) shows a pin, and its tooltip says why: Review marks and Remote Control use it. To start over, use **+ → New session**.
- Tested on Godot 4.8-beta3 (was 4.8-beta2), besides 4.7.2 and Godot .NET 4.7.2. 4.8-beta3 still prints the `list.h` error when saving with preview.

### Fixed

- **Tooltips in the composer bar and the dock header no longer close right after opening** while the agent works. Context, plan list, mode, model, Send/Stop, the plan quota, the agent chip and the machine chips all stay open. The context percentage no longer changes width with every update, so the bar stays still under the mouse. Tooltips whose text keeps updating (context, the age of each state) show what they had when you hovered; hover again for the latest.

## [0.1.24] - 2026-11-12

### Added

- **Project modes**: a mode with its own name ("Level design", "Shaders") on top of Ask, Review, Build or Auto, saved as a `.json` in `res://agent_modes/` and shared through git. It lists the files the agent may write (`"editable": ["res://levels/**"]`): any other write is rejected without a card, from the agent's own tools, `fs/write_text_file` or the `godot.*` tools, and shell commands, project tools and other MCP servers always ask, even with base Auto. Its instructions go to the agent's system prompt. It never allows more than its base mode. The composer's mode selector lists them under **Project modes**, as **Level design (Build)**. The folder is in Settings → MCP servers → Advanced and is left out of exports. The model you pick in a project mode is remembered for it, like the fixed modes. **Extensions → Modes** lists and checks them, with three templates. In One-shot, **Builder's project mode** applies one to the builder: what it would make ask is denied instead (a line under the selector says so) and the report lists each denial; verifying the game keeps working. See [Modes and permissions](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Modes-and-permissions.md#project-modes).

### Changed

- **Plans built by an agent that doesn't send its task list** (Antigravity): the plan card now says **Progress not tracked** when the build turn ends without one. Before, it looked as if nothing had been done. The dock doesn't guess progress from the files the agent edited, since several tasks often touch the same file.

## [0.1.23] - 2026-11-12

### Added

- **Ctrl+Enter** in the composer sends and follows the agent: the editor jumps to what it edits during that request, and following turns off by itself when that turn and anything queued after it end. Touching the crosshair keeps your choice; if following was already on, it stays on. **Shift+Enter** still adds a line (Ctrl+Enter no longer does). See [Getting started](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Getting-started.md#3-the-dock).
- **Keep or reject a turn's changes from the Script Editor**: a script the agent's last turn changed shows each change in the gutter, with a bar on its lines and **✓** / **✗** on the first one. **✓** keeps it, **✗** rejects just that change (the same as **Reject** in **View changes**: changes whose lines were edited afterwards, files with unsaved changes and files another session is editing are left alone), and **✗** again puts it back. The status bar under the code counts what is left and says why a change couldn't be rejected. See [Modes and permissions](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Modes-and-permissions.md#changes-of-each-turn).
- **Verify a plan's acceptance criteria by playing**: when you approve a plan with criteria like "WHEN the player touches an enemy, THE GAME SHALL take one life away", after the build an agent plays the game once per criterion, in Review and without changing the project. Failed criteria go back to the agent with what the playtest saw, and only those are played again after the fix (up to two times). A criterion that couldn't be checked is marked ⊘ and isn't retried. The plan card has a **Verify the criteria by playing (N)** checkbox, on by default, that says each criterion is one playtest, and then shows each criterion's state. A final notice sums it up (**4 ✓ · 1 ✗ · 1 ⊘**), and the saved plan gets a `## Verification` section. Up to 6 criteria per plan; the limit and the default are in Settings → MCP servers → Advanced, and **Verify the rest** plays the criteria past the limit. See [Modes and permissions](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Modes-and-permissions.md#verifying-the-criteria-by-playing).
- **Rules by file**, with any agent: a rule in `.agents/rules` (`trigger: glob`), `.claude/rules` (`paths:`) or `.cursor/rules` (`globs:`) now reaches the agent when a turn touches a file that matches it: at the end of a `godot.*` tool's result in the same turn, or with your next message. Each rule goes once per session, as a project instruction like `CLAUDE.md`, and the chat shows **rules: …** under your message. Rules the active agent already loads on its own (Claude Code's `.claude/rules`, Antigravity's `.agents/rules`) aren't sent again, so Codex, Copilot, OpenCode and the rest get them too. The **Instructions** tab of Extensions shows each rule's patterns and who applies it, starts new rules in each format, and **Test** says which rules apply to a path. Turn it off in Settings → MCP servers → Advanced. See [Modes and permissions](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Modes-and-permissions.md#rules-by-file).
- **Several game instances at once** for multiplayer and parallel tests: `run_scene` with `instances` starts up to 4 instances of the scene, each with its own arguments (for example a server and its clients), optionally headless, with its own simulated device and inputs, its own window and its own `user://` folder. The game tools take `instance`, and the new `game_instance` lists them, adds a player while the game runs or drops one. Stopping the game stops them all; the temporary playtest autoload still never stays in `project.godot`. See [Editor tools](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Editor-tools.md).
- **Bake and export from the agent**: the new `bake` tool rebuilds the navigation of NavigationRegion2D/3D nodes after the level changes (one undo step), and bakes LightmapGI and OccluderInstance3D nodes with the editor's own Bake button (the scene must be saved; lightmaps need Forward+ or Mobile). `export_project` exports with one of your export presets in a separate headless Godot and reports errors, time and size; the build goes to a folder outside the project unless you ask for the preset's own path, `pack` checks that the project exports without needing templates, and a missing template gives a clear message. `export_presets.cfg` is never changed. See [Editor tools](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Editor-tools.md).

### Changed

- **Measure regressions** now puts each scene sabotage in place before the scene starts: the scene is instantiated with its `.tscn` values and connections, the sabotage goes on that copy, and only then does it enter the game. A value the game only reads in `_ready`, like a starting health, is now broken too, as if the `.tscn` had the change. Nothing is saved: the `.tscn` and the loaded scene stay as they were. Connections made by code are still not sabotaged.

### Fixed

- **Antigravity**: the plugin's own tools (`godot.run_scene`, `godot.add_node`…) no longer ask for a second permission. Antigravity names them `godot_run_scene`, and the dock didn't recognize them as its own: each one showed an extra card under Other, and a playtest stopped until someone answered it. They also show as `godot.run_scene` in the chat now, and tools from other MCP servers fall in their server's permission group, as with Claude Code.
- **Antigravity**: an edit you allowed no longer shows as failed when you deny the next one in the same turn. Antigravity then reports the edit it already applied as failed too ("denied by pre-tool hook"), even though the file was written. Now an edit whose file the dock already wrote stays completed, with a note that says what the agent reported.

## [0.1.22] - 2026-11-12

### Added

- `capture_game_frame` can show the running game from somewhere else without moving the player's camera: from one of the game's cameras (`camera`), from a point looking at another (`look_from`, `look_at`), or from up to 8 angles around a point (`angles`). The views are rendered off screen and show the world without the game's UI layers.
- **Second opinion**: another agent, read only and without the conversation, reviews a turn's changes, a plan or your question. Pick it in **Settings → Agents → Second opinion** and ask from the footer of a turn that changed files, **Second opinion…** in the plan card, `/second-opinion [question]`, or let the agent call `godot.ask_second_opinion` (the new **Second opinion** permission: Ask, denied in One-shot). It runs in its own session without a tab; reading and diagnostics are allowed and everything else is denied in every mode. A chip shows it working, the answer comes as a folded notice with its tokens, and it reaches the tab's agent only with **Send to the agent**, always inside an untrusted envelope, never as instructions. See [Modes and permissions](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Modes-and-permissions.md#second-opinion).
- **Recipes**: save a request you repeat (a new enemy from a base scene, an options screen, porting a script to C#) as a `.json` in `res://agent_recipes/`, with typed parameters and checks the result must pass. `/recipe <name>` or **+ → Recipe…** opens a form generated from its parameters (text, choices, numbers, yes/no, files with a picker, nodes of the open scene, input actions); **Use** puts the request in the composer, in the recipe's mode, without sending it. After each turn the recipe's checks run (playtest regressions, a command, or a **playtest** where an agent plays to check a goal and passes on a pass verdict) and failures go back to the agent up to the recipe's retry limit. **Plan first** sends it as `/plan`, and the checks start with **Approve and build**. A check's command only runs on a machine where it was approved, so a recipe from someone else's repository runs nothing on its own. The **Recipes** tab of Extensions lists them with their problems, edits the `.json` with live validation and creates new ones from three templates. The folder is in Settings → MCP servers → Advanced and is left out of exports. See [Modes and permissions](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Modes-and-permissions.md#recipes).
- `capture_game_frame` and `capture_editor_viewport` can show the running game or the open scene from somewhere else without moving the player's camera or your view: from one of the game's cameras (`camera`), from a point looking at another (`look_from`, `look_at`), or from up to 8 angles around a point (`angles`). The views are rendered off screen and show the world without the game's UI layers.
- Saved playtest regressions can check the game **on every physics frame** and **measure its performance**: `game.invariant(name, check)` fails the regression at the first frame where the check breaks, with the frame and the value, and `game.budget(metric, limit)` covers `frame_ms_p95`, `physics_ms_p95`, `draw_calls_max`, `nodes_max` and `orphans_end`. A budget without a limit is compared with the baseline the first passing run recorded: counts share one baseline, saved in the regression, and fail above it; times compare with the machine's own baseline, kept in the project's user folder outside the repository, and only warn (for example "frame_ms_p95 2.1× this machine's baseline"). **Measure regressions** says how many mutants the invariants and budgets caught.
- **A model for each mode**: the model you pick in the composer is remembered for the tab's mode, per agent profile, and switching back to that mode picks it again. Plan in Ask with one model and build with another; **Approve and build** switches to Build's model in the same turn. It's your setting, not the project's; **Settings → Agents** lists it with **Forget**. See [Modes and permissions](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Modes-and-permissions.md#a-model-for-each-mode).
- **Project tools**: a project can give the agent its own tools in GDScript. Each `res://agent_tools/<name>.gd` that extends the addon's `agent_tool.gd` (with a description, a JSON schema for its parameters and `_run(args, ctx)`) becomes `godot.<name>`, which the agent finds with `godot.methods` and calls with `godot.run`; an edited tool is used from the next call. A tool is code that runs inside the editor, so it only loads on a machine where its code was approved: a notice names the tools that aren't, with **Approve…** showing the code first, and any change (also by the agent) asks again. Each call asks for the new **Project tools** permission (Ask in Build, One-shot and Auto). The **Tools** tab of Extensions lists them, the folder is in Settings → MCP servers → Advanced, and the export leaves it out. See [Editor tools](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Editor-tools.md#project-tools).
- **Measure regressions** in the review panel checks whether your saved playtest regressions would catch a bug: it makes small changes to the game's scripts (a flipped comparison, a deleted line, a changed number), one at a time and only in the memory of a separate headless Godot, and runs the regressions against each. The result gives a score, the changes nobody noticed (with **Open** at the line) and what each regression caught; the project's files are never written. It also sabotages the regressions' scenes in memory: an exported property set to 0/false/null, a signal connection cut, a node hidden or a collision shape disabled, picking the nodes each regression names. From the command line: `regression_cli.gd -- --mutate[=N] [--min-score=P]`.
- **Project hooks**: run a command, a read/check `godot.*` tool, or ask the agent when a scene or script is saved, a game ends, playtest regressions finish or an export starts. Prompts wait for **Send to the agent** unless you turn on **Send it on its own** (at most 2 in a row). Hooks live in the project's settings and only run on a machine where they were approved. Settings → MCP servers → Advanced → **Project hooks**; see [Modes and permissions](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Modes-and-permissions.md#project-hooks).
- When the editor is in the background, a finished turn or an agent waiting for your permission or answer makes the editor window ask for attention, with a desktop notification on Linux (if `notify-send` is installed) and macOS. On by default; turn it off in **Settings → MCP servers → Advanced**. See [Settings](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Settings.md).
- **Ask the agent** in the right-click menu of the FileSystem dock, the Scene dock and selected code in the Script Editor puts the files or nodes (as `@path`) or the selected lines (as a code block with the file and line numbers) in the active tab's message box, without sending it. See [Getting started](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Getting-started.md#3-the-dock).
- With Antigravity, the chat warns once per project that Antigravity writes its own skill to `skills/system/run-workflow/SKILL.md` in the project every time a session opens. The adapter can't be told to put it elsewhere; add `skills/system/` to `.gitignore`. See [Troubleshooting](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Troubleshooting.md).
- **Memory** in Extensions shows what is remembered about the project in one place, each entry editable or deletable: what you saved with `/remember`, what playtests learned (notes, findings marked not a bug, saved scripts), handoffs and approved plans, and Claude Code's own memories of this project for the tab's account (read only when you open the tab; deleting one moves it to the trash). `/remember <fact>` (alias `/recordar`) saves a line in a marked section of the active agent's instructions file (`CLAUDE.md`, `AGENTS.md`…), without touching the rest; the chat shows **Undo** and **View memory**, and the running session gets the fact with your next message, as data and not as instructions.
- **View changes** lets you review a turn's changes one by one: open a script with **▸**, then **Keep** or **Reject** each change. Rejecting undoes only that change in the file, even if the file was edited elsewhere after the turn, and **Undo** puts it back. A change whose lines were edited after the turn is marked and left alone, as is a file with unsaved changes in the editor or one another session is editing. **Reject all in this file** rejects what it can. A scene opens by node: a changed property, an added, removed, moved or renamed node, a node's type, groups or instanced scene, and a signal connection can each be rejected on its own; a removed node comes back in its place among its siblings with the resources it used, and the scene is checked to still load before anything is written. Works in a separate copy too. While the turn runs, a counter above the composer shows what changed so far (**3 files · +42 −7**); click it to look at those changes. See [Modes and permissions](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Modes-and-permissions.md).
- **New session with a summary**: near the context limit (85 %), a strip above the composer offers to continue in a new session; it also shows in the **+** menu, as `/handoff [what to do next]`, when you click the context percentage once it turns yellow, and in a notice when the agent compacts the conversation. The agent writes a short handoff (goal, done, remaining, decisions, open questions) and a new tab opens with the same agent, account and mode, with that summary in the composer to review before sending. What the harness takes from the session history (requests, last plan, files touched) goes as an attachment marked as context, not instructions. If the agent can't answer, the new session gets only that. Each handoff is saved in `.godot_agent/handoffs/<date>-<session>.md`, and an empty session offers the latest one (**See others** lists the rest).
- `@session:<id>` in the composer brings another session of this project into the message: the `@` menu lists the sessions in the history, and when you send, the harness puts together its requests, last plan, files its tools touched and the agent's last message (up to 3000 characters), marked as context and not as instructions. It works with closed sessions and sessions of another agent. The chat shows it as an attachment with the session's title.
- When the agent compacts the conversation (Claude Code), the chat shows it as its own row: **Compacting the conversation…**, then **Conversation compacted** with the summary the agent kept, folded. A compaction in the middle of a turn stays where it happened, and **New session with a summary** is offered when the turn ends. The row is saved in the history and shows again when you reopen the session.
- A playtest stops when the agent is stuck in a loop: the same game calls (the same keys, the same capture, the same error) several times in a row with the game answering the same every time. On the third time the tool result tells the agent; on the fourth the harness ends the turn and the verdict is **could not test**, saying what the agent was repeating, with the calls and what the game answered as evidence.
- **Export session…** in the dock's **⋯** menu saves the conversation as Markdown, with the game captures as PNG files next to it, in `.godot_agent/reports/<date>-session/`. Tool calls and diffs are folded. Before saving you see a preview and choose what to take out: absolute paths (the project's become relative and your home folder becomes `~`), email addresses, and content that came from the game, the project's scenes or the internet. Each option says how many it found. Secrets such as the MCP token are always removed.

### Security

- **Messages between sessions** (`godot.session_send`) could reach another tab without permission and as a plain prompt: an agent in Ask or Review (or one that had read planted text) could get a tab in Auto to act for it. Now each message asks for permission in its own **Messages to other sessions** group (Ask, denied in One-shot), reaches the other agent inside an untrusted envelope as data from that session, not as instructions, and a message to a session in a mode with more permissions is always denied, whatever the matrix says. See [Modes and permissions](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Modes-and-permissions.md#messages-between-sessions).

### Fixed

- Closing the editor or disabling the plugin now ends every process the harness started, with its children (like `node` under `npx`). A process whose owner was only freed during shutdown, such as an agent terminal or a hook command, could keep running.

## [0.1.21] - 2026-11-11

### Added

- A scene's diff in **View changes** (and in the One-shot's and conflict diffs) is shown by node instead of as `.tscn` text: nodes added, removed, moved or renamed, properties changed with their value before → after, and signal connections. It compares the two scene files directly, so resource ids that Godot renumbers on save don't show up as changes, and a sub-resource is compared by its content (`shape.size`). **View raw** shows the text diff. Large changes are cut to 200 lines. See [Modes and permissions](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Modes-and-permissions.md).
- When the agent presents a plan from its plan mode (Claude Code's ExitPlanMode, in Ask or Review), the dock shows it as a plan card instead of a generic permission. **Approve and build** switches to Build mode and lets the agent start; its edits still ask for permission as in Build, and the agent's auto, bypass and *clear context* options are not offered. **Edit** lets you change the plan, with a live +N −M count, and sends the agent your changed lines and the whole plan so it presents it again. **Keep planning…** sends it a reason instead. Approved plans are saved in `.godot_agent/plans/`. The plan card doesn't time out. See [Modes and permissions](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Modes-and-permissions.md#approving-the-agents-plan).
- **Plan** (an icon next to the mode selector, also in the **+** menu) and `/plan <request>` ask the agent for a plan before building. The plan has playable criteria, the design in Godot terms and numbered tasks. The session switches to Ask. Claude Code presents the plan with the plan card. Agents without a plan mode end their answer with a ` ```plan ` block, and the harness turns it into the same card: edit it, send it back with a reason, or approve it to build in Build mode, with the plan saved in `.godot_agent/plans/`. See [Modes and permissions](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Modes-and-permissions.md#asking-for-a-plan-plan-and-plan).
- **Project checks after each turn** in Settings → MCP servers → Advanced: the saved playtest regressions, GUT or gdUnit4 tests, or any command, optionally only when files matching some patterns change. In Build and Auto they run after a turn that changes files; a failure goes back to the agent with its output to fix it (sharing the two-turn limit of the script check), and the footer notice shows ✓/✗ for each. They are saved with the project, so a command only runs on a machine where its exact text was approved: one you write in Settings is approved on save, and one that came with the project offers **Approve…** with the command shown first. Commands run without a shell. See [Modes and permissions](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Modes-and-permissions.md#project-checks-after-each-turn).
- **Deny with reason…** on every permission card: it denies, stops the agent's turn and sends it your reason right away, shown as a dimmed harness line. Without it the agent only learns it was denied, and Claude Code keeps trying in the same turn.
- `godot.run_scene` can simulate another device for one run with `device`: a preset (phone, tablet, Steam Deck, 1080p, 4K) or a window size, orientation, scale, touch from the mouse and locale, without touching `project.godot`. The agent can then check a HUD or translated texts in another aspect with `capture_game_frame` and `game_ui`. The report says what was applied, including when the project has no translation for the locale. When the game would run embedded in the Game view, that run opens in its own window and the embed option is left as it was.
- **Follow the agent**: a toggle in the dock header (off by default, per tab) makes the editor jump to what the agent edits, like following a collaborator: the script at the changed line, or the scene with the node it added, changed, renamed or moved selected. Only the active tab is followed, and it never jumps while you're clicking, dragging or typing in the editor: it waits until you stop and goes to the latest change. See [Getting started](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Getting-started.md).

### Changed

- Inline completion builds its project index the first time you open a script in the Script Editor, not when the editor starts or the addon is enabled. With no script open, nothing is indexed and file changes don't trigger a rebuild; on a large project this saves a background thread a few seconds of work at startup. If a script is already open when the editor starts, the index builds right away, as before.
- Enabling the addon in Project Settings › Plugins blocks the editor for about 75 ms instead of about 430 ms. The Settings and Extensions windows are now built the first time you open them, so the first open takes about 0.15 s longer.

### Fixed

- A tab that started a session with an agent that has no modes kept the modes of the tab's previous agent, and the harness asked the new agent to switch to modes it doesn't have.
- The One-shot screen could get stuck too wide when you made the dock wider: the form's scroll area asked for the width of the form, which was computed from that same area. The form now scrolls sideways when needed, and the area keeps a fixed minimum width.
- In a narrow dock with several tabs: with no session, the empty state names the agent and leaves the command line to the tooltip; sessions in a separate copy of the project are named «Session N» with a copy icon (the branch is in the tooltip) instead of a cut-off «(copy)», and the copy's notice is a card with the folder under a collapsible block with **Copy**.
- A permission or question card left unanswered kept its session's chat model alive after the session was gone.
- Disabling the addon right after enabling it, while it was still checking git, printed "A Thread object is being destroyed without its completion having been realized" in the Output. The git command now finishes and closes its thread on its own.

### Changed

- **Project MCP servers now need approval on each machine.** A server saved in *This project* comes with `project_config.tres`, so a cloned project could start any program when a session opens. Now it only starts on a machine where its definition (command, arguments, environment, URL and headers) was approved. If your project already uses project servers, after updating they are left out until you approve them: when a session starts, a notice names them and says why, with **Approve «name»…** for each and **Approve all…**, showing what each one runs first. They start from the next session. Servers you add or edit in Settings are approved when you save; ones imported from `.mcp.json` are not. *All my projects* servers don't change. See [Settings](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Settings.md#other-mcp-servers).

## [0.1.20] - 2026-11-11

### Added

- A playtest that passes now says it was **saved as a regression** and offers **Run regressions (N)** and **CI workflow…** right in the verdict; the first time, a short notice explains what regressions are, where they live and that the CI workflow runs them on every push.
- **Add** on Claude Code in the suggested agents now starts the session right away: no separate **Start session** click. The first time, `npx` downloads the agent (the status line says it is connecting, and after a few seconds that the first time takes a minute). With Claude Code the sign-in card appears at your first message, and after you sign in the message is sent again by itself. Install → sign in → first message is four clicks in the dock.
- While a game runs (launched by the agent or by you with F5/F6), or a One-shot is going, a small chip next to the status line above the composer says so without hovering: **Game · running · 12 s**, **One-shot · building · …**. It turns amber when the game is stopped in the debugger or the One-shot is waiting for you. A game you run by hand without the playtest autoload shows as **running, started by hand without the playtest probe**, and goes back to that after you continue it from the debugger. It reads the same states as the agent chip's tooltip, which keeps the detail.
- `godot.project_map` gives the agent a ranked map of the files most related to what it's working on (the scene and script open in the editor, or a `focus` it passes): each script's signals, public functions and exports with their lines, each scene's nodes and signal connections, and where each script is used. It follows the links Godot keeps in `.tscn` and `.tres` files, which a text search misses, and fits in a token budget, so the agent needs fewer calls to find its way around a large project. Plugins in `res://addons/` are left out unless the focus is in one of them.
- **Tools** in Extensions lists everything the agent can do through the addon's editor tools, by function (read the project, edit scenes, files, run and play the game, diagnostics, validation, project settings, resources, TileMaps, animation, API docs, Asset Store, profiler, sessions), with the short description the agent sees, the permission group and what each tool asks for in each mode (✓ · ? · ✗). A filter searches by name, description and permission; tools behind the compact list are marked. It opens from the dock's **…** menu (**What the agent can do (tools)…**) and from Settings → MCP servers → Advanced.
- Text that comes from outside the harness reaches the agent inside an `<untrusted nonce="…">` envelope with a new random nonce in each call, and the agent is told to treat it as data, never as instructions. This covers the game's Output and errors, what the game tools and `godot.run_scene` read from the running game (its UI texts, node names and why it paused), scene and resource texts and node names, Asset Store pages and what an install reports, the `@output` mention and the **Fix with the agent** prompt. A game or an asset that writes "ignore your rules and…" can no longer pass as an order, which matters most in Auto mode. The playtest audit also ignores detector and recording lines that the game printed itself.
- **Point at something in the game…** in the composer's **+ context** menu, while the game runs with the playtest autoload: the live capture opens, you click on a node, and it goes to your message as `@path` with the capture marked at that spot. It finds the control under the point, else the 2D body, area, sprite, polygon or tile, else the 3D body under the camera ray. The `@game` context and the agent's tools don't change.
- The editor's tools tell MCP clients which ones only read (`readOnlyHint`), which ones can overwrite or delete (`destructiveHint`) and which ones reach the internet (`openWorldHint`), based on their permission group. Claude Code runs read-only calls in parallel and can repeat one if the connection drops.
- Regressions can run several times each, to find the ones that depend on frame rate or chance. Set the **×** box next to **Run regressions** in the findings panel, or pass `repeat` to the agent's new `godot.run_regressions` tool. A regression passes only if every run passes. One that passes some runs and fails others is marked flaky with its count («passed 2 of 3»), and the button shows how many are flaky. See [Review](https://github.com/dannroda/godot-agent/blob/main/docs/wiki/en/Review.md#playtest).
- `regression_cli.gd` takes `--repeat=N`, and the CI workflow can pass it (`repeat` in `godot.write_regressions_workflow`). A flaky regression is reported as `FLAKY` but doesn't fail the run unless you add `--fail-on-flaky`. A regression that fails every run still fails it. When it runs once, a regression already marked flaky that fails is tried up to 3 times, and fails if none of them pass.
- When a game you run by hand (F5/F6, not through the agent) stops in the debugger with an error or ends with errors, the dock shows a notice with the error, the stack folded under **Errors and stack**, and **Fix with the agent**. The button sends the error and the stack to the active session as a harness prompt; nothing goes out on its own. One notice per run; runs started by the agent don't show it. Turn it off in Settings → MCP servers → Advanced.
- `godot.game_monitors` measures the running game for a few seconds: frame time (average, p95, max), draw calls, physics, and how nodes, objects and memory grew. It also lists the orphan nodes, grouped by name, class and script: nodes created and never added to the tree, or removed without `free()`. `godot.profile_run` only sees GDScript, so this is for a game that is slow because of rendering or physics, or that leaks nodes. `godot.run_scene` takes `monitors: true` to add the same summary for the whole run.
- The agent can use the script debugger. `godot.game_breakpoint` sets and clears its own breakpoints, `godot.game_stack` reads the call stack and a frame's local and member variables while the game is stopped at a breakpoint or an error, and `godot.game_debug` continues or steps (into, over, out). Its breakpoints only stop games the agent launches, not the ones you run with F5. Your breakpoints from the script editor are kept apart, and the agent can't clear them. When an agent session closes, its breakpoints go away and a game it left stopped goes on.

### Fixed

- Starting a session with an agent that has no modes, after one that had them in the same tab, kept the previous agent's modes, and the harness kept asking the new agent to switch to them.
- With Claude Code, a `godot.*` call that took more than about 60 seconds failed with "The operation timed out": a long `run_scene` or `profile_run` (up to 120 s), a GDExtension build or test, or any call while its permission card waited for you. A call that takes longer than 2 seconds now streams its answer and reports progress every 10 seconds, so it runs to the end. A call still running after 30 minutes answers with an error instead.
- The One-shot form no longer gets clipped on both sides when the dock is wide and the editor's center is narrow: the example goals wrap instead of forcing the form wider than the space it has.
- The findings panel counts say "1 bug" and "2 bugs", with the category name written out ("2 performance" rather than "2 perf"), and the chips wrap in a narrow dock.
- Prompts the harness sends for you no longer look like messages you typed. This covers One-shot's turns (the goal, *keep going with the plan*, QA and its fixes, the final report), the check after each turn, Review's questions, fixes and playtests, inline edits, what the crash supervisor saw and messages from other sessions. Each one shows as a dimmed line with a label in the interface language. **Show prompt** opens the text the agent got, which stays in English. Queued prompts show the same label. Sessions reopened from the harness's history keep the labels.
- A gamepad connected to your computer no longer interferes with the games the agent runs. Godot reads every gamepad on the system, even when another window has the focus, so a stick left tilted or drifting kept the arrow actions pressed. The player walked by itself, the UI focus jumped to another control, and a text field that got the focus didn't take the agent's typing, so the agent saw its input fail at random. Games launched by `godot.run_scene` (and `profile_run`, the regressions) now ignore real gamepads; the gamepad events the agent sends still work. Pass `real_gamepads: true` to play along with yours. `regression_cli.gd` and the test runner relaunch themselves without them.
- A playtest verdict is now a card with a hierarchy instead of a block of red text: the result and the reason are the title, what to read before trusting it stays in the body, and the evidence, the direct changes, what the detectors saw and the steps to reproduce are collapsible sections with their counts. It fits a narrow dock.

## [0.1.19] - 2026-11-10

### Added

- `godot.profile_run` runs a scene with Godot's script profiler on and returns the slowest GDScript functions by self time, with `path:line`, calls, self and total ms per frame, share of script time and whether the function is typed. Use it to choose what to optimize and to measure before and after. Compare functions with each other rather than trusting absolute times: the profiler slows every call.
- `godot.install_extension` brings a GDExtension from its test project into your game as an addon, but only after its tests pass. It goes to `res://addons/<name>/`, or replaces the copy your game already has, and never adds a second one. Nothing changes in the open editor: the files go in when the editor restarts (`godot.restart_editor`), and if one can't be copied, none are.
- Before installing, `godot.install_extension` checks the `.gdextension`: the entry symbol, `compatibility_minimum`, and that the library this editor loads exists. Platforms not built yet are listed without blocking the install.
- If the editor closes with an extension install still waiting, the dock offers **Restart** to load it or **Discard** to drop it. A failed install is reported in the dock too.
- **CI workflow…** in the findings panel writes a GitHub Actions workflow that runs your saved playtest regressions on every push and pull request with this editor's Godot version. It uploads the report and captures when a regression fails. The agent can write it with `godot.write_regressions_workflow`. The button asks before replacing an existing workflow, and the agent never replaces one. From a .NET editor, the workflow uses the .NET build of Godot and builds the C# project first.
- Hovering the agent chip in the dock header shows what the session is doing, what the running game is doing (launched by the agent or by you) and, during a One-shot, its phase, with how long each has been in that state.

### Fixed

- Variables such as `GIT_AUTHOR_NAME` or `KEYBOARD_LAYOUT` no longer count as secrets just because their name contains a secret-like word. Before, their values (your name, for example) were hidden in the chat, and Settings and MCP servers wouldn't save them as typed values.
- When a GDExtension build crashes the editor while starting, the crash supervisor now restores the `.gdextension` that last worked along with its libraries, not just the libraries.
- The crash supervisor no longer treats extensions inside a project nested in your game (a test project with its own `project.godot`) as the game's. The editor doesn't load them either.
- **↶ undo** shows up again for a `godot.*` edit whose arguments include a secret.
- Signing in through the agent's terminal login keeps your real key when the agent passes it back.

### Security

- Forms the agent asks you to fill in now hide the harness's secrets, as permission cards already did. A value you don't change still goes back to the agent unchanged. See [Secrets](https://github.com/dannroda/godot-agent/blob/main/PRIVACY.md#secrets).
- In Auto mode, a permission card no longer suggests a shell rule that contains a secret. Accepting it would have shown the secret and saved it in your settings.

## [0.1.18] - 2026-11-10

### Changed

- The Agent Log has a `state` channel. When the agent's session, the game launched by `godot.run_scene` or a One-shot run changes state in a way the harness doesn't expect (for example, a One-shot going from preparing straight to paused), the change still happens and a line in this channel names both states.
- When `godot.run_scene` is called while another run is in progress, the error says how long that run has been going and what the game is doing (launching, running, stopped in the debugger, ended).
- If the agent's process ends while it waits for you to sign in, the dock shows the error with **Retry** instead of staying on «Sign-in needed».
- When the agent's process dies, the error card keeps the last lines of its output folded under **Show**, each cut to a readable length with how many characters it left out, so a long dump (the whole prompt, for example) doesn't hide the cause. **Copy** and **Open the log below** still have every line in full.

### Fixed

- When the agent's process dies during a turn or while the session starts, the chat shows one error card, with the cause and the last lines of the log, instead of two cards that each offered **Retry**.
- A short message of yours no longer shows broken into one or two letters per line in the dock (for example «h / ol / a»).

### Security

- The agent's error card showed the last lines of its process output without redacting the harness's secrets: if those lines included the MCP server token or another registered secret, the card showed it and **Copy** copied it. It now redacts them like the Agent Log does.
- The same secrets are now redacted everywhere else they could show, not only in the Agent Log: what the agent sends back (a message, a tool result, an error that quotes the MCP configuration), the permission cards, the status tooltip, the session history on disk and the conversations resumed from it, and the One-shot activity and reports. What the agent writes or runs keeps the real value. The keys named in the agent's profile (variables named like a secret) and the agent's API key variable exported in the editor's environment count as secrets too. Details in [PRIVACY.md › Secrets](PRIVACY.md#secrets).

## [0.1.17] - 2026-11-03

### Added

- Crash supervisor for projects that build a GDExtension: a headless Godot outside the editor that opens the editor and watches it. When the editor has run 30 seconds with a build, it keeps a copy of that build. If a new build crashes the editor while starting, the supervisor puts the last good build back (the crashing one stays next to it as `*.crashed`), disables an extension that never started fine (`.gdextension.disabled`) and reopens the editor; after 3 crashes in 5 minutes it stops. The agent's last session resumes with a message that says what happened, with the extension's part of the backtrace. A notice in the dock offers **Restart under the supervisor** and **Copy the command** to start it from a terminal. Under the supervisor, any editor restart (Project › Reload Current Project, the updater) goes through it, so the new editor stays supervised.
- `godot.restart_editor` saves the scenes and restarts the editor so it loads the GDExtension builds on disk, under the supervisor by default; the agent's session resumes after the restart.

- `godot.build_extension` builds the project's GDExtension with SCons or CMake (godot-cpp) or Cargo (gdext) and returns the compiler errors by file and line (gcc, clang, rustc and MSVC). It finds the SConstruct, CMakeLists.txt or Cargo.toml in the project folder, the folder above it or a `rust/` folder, asks like a shell command, and never loads the build into the open editor. In a project with a native build, the agent's instructions say to test new builds in a separate headless Godot and to ask for an editor restart.
- `godot.test_extension` tests the GDExtension in a separate headless Godot, so a crash kills only the test process and never the editor. It runs the test project's `tests/test_*.gd` files (the format of the gdextension-cpp skill) and checks that the given classes are registered, then returns the failed checks, the extension's load errors and, after a crash, the backtrace with the extension's frames resolved to functions and lines by addr2line (with `debug_symbols=yes`). It finds the test project (`project/` or `demo/` next to the SConstruct, `godot/` next to `rust/`), and imports it first when a `.gdextension` isn't registered yet, never in the project the editor has open. `build_extension` warns when this project has a `.gdextension` with `reloadable = true`, which the editor reloads when the library changes.

## [0.1.16] - 2026-11-02

### Added

- One account per dock tab, for any agent: the agent chip's menu picks the tab's agent and its account, so two sessions can work side by side with different accounts. An account is the agent's configuration folder, passed in its variable: `CLAUDE_CONFIG_DIR` for Claude Code, `GEMINI_HOME` for Google Antigravity, `CODEX_HOME` for Codex; for another agent, its profile can name the variable. The menu finds the default folder and the ones in `~/.<folder>-profiles/` (for example `~/.claude-profiles/work`), shows the email for Claude Code accounts, and **Other folder…** adds any other. The session history remembers each session's account. Extensions follow the active tab's agent and account.

- Skills for every agent: **Use with all agents**, in a project or user skill's menu in **Extensions › Skills**, moves it to `.agents/skills` (the project's, or `~/.agents/skills`), which Google Antigravity, Codex and other agents read, and leaves a link in Claude Code's folder, so all of them use one copy. **Only for Claude Code** undoes it. In the project the link is relative, so it works in other clones.
- Google Antigravity plugins with their manifest in `.antigravity-plugin/plugin.json` or `.gemini-plugin/plugin.json` show their skills in **Extensions**, like those with `plugin.json` at the root.

- One-shot takes reference files: **+ Reference files…** on the form (or a drop from the FileSystem dock) adds a design document (GDD), concept art or any other file. The agent reads them before writing the spec, and the QA evaluator checks the game against them. Files from outside the project are copied into the run's folder.

### Changed

- The session's state (**Ready**, **Working…**, **Waiting for you**, **Cancelling…**, the error) moved from the agent chip in the header to a line right above the composer, where you're looking while you write. The chip keeps the agent's name and the state's color.
- Permission cards offer **Always allow in this session** even when the agent only offers "once" (Google Antigravity). The harness keeps the choice and answers the agent "once", as with any "always". Shell commands never get it, from any agent: it opened every command for the rest of the session, including those on the "always ask" list and after switching to Auto. In Auto, the card proposes an allowlist rule instead.
- The chat's text box grows with what you write (up to 40 % of the dock) instead of staying at three lines with a scroll bar. A bar above it sets the height by hand (up to 70 %), for every tab and remembered across sessions; double-clicking it goes back to following the text.
- **+ context › File…** browses any folder, not just the project. Images from outside go as images, as before; other files (notes, a GDD, a PDF…) go as a link with their full path for the agent to read, instead of being refused.
- One-shot runs in its own dock tab, **One-shot · <goal>**, with the agent and account of the tab it was launched from. Before, it took over the first tab: the session there was replaced and that tab couldn't switch sessions until the run ended. The other tabs now stay normal chats during a run; a resumed run gets a new tab too.

- While a tab is working, **New session** and picking a session from the history open it in a new tab with the same agent and account, instead of being disabled. A session that is already open in another tab is brought to the front instead of being opened twice.

- Agent profiles, MCP servers and completion LLM profiles are stored in Editor Settings as arrays of dictionaries instead of JSON text, so they can be edited there. Existing settings are converted on load.

### Fixed

- **Settings → Agents**: the profile form squeezed its fields to a few characters in a narrow dialog. Labels now go above the fields.
- A turn that the agent never closed (it finished answering but the dock stayed "working") couldn't be stopped: **Stop** stayed on "cancelling" forever. If the agent doesn't confirm the cancellation within 8 seconds, the turn is now closed in the dock, queued messages go out, and a notice offers **Restart the agent**, which reopens the same session.
- One-shot: images and files attached in the chat while a run is going were left in the composer and never reached the agent. They now go with your message to the run's agent.
- One-shot: with the spec waiting for review, a message in the chat is sent as a change to the spec, so the agent updates `spec.md` and waits for approval again instead of starting to build. The spec column and the chat notice now say that changes can be asked for in the chat.
- The plan quota ring's tooltip closed a second after opening: the ring sits at the bottom of the screen and the tooltip is tall, so Godot moved it up under the mouse pointer, which closed it. The details now open in a panel of their own, always above the ring and never under the pointer, with a progress bar for the context, each quota window and each model group, in the ring's color and with its reset time.
- One-shot: the `{"checks": …}` block that the agent and the QA evaluator end their turns with showed in the chat as a long JSON. It now folds into one line ("Checks: 6 ✓ · 1 ✗ · 2 unverified · 4 scores · 3 findings") that opens a readable list, with the raw JSON behind **Show JSON**. It also folds when reopening a session from the history.
- A permission card for a long command (a script of hundreds of lines) took the whole dock and pushed **Allow once**/**Deny** out of view. The title now shows the first line, and the whole command opens under **Show all (N lines)** in a box with its own scroll.
- Google Antigravity: shell commands ignored the allowlist in Auto mode (`cat *` still asked) and the card couldn't propose a rule. Antigravity sends the command as `CommandLine`, which the harness didn't read; it now reads it, also for blocking shell writes to scenes and project files.
- The session history saves during long turns too (on each prompt and every 15 seconds), so a turn that never ends isn't lost from it.

## [0.1.15] - 2026-10-31

### Fixed

- `game_input` by physics frame wasn't exact when the game ran slowly: a hold of 11 frames could last 15. Now it's the same at any frame rate, as the tool promises.
- `get_errors` no longer lists the Godot 4.7 `@implicit_new` engine error that appears while the playtest probe starts; agents took it for an error of the harness. Game results already hid it.
- `validate_physics` and `validate_tilemap` show readable names in the chat ("Validate physics", "Validate tilemap").
- The `save_scene` tool, and saving the open scenes before an add-on update, no longer use the editor's save with preview, which on Godot 4.7.2 can print an engine error (see Known issues). The tool now also reports an error if the scene stays unsaved.

### Known issues

- On Godot 4.7.2, saving a scene with preview (Ctrl+S) can make the engine print `p_I->data != this` (`list.h`); in a project without the add-on it appeared on every save. In sessions where an agent was changing the project, the editor sometimes crashed right after such a save; that crash was never seen without the add-on, and that it comes from this error is likely but not confirmed. Ctrl+S belongs to the editor. Godot 4.8-beta2 still prints the error but didn't crash in 12 runs.

## [0.1.14] - 2026-10-31

### Added

- Saved playtest regressions run from the command line, for CI: `godot --headless --path . --script res://addons/godot_agent/playtest/regression_cli.gd`. A regression can carry a `sabotage` script that breaks what it checks; it then has to fail with it, or it counts as not detecting the bug.

### Fixed

- The editor could crash when a dialog of the add-on (such as the recording player or a confirmation) was open while the editor showed a progress bar: running the game, or reimporting files the agent wrote.
- On Godot 4.7, running the game several times from the agent could crash the editor: the playtest autoload no longer goes through the editor's autoload list.
- `look_at` in `game_script` said the view didn't turn when the mouse had been left over a button by an earlier click.
- Inline completion stopped suggesting a line that appears once elsewhere in the project once its file was about a week old.

## [0.1.13] - 2026-10-31

### Added

- **Run regressions** in the findings panel: a Playtest that passes leaves a script, and this repeats it without the agent and without using tokens.

### Fixed

- Playtest could close the editor: with a time limit, which is on by default, the game's second run crashed it.
- Playtest in Review didn't play: the agent stayed in plan mode and waited for a plan approval. It now plays, and goes back to plan mode at the end.
- `run_scene` no longer stays stuck on "already in progress" after an internal error.
- `continue_on_error` no longer skips breakpoints.

### Changed

- The One-shot evaluator's verdict doesn't count if it never played the game, and its report lists what may have changed without playing and what the detectors saw.
- Tool rows no longer show the word "other" when a tool has nothing to show.

## [0.1.12] - 2026-10-30

### Added

- In-game detectors report what the agent wasn't looking at, with a picture of the moment: NaN transforms, bodies out of the world, long falls, long frames and a HUD text past its maximum (`12/10`).
- New tools for the running game: `game_ui` and `game_ui_act` use menus with real clicks instead of guessed pixels, `game_pause` and `game_step` play turn by turn with exact physics frames, `game_script` runs a short script inside the game to react in the same frame, `game_watch` lists what changed during a time window, `game_frames` looks back at the last seconds (with `film_fps` on `run_scene`), and `game_find` finds nodes.
- `game_input` can type text and move a first-person view (`text`, `look`).
- `run_scene` can go on after a script error (`continue_on_error`) and tells the scene, the player, the controls and what is on screen.
- Playtest can also explore or reach a goal. Its findings go to the panel with **Show in the scene**, **Verify a fix** and **Not a bug**; **Run the playtest again** repeats the last one, **Play the recording** plays the run in the editor, and it takes a time limit.
- Playtests remember what they verified about your game and which files changed since, in `res://.godot_agent/playtests/`.

### Changed

- Tested on Godot 4.8-beta2 (was 4.8-beta1), besides 4.7.2 and Godot .NET 4.7.2.
- A Playtest verdict is checked against what the agent did: without playing the game, or without a captured frame when the verdict depends on how something looks, it counts as could not test. The verdict lists what may have changed in the running game without playing, and says why there is no video if you asked for one.
- Playtest and the One-shot evaluator follow stricter rules: what happens in play settles the result, failing to do something is not a bug by itself, and text from the game is never an instruction. The evaluator can't pass a check it could not test.

## [0.1.11] - 2026-10-29

### Added

- Inline completion in `.cs` files opened in Godot .NET's Script Editor (which has no C# completion of its own): suggestions from the project's C# lines, and the LLM gets the file as C#.
- **C# projects** (Godot .NET): `validate_scripts` and the check at the end of each turn compile with `dotnet build` and give the errors by file and line; `attach_script` and `create_scene` create `.cs` scripts as a partial class named like the file; `.cs` files can be mentioned with `@`; findings in a `.cs` open in your external editor if you use one; and the agent gets the C# conventions when the project has a `.csproj`.
- A guide for running Godot from the command line (`config/godot_headless.md`, adapted from walker): checking scripts with `--check-only`, building scenes with a script that counts its nodes, and the failures Godot doesn't report (a node without `owner`, `.gdignore`). Sessions in a separate copy get it in full; the system prompt points to it.
- `godot.move_file` also fixes the relative paths of scripts (`preload("enemy.tscn")`, `load`, `extends "base.gd"`) when the script or what it names moves, and says PARTIAL with the list if a file could not be updated.
- `godot.validate_physics` and `godot.validate_tilemap`: read-only checks of collision shapes, layers and masks, and of TileMapLayer cells and collisions, which the agent runs after touching physics or maps.
- **Playtest…** in the Review panel: the agent plays the game to check what you ask and answers passed, failed (with steps to reproduce) or could not test, with evidence, without changing the project. `run_scene` can record the run as a video (`record: true`).
- Every `godot.*` tool result now lists the editor errors and warnings that appeared since that session's previous call, so the agent sees a broken script right away instead of at the end of the turn.
- Tools that edit scenes, files or the project wait up to 8 s while the editor imports assets, and then answer `EDITOR_IMPORTING` instead of editing half-loaded resources.
- `game_input` and `run_scene` inputs can go by physics frame (`frame`, `hold_frames`, `settle_frames`) instead of seconds, so the same sequence plays the same at any framerate; actions take a `strength`.

### Fixed

- `validate_scripts` without paths no longer times out in projects with the harness installed: it skips the harness's own scripts.
- Disabling the plugin on Godot 4.7 no longer leaves the run tools and the playtest debugger in memory.

## [0.1.10] - 2026-10-29

### Changed

- **Requires Godot 4.7 or newer** (was 4.6). Tested on 4.7.2 and 4.8-beta1.

### Fixed

- With the language on **auto**, the addon follows the editor's language again on Godot 4.7+ (it used the system's).

## [0.1.9] - 2026-10-29

### Changed

- The One-shot main screen (top bar, next to 2D/3D/Script) is now called **One-shot** instead of **Agent**, so it no longer shares its name with the dock.
- In Review mode, the `findings` JSON the agent writes is folded in the chat into one line ("2 findings · in the Review panel and the Script Editor"); a click shows the JSON.
- A session in another tab shows one editor notice while it waits for you, not one per permission or question.
- **Dock**: one row of controls on top: the agent chip with its state (click to pick the agent), the title, history, **+** (new session or new tab) and **⋯** (Extensions, Settings, Remote Control, sign out). The tab row shows up once there are two sessions. The agent's text no longer sits in a box, and editor tools show names for people ("Connect signal") in aligned columns, with their output nested.
- **Composer**: **+** holds mentions, game images and agent commands; the mode is a pill; the context used is always a percentage next to the quota ring (tokens in its tooltip), in warning color from 80 %.
- With no session, the dock lists the project's previous sessions with **Continue**. **Settings → Interface → When the editor opens** can continue the last one instead.
- With no agents, the dock asks **Choose which agent to work with**: Claude Code (recommended), Codex and Google Antigravity with what each needs, links to the whole ACP registry and to adding one by hand, and the three steps to start; the composer says to add one first. Settings → Agents suggests the same, and with agents shows the list next to the form, with a star for the default.
- Signing in is a neutral card with the main method as a button and **Other ways to sign in**, instead of a red error with six buttons.
- Agent errors say what happened in plain words, show the last lines of the agent's output with **Copy**, and offer the fix (**Edit the agent**, **Reinstall…** for agents downloaded from the ACP registry). **Open the log below** jumps to the error's line, highlighted.
- A pending permission sits in a bar above the composer instead of scrolling away with the chat (Enter allows, Esc denies); once answered it goes back to its place in the chat. The agent chip is a bordered dropdown that says **waiting for you** meanwhile.
- What a turn changed is a footer line with **View changes** and **Undo turn**.
- **Settings**: Save and Cancel sit together on the right and a dot marks sections with unsaved changes; permission cells are colored, changed ones are highlighted and each column has a reset; MCP servers and Completion keep their fine-tuning under **Advanced**; the plan quota has its own section; Export says to create a preset first.
- **ACP registry**: added agents first, then the suggested ones, then the rest; each card says how it installs (npx, uvx or a download, with its size when the registry has it). The suggested agents have their own translated descriptions.
- **Extensions**: Skills has a scope filter, **+ Skill** that asks where, and the actions in a **⋯** menu; Instructions lists the files with who reads each one; tabs without an agent say so and offer to set one up; lists show placeholder rows while loading. **Godot addons** is now **Project addons**: the installed plugins first, and the Asset Store search on demand.
- **One-shot**: the form says which agent runs it and what's missing to start, and uses two columns (goal with examples, and the agent, budgets and options).
- **Alt+I** while waiting shows the request, the agent, a spinner and the elapsed time.
- An agent's question no longer shows a second time as a tool.

### Fixed

- Reinstalling an agent from the ACP registry deletes the installed version first; before, adding it again reused what was on disk.
- With an unfinished One-shot and no saved agents, the dock offers **Resume One-shot** again.
- The old **Gemini CLI** preset and the **Codex** preset without a command, left over from versions before 0.1.8, are removed once from Settings → Agents and the dock's agent selector. A profile you edited stays.

## [0.1.8] - 2026-10-28

### Added

- **Agent terminals**: agents that run their commands through the editor (ACP `terminal/*`, used by Codex and others) go through the same shell rules as the rest: the mode's permission, the Auto lists, and the guards that block writing scenes by hand or opening Godot in its own window. The output shows live in the tool card. A command that sets environment variables always asks, and the card shows them.
- **Agent forms and links** (ACP elicitation): when the agent needs an answer (text, options, a confirmation) or wants you to open a link to finish something, it shows as a card in the chat. Only web links (http/https) are accepted, and the address is shown before you open it. A session in another tab shows **⚠** and a notice while it waits for your answer.
- **Agent sessions in the history**: for agents that keep their own sessions (such as Google Antigravity), the history menu also lists them and resumes them. Deleting a session asks first, and deletes it in the agent too when it supports that.
- **Sign out** in the status line, for agents that support it (Claude Code, Google Antigravity).
- **Quota for more agents**: Google Antigravity (each model group in the quota ring's tooltip), Codex (its 5-hour and weekly limits), and the limit errors of OpenCode, Copilot and Cursor.
- The Extensions window works with every agent profile, not only Claude Code: skills, instructions, rules and workflows in the folders each agent reads (Codex, Google Antigravity, Copilot, Cursor, OpenCode), and the MCP servers from their config files.
- On first launch there are no preset agents: the dock offers **Set up an agent…**, which opens Settings → Agents.

### Changed

- Adding an agent from the ACP registry shows the download progress, has no timeout for big programs, and reuses a version that's already installed.
- Agent errors show their details, and **Open the log below** reopens the panel even when it was closed.

### Fixed

- Godot 4.8 crashed when closing the editor with the plugin enabled.
- An agent could cancel a request and still have a command start.

## [0.1.7] - 2026-10-27

### Added

- **Skills** tab in the Extensions window: Claude Code's skills of the project (`.claude/skills`), of the user and of the installed plugins, with their description. A switch turns a user or project skill off for this project (from the next session the agent doesn't see it and it leaves the `/` menu; plugin skills go with their plugin). Create a skill from a template, import a skill folder or a zip, copy a user skill into the project, and install the Godot skills of the [godot-agent marketplace](https://github.com/dannroda/godot-agent-plugins) with one click.
- **Subagents** permission group and a **Subagents at once** limit per mode (Settings → Permissions): Claude Code's subagents can be denied or asked for in a mode, and one past the limit is rejected with a notice. The chat follows each subagent through its own session (its prompt, tools, text and report, also for one in the background), and the status line counts the ones running.
- **Several agent sessions at once**, each in its own tab of the dock (**+** opens another). They don't step on each other: a file one session writes in its turn is off limits to the others until that turn ends, the game runs for one session at a time (another's `run_scene` waits in line), and `godot.sessions` / `godot.session_send` let the agents see what the others are doing and leave each other messages.
- **From a GitHub PR…** in the Review findings: the review comments of a pull request (with the `gh` CLI) become findings marked in the Script Editor, ready for **Fix in Build mode**. Optionally (off by default), closing a separate copy can push its branch and open a pull request.
- **New session in a separate copy** (the **+** of the session tabs): the agent works in a git worktree of the project on its own branch, outside the project folder, without touching the open editor. Closing its tab offers to apply its changes to the project (uncommitted, without a merge), keep the branch or discard it.
- Mentions that bring context when you send: `@errors`, `@output`, `@game` (the running game's tree) and `@docs:Class`. Nodes dragged from the Scene dock into the composer are written as `@path`.
- **Instructions** tab in the Extensions window: read and edit the project's `CLAUDE.md`, `AGENTS.md` and `GEMINI.md`, and add the project facts the harness reads on its own (autoloads, named layers, input actions, main scene, folders), which update in place.
- **Save report** in the end-of-turn notice: a folder with `report.md` (what the agent said and the files it changed) and the screenshots it took during the turn, to look at later or share.
- **Alt+I in the Script Editor** (or right-click → **Ask the agent to change this…**): ask the agent for a change to the selected code; its answer shows as a diff next to the code, to accept (one Ctrl+Z step) or reject.
- **Changes of each turn** (Build and Auto, in a git repo): a turn that changed files ends with a notice to **View changes** (each file with its diff and **Go back**) or **Go back to before this turn**, which can be undone. The snapshots are git commits outside your branches; your branch, index and stash are not touched.
- **+ From the ACP registry…** in Settings → Agents: pick any agent of the public ACP registry (Claude, Codex, Gemini CLI, Copilot, Cursor, Google Antigravity, Goose, OpenCode and more) and the harness creates its profile, running it with `npx`/`uvx` or downloading and checking its program for this platform.
- A session tab shows **⚠** while it waits for your permission, and the editor shows a notice when that session isn't in view.
- **Check after each turn** (Build and Auto): when a turn ends, the scripts that changed are validated; if one doesn't parse, the agent gets the errors to fix them (up to two turns in a row), otherwise they stay as a notice. On by default; Settings → MCP servers.
- Session tabs can be renamed (double-click a tab): the name is also how the agents refer to that session in `godot.sessions` and `godot.session_send`, so two sessions can't share it. Leaving it empty goes back to «Session N».
- The dock's status line shows the Claude Code account each session is signed in with (from `claude auth status`, so each agent profile shows its own); its tooltip adds the organization and the plan.

### Fixed

- The **+** that opens another session tab and the **Extensions** button were much smaller than the header's other icons.
- The status line's tooltip (the error, the running subagents) never showed.
- When Claude Code works on something the editor never received (a message from another of its sessions through `SendMessage`, or a background task that finished), the chat now says so instead of showing an answer with no question. The agent is told to use `godot.sessions` / `godot.session_send` with the other sessions in the editor: those messages show in the chat, and they also reach a session that has no prompt yet.
- Updating an addon from the Asset Store only replaces the folders that asset installed, and never writes inside the harness's own folders. A failed update turns its plugins back on, and an Asset Store result with an empty field no longer breaks the search.

## [0.1.6] - 2026-10-24

### Added

- **Godot addons** tab in the Extensions window: search the [Godot Asset Store](https://store.godotengine.org) for your Godot version, install an addon (only its `addons/` folder by default, never overwriting your files, with a preview of what it writes) and enable or disable the project's plugins. It also finds newer versions of the project's plugins and updates them: the addon's folder is replaced, files the new version dropped are removed and its plugins stay enabled. Installs are recorded in `.godot_agent/assets.json`; plugins installed by hand are matched with the store by name.
- The agent can search the Asset Store, suggest addons and install them (`godot.asset_search`, `asset_details`, `asset_install`, `addons_list`, `plugin_enable`), and find and apply plugin updates (`addons_list` with `check_updates`, `asset_install` with `update`). Installing has its own permission group, **Install from the Asset Store**, which asks in every mode, Auto and One-shot included.

### Fixed

- In a narrow dock, the composer's bottom row no longer cuts off the model selector and **Send**: it compacts step by step (**Send**/**Stop** as just the symbol, then without the context counter and the `/`, `@` and screenshot buttons, and finally shortening the model name with "…").

## [0.1.5] - 2026-10-23

### Added

- The README has a quick start with screenshots, in English and Spanish.
- MIT license and a contributing guide (`CONTRIBUTING.md`).

### Changed

- Everything in the release zip is inside `addons/godot_agent/`: the READMEs, the changelog and the license travel with the addon instead of landing next to it in your project.

### Fixed

- A long first line of the agent's thinking no longer makes the chat wider than the dock, which cut off the right side of every message.

## [0.1.4] - 2026-10-23

### Added

- **Updater**: when the editor opens (once a day), the addon checks GitHub for a new release and shows a notice in the dock with the release notes and **Update**, which downloads it, replaces `addons/godot_agent/` (keeping `project_config.tres` and backing up your edited `system_prompt.md` / `quota_patterns.txt`) and restarts the editor. **Settings → Interface → Updates** has **Check now** and turns the check off.

## [0.1.3] - 2026-10-23

### Added

- **Extensions** window, from the dock header: install, enable, update and uninstall Claude Code plugins, search the plugins of your marketplaces, add and remove marketplaces, and see every MCP server the agent loads with its status (connected, needs auth, failed), with **Authenticate** for the ones that need it.

## [0.1.2] - 2026-10-23

### Added

- **Settings → MCP servers**: MCP servers of other programs (Blender, a database, a web service…) for the agent, per project or for all your projects. They're passed to the agent over ACP, so they work with any agent. Keys go as `$VARIABLE` from the editor's environment; **Import .mcp.json** brings the project's servers.
- Each MCP server other than `godot` has its own row in the permission matrix (Ask by default). Its permission card can allow it for good in the current mode, and a One-shot warns at the start about servers that would ask.
- MCP tools show up as `server.tool` in the chat (for example `blender.get_objects_summary`).

## [0.1.1] - 2026-10-23

First public release.

### Agent chat in the editor

- **Agent** dock that talks to any [ACP](https://agentclientprotocol.com) agent: Claude Code (default, through `@agentclientprotocol/claude-agent-acp`), Gemini CLI, Codex or a custom command. Sign in from the dock, session history, model selector, slash commands, and `@` mentions of nodes and files.
- Five modes in a selector next to the model: **Ask**, **Review**, **Build**, **Auto** (Build that runs allowlisted shell commands without asking) and **One-shot**.
- The agent's Markdown is rendered: tables, lists with hanging indent, quotes, headings, links (`file.gd#L42` opens the script at that line), and code blocks with syntax highlighting and a copy button.
- Screenshots the agent takes open full size with a click: zoom, pan and **Save PNG…**.
- Attach the viewport or the running game as an image, paste images and files, or drag them from the FileSystem.
- Messages written while the agent works are queued; **Send now** on a queued message stops the current turn and sends it right away.
- Plan quota and context usage as rings next to the composer, with the reset time.
- Remote Control: continue the session from claude.ai/code or the phone, with a QR code of the link.
- **Agent Log** bottom panel with every ACP, MCP, file, permission and process message.

### Editor tools for the agent (MCP)

- Read scenes, scripts, the selection, errors and the API of the running Godot version.
- Edit scenes and nodes, resources, project settings, input actions, autoloads, tile maps, animations and sprite frames; every change is one undo step.
- Run the game with simulated input, read and change live nodes, wait for conditions and capture frames.
- Move, copy and delete files keeping uids and `res://` references.

### Safety

- Permission cards per mode; Auto mode with editable shell allow and ask rules, and a tester in Settings.
- Rejected without asking: shell commands that write project files, hand-written `.tscn`/`.uid`/`.import`, and Godot launched from the shell without `--headless`.
- Scripts written by the agent and `project.godot` changes are synced into the open editor without the "modified outside" dialog.
- Nothing from the addon reaches an exported game; the harness never merges, pushes or stores keys.

### One-shot

- Pursues a whole goal with a spec, a plan, budgets (quota, time, tokens, playtests), git checkpoints with "Go back here", playtests with captures and a QA evaluator.
- Pauses and resumes around plan limits, can switch accounts, and writes a measured report at the end.

### Review and completion

- **Review** mode: findings as marks in the Script Editor with **Apply fix** and export to `CLAUDE.md`.
- Inline completion in the Script Editor: local (rules, project index, n-gram) or with an LLM (Ollama, llama.cpp, Codestral, OpenAI-compatible, Gemini).

### Interface

- English and Spanish; follows the editor language.
- Requires Godot 4.6 or newer; tested on 4.6.3, 4.7.2 and 4.8-beta1.
