<img src="docs/images/banner-en.svg" alt="ForgeAgent: a coding agent inside the Godot editor" width="100%">

**English** · [Español](README.es.md)

![The Agent dock next to a 2D scene: the agent read the scene, edited a script and connected a signal through the editor tools](docs/images/en/overview.png)

**ForgeAgent** is an editor addon for Godot 4 (GDScript and C# projects) that connects a coding agent (Claude Code, Google Antigravity, or any agent that speaks [ACP](https://agentclientprotocol.com)) to the editor. Claude Code and Google Antigravity (through its CLI, `agy acp`) are the supported agents, tested with each release; any other agent from the ACP registry can be added, but isn't verified. You chat with the agent in a dock, and it can see and change your project through the editor's own tools:

- read scenes and scripts, the selection and the errors, and get a ranked map of the files related to what it's working on;
- edit nodes and properties, each change one undo step;
- run the game with simulated input, by time or by physics frame so a test plays the same every time, on a simulated device (a phone, a Steam Deck, another locale) or as several instances at once for multiplayer, and look at captured frames, also from another camera or angle (click one in the chat to see it full size);
- import 3D models (`.glb`, or `.gltf` with its files, such as a Blender export) after checking them, look at them in a 3D card in the chat you can orbit and zoom, and place them in the scene;
- bake navigation, lightmaps and occluders, and export with the project's own presets in a separate headless Godot;
- check its own work: each tool result brings the editor errors that appeared since the last call, validators check physics and TileMaps, and a **Playtest** answers passed, failed or could not test, with evidence ForgeAgent checks against what the agent really did (and a video if you want). A playtest that passes leaves a regression you can rerun without the agent (several times each, to catch flaky ones), with invariants checked on every frame and performance budgets; **Measure regressions** tells you how many small bugs they would catch, and a generated GitHub Actions workflow runs them on every push. In-game detectors catch NaN transforms, bodies out of the world, long falls, long frames and a HUD past its maximum, and the agent can use the game's menus, play turn by turn or run a script inside the game to react in the same frame;
- find the hottest GDScript functions of a run (calls, times, and whether they're typed) to pick what to optimize and measure the change. Godot doesn't give this data to plugins, so it's read through an internal editor API that a future Godot version may change (the tool then says so). The profiler also slows every call, so the times are for comparing functions with each other. For a game that is slow because of rendering or physics, or that leaks nodes, it measures frame time, draw calls, physics and orphan nodes instead;
- debug the game with the script debugger: set breakpoints, read the call stack and variables where it stopped, and step;
- review code and leave findings in the Script Editor, and ask another agent for a read-only second opinion on a turn or a plan;
- follow each project's own way of working: project modes that limit what the agent may write, recipes, checks after each turn, hooks, rules by file and the project's own GDScript tools, all shared through git and approved on each machine before anything runs;
- work on C# projects with Godot .NET: it compiles with `dotnet build` and gets the errors by file and line, creates `.cs` scripts, and inline completion works in `.cs` files too;
- build, test and install a project's GDExtension (godot-cpp or gdext): new builds are tested in a separate headless Godot, so a crash doesn't take the editor down, and are loaded with an editor restart under a crash supervisor that rolls back a build that crashes on start. Tested on Linux; Windows and macOS are not verified yet;
- use the MCP servers of other programs (Blender, a database…), set up in Settings with their own permissions;
- find, install and enable Godot addons from the [Asset Store](https://store.godotengine.org) (the agent can suggest them too);
- manage Claude Code's plugins, marketplaces, MCP servers and skills from the **Extensions** window, with Godot skills one click away, and share a skill with every agent (Google Antigravity, Codex…) in one click;
- start from a GitHub issue: a new tab works on it in a separate copy of the project, and when you close it you can push, open a pull request and have the agent keep fixing it (failing checks, conflicts, review comments) until it can be merged. It never merges;
- try variants in parallel ("three versions of the jump"): each one works in its own tab and copy of the project, and the project's saved regressions judge them;
- review a turn's changes one at a time with **Keep** and **Reject**, or comment on any line and send the comments to the agent; mention `@changes`, `@commit:<sha>` or `@terminal:<id>` to give it the uncommitted diff, a commit or a terminal's output;
- work in several sessions at once, one per dock tab, each with its own agent and account: for example Claude Code with your personal account in one tab and your work account in another, or Google Antigravity next to Claude Code. Sessions don't step on each other: a file one is editing in its turn is off limits to the rest, and the game runs for one at a time. When a plugin or a setting needs an editor restart, the agent can ask for one with a reason you see first, and the tabs come back with their sessions. A colored dot on each tab says which one is waiting for you, working or finished, each turn's changes tell apart what another session wrote meanwhile, and the header shows what the session costs when the agent reports it;
- open the same sessions in a separate window outside the editor (experimental, **⋯ → Open in a separate window**), with a sidebar of sessions, their agent, account, mode and state, and what each account changed and cost.

It has five modes: **Ask**, **Review**, **Build**, **Auto** (Build that runs the shell commands your rules allow without asking) and **One-shot**, plus **Plan** to get a plan to approve before building. Plan, Build and Auto are buttons in the composer; the rest are under **More ▾**, plus the [project modes](docs/wiki/en/Modes-and-permissions.md#project-modes) a project defines. One-shot pursues a whole goal ("a 2-player Pong with score") with a plan, budgets, git checkpoints and playtests.

- Two plugins: <img src="docs/design/branding/logos/forge_agent_tile.svg" alt="" width="18" height="18"> **ForgeAgent** (the dock, the agent client) and <img src="docs/design/branding/logos/anvil_mcp_tile.svg" alt="" width="18" height="18"> **AnvilMcp** ([its own repository](https://github.com/dannroda/anvil-mcp): the MCP server with the `godot.*` editor tools, including atomic `godot.batch` edits, a `● MCP · Ask / Auto` status indicator in the editor bottom bar, and **Project → Tools → AnvilMcp: setup agents & doctor…**). AnvilMcp works with any agent that speaks MCP; ForgeAgent requires AnvilMcp and offers to install it. See [How it works → Two plugins](docs/wiki/en/How-it-works.md#two-plugins).
- 100 % statically typed GDScript: no GDExtension, no dependencies.
- Editor-only: nothing from the addon ends up in an exported game.
- ForgeAgent never merges, never pushes on its own (the one exception is **Push and open a PR**, off by default, which you choose when closing a separate copy), never writes keys into the project, git or `EditorSettings` (profiles store only `$VARIABLE` or `secret:NAME` references; keys saved in the local vault live outside the project with `0600` permissions) and never reads the agent's credentials (to label accounts it reads only the email Claude Code keeps in its configuration). It has no telemetry: what you share goes to the agent you choose and its provider. Text from outside the harness (the game's output, scene texts, Asset Store pages) reaches the agent in an envelope marked as untrusted data, not instructions. Details in [PRIVACY.md](PRIVACY.md); to report a vulnerability, [SECURITY.md](SECURITY.md).
- The interface is in English and Spanish (it follows the editor language; you can change it in Settings).
- The chat renders the agent's Markdown: tables, lists, quotes, and code blocks with highlighting and a copy button.

> Status: the milestones of [`GODOT_AGENT_HARNESS_SPEC.md`](GODOT_AGENT_HARNESS_SPEC.md) (M0–M8c) and the work added later (playtesting included) are implemented; the newest parts are still under review. Still to verify by hand: Windows, macOS and a few Antigravity details. Progress and how each part was verified: [`docs/progress.md`](docs/progress.md). Design decisions: [`docs/decisions.md`](docs/decisions.md). Both are in Spanish.

## Documentation

The [wiki](docs/wiki/en/Home.md) explains how ForgeAgent works and how to use each part:

- [Getting started](docs/wiki/en/Getting-started.md): install, sign in, first conversation.
- [How it works](docs/wiki/en/How-it-works.md): the agent process, ACP, the MCP server and how the editor stays in sync.
- [Modes and permissions](docs/wiki/en/Modes-and-permissions.md): the modes and project modes, plans, checks, hooks, recipes, rules by file, a turn's changes, the permission matrix.
- [Editor tools (MCP)](docs/wiki/en/Editor-tools.md): every `godot.*` tool and the project's own tools.
- [One-shot](docs/wiki/en/One-shot.md): plan, spec, budgets, checkpoints, quota, switching accounts, report.
- [Review](docs/wiki/en/Review.md): findings, playtests and regressions.
- [Inline completion](docs/wiki/en/Inline-completion.md), local or with an LLM.
- [Settings and profiles](docs/wiki/en/Settings.md): where everything is stored, agent profiles, one account per tab, export and updating.
- [Troubleshooting](docs/wiki/en/Troubleshooting.md): known limitations by Godot version.

## Requirements

- **Godot 4.7 or newer.** Tested on 4.7.2, 4.8-stable and Godot .NET 4.7.2. The dock supports Godot 4.7.x and 4.8.x; the separate window targets the newest stable Godot.
  Known issue on Godot 4.7.2: saving a scene with preview (Ctrl+S) can make the engine print `Condition "p_I->data != this" is true` (`list.h`); in a project without the addon it appeared on every save. In sessions where an agent was changing the project, the editor sometimes crashed right after such a save. That crash was never seen without the addon; that it comes from the same engine error is likely but not confirmed. The addon's own saves skip the preview, but Ctrl+S belongs to the editor. Godot 4.8-beta2 and 4.8-beta3 still print the error; 4.8-beta2 didn't crash in 12 runs.
- **For C# projects**, the .NET version of Godot and the .NET SDK (`dotnet`).
- **An ACP agent.** For Claude Code:
  - Node.js with `npx`. The default profile runs `npx -y @agentclientprotocol/claude-agent-acp`;
  - a Claude Code account: the one `claude` already uses on your machine, one you sign in to from the dock, or an API key (saved in the local vault outside the project or via an environment variable, configured from **Settings → Agents → + By API key…**). With several accounts (one configuration folder each, such as `~/.claude-profiles/work`), each dock tab picks its own from the agent menu.
- **git**, only for One-shot checkpoints.
- Linux. macOS and Windows should work but haven't been verified yet.

## Install

1. Download `forge-agent-vX.Y.Z.zip` from the [latest release](https://github.com/dannroda/forge-agent/releases/latest) (up to 0.7.0 it was called `godot-agent-harness-vX.Y.Z.zip`) and `anvil-mcp-vX.Y.Z.zip` from [AnvilMcp's releases](https://github.com/dannroda/anvil-mcp/releases), and unzip both into your project, so that `addons/forge_agent/` and `addons/anvil_mcp/` end up in its `addons/` folder. If you install only ForgeAgent, it offers to download a compatible AnvilMcp when you enable it. With [godot-manager](https://github.com/dannroda/godot-manager): `godot-manager plugins add github:dannroda/anvil-mcp` and `godot-manager plugins add github:dannroda/forge-agent`. From a clone of this repository (`git clone --recurse-submodules`: AnvilMcp is the submodule `addons/anvil_mcp`), copy those two folders instead; don't copy `addons/godot_agent_dev/`: it's this repository's test plugin.
2. **Project → Project Settings → Plugins**: enable **AnvilMcp** and **ForgeAgent**.
3. Three surfaces appear:
   - the **Agent** dock (right side);
   - the **Agent Log** bottom panel;
   - the **One-shot** screen (top bar, next to 2D/3D/Script).
4. In the dock, **Add** one of the suggested agents: with Claude Code, that starts the session (the first time, `npx` downloads the adapter, which can take a minute). Or set one up in Settings → Agents and click **Start session**.

New versions show up as a notice in the dock, with **Update** (see [Updating the addon](docs/wiki/en/Settings.md#updating-the-addon)).

The addon writes nothing to `project.godot`. The one exception is a temporary playtest autoload, added only while ForgeAgent runs the game.

## Quick start

Open the **Agent** dock (the session starts after **Add**, or with **Start session** once you have an agent) and pick a mode with the buttons at the left of the composer (**Plan**, **Build**, **Auto**, and **More ▾** for the rest).

### Ask and Build

**Ask** answers questions about the project: "How many nodes does Main.tscn have?". The agent reads the scene with the editor tools; it can't change anything in this mode.

**Build** changes the project: "Add a wave counter to the HUD". The chat shows the agent's plan, every tool it calls (the `godot.*` ones work through the editor) and the diff of each file. Scene edits show up in the scene tree right away, and Ctrl+Z undoes each one.

<img src="docs/images/en/chat.png" alt="A Build conversation: the plan, five tool calls, the diff of spawner.gd and the agent's answer" width="360">

After a turn, a script the agent changed shows each change in the Script Editor's gutter: **✓** keeps it and **✗** undoes just that change. See [Changes of each turn](docs/wiki/en/Modes-and-permissions.md#changes-of-each-turn).

![spawner.gd in the Script Editor with two changes from the agent's last turn, each with ✓ and ✗ in the gutter, and the status bar saying 2 to review](docs/images/en/turn-marks.png)

### Plan first

Write what you want and press **Plan** (or type `/plan …`): the agent answers with a plan to approve, with playable acceptance criteria ("WHEN an asteroid hits the ship, THE GAME SHALL show the game over screen"). With **Verify the criteria by playing** checked, **Approve and build** builds it and then an agent plays the game once per criterion; what fails goes back to the agent to fix. See [Approving the agent's plan](docs/wiki/en/Modes-and-permissions.md#approving-the-agents-plan).

<img src="docs/images/en/plan.png" alt="A plan card ready to build: the plan for a game over screen with two acceptance criteria, Verify the criteria by playing (2) checked, and the Approve and build, Edit, Keep planning and Second opinion buttons" width="360"> <img src="docs/images/en/plan-verified.png" alt="The same plan approved: each criterion marked ✓ after its playtest, followed by the build turn" width="360">

### Permissions

Each action that changes something asks first, in a card in the chat: allow it once, for the rest of the session, or deny it. **Settings → Permissions** sets what each mode allows, asks or denies, per group of tools.

<img src="docs/images/en/permission.png" alt="A permission card in Build mode for a git commit the agent wants to run, with the Allow once, Deny and Deny with reason buttons" width="360">

![The permission matrix in Settings: one row per group of tools, one column per mode](docs/images/en/settings.png)

### Project modes

A project mode is a `.json` file in `res://agent_modes/` that names a way of working ("Level design", "Shaders", "Tests only") on top of a fixed mode, and can only take permissions away: which files the agent may write, and the shell. It shows in the composer's mode selector under **Project modes**. The agent can also propose a switch with `godot.request_mode`; you decide with a card that warns when the target can do more without asking. See [Project modes](docs/wiki/en/Modes-and-permissions.md#project-modes).

<img src="docs/images/en/modes.png" alt="The composer's mode buttons Plan, Build and Auto, with More ▾ open: Ask, Review and One-shot, then under Project modes Level design (Build), Shaders (Build) and Tests only (Auto), with Level design picked" width="360"> <img src="docs/images/en/mode-request.png" alt="The agent asks to switch from Ask to Level design (Build): the card says what the mode edits, warns with More permissions that it can edit files, quotes the agent's reason and offers Switch to Level design (Build) and Stay in Ask" width="360">

### Review

**Review** a folder or a set of files: the agent reads them without changing anything, and each finding shows up as a mark in the Script Editor, with **Apply fix**, **Ask** and **Dismiss**. **Fix in Build mode** hands every finding to the agent.

![A review finding in the Script Editor: get_node on every frame, with the suggested fix and the Apply fix, Ask and Dismiss buttons](docs/images/en/review.png)

### One-shot

Pick **One-shot** in the dock, write the goal in the **One-shot** screen (top bar, next to 2D/3D/Script) and start. The agent plans, builds, playtests and leaves every step as a git checkpoint on its own branch. See [One-shot](docs/wiki/en/One-shot.md).

The screenshots come from `tests/docs_shots.sh`, with a fake agent and the demo scene in `tests/docs_demo/`.

## Development

```sh
G=/path/to/godot   # 4.7.2 or 4.8
$G --headless --path . --import
$G --headless --path . --script tests/run_all.gd            # unit tests
$G --headless --path . --script tests/acp_session_check.gd  # ACP against the fake agent
$G --headless --path . --script tests/oneshot_check.gd      # One-shot loop
tests/run_in_xvfb.sh $G --godot-agent-cycle-test             # editor in Xvfb: enable/disable 5 times without leaks
```

The interface text is written in English in the code, wrapped in `I18n.t("…")`. Translations live in `addons/anvil_mcp/common/i18n/<language>.po`, shared by both plugins; `tests/unit/test_i18n.gd` fails if a text has no Spanish translation. What the agent reads (prompts, tool descriptions and results) is English only.

### CI and releases

- **CI** (`.github/workflows/ci.yml`): on every push to `main` and every pull request, the unit tests, the ACP check, the One-shot check, the saved playtest regressions (from the command line) and the plugin enable/disable cycle run headless on Godot 4.7.2 and 4.8-stable. On the same versions, an editor under Xvfb runs the game checks (`--godot-agent-run-test`), Review (`--godot-agent-review-test`), the notice for an error in a game you run by hand (`--godot-agent-run-error-test`), the script debugger tools (`--godot-agent-debug-test`) and editor ↔ disk sync (`--godot-agent-external-test`). The C# tests run on Godot .NET 4.7.2.
- **Release** (`.github/workflows/release.yml`): run it by hand from **Actions → Release → Run workflow**, choosing `patch`, `minor`, `major` or an exact `X.Y.Z`. It verifies that the latest push CI on `main` passed (waiting if it is still running), bumps `version` in `addons/forge_agent/plugin.cfg`, commits "Release vX.Y.Z" to `main` with the tag `vX.Y.Z`, moves the **Unreleased** section of [`CHANGELOG.md`](CHANGELOG.md) under the new version, and publishes a GitHub release with `forge-agent-vX.Y.Z.zip` and that section as notes. The changelog and the release are in English: add an entry under **Unreleased** with each change (the release fails if it's empty).
- **AnvilMcp** is the submodule `addons/anvil_mcp` ([dannroda/anvil-mcp](https://github.com/dannroda/anvil-mcp)), with the shared library in `addons/anvil_mcp/common/`. Change it there, test it here (CI runs with the submodule's commit), and release it from that repository; then move the submodule to the released commit. ForgeAgent accepts the AnvilMcp versions in `ANVIL_VERSIONS` (`addons/forge_agent/anvil_installer.gd`).
- ForgeAgent's version is in `addons/forge_agent/plugin.cfg` (the ACP `clientInfo` reads it); AnvilMcp's, in its `plugin.cfg` and `common/version.cfg` (the MCP `serverInfo`).

The task board lives in `compass/` ([`docs/tareas.md`](docs/tareas.md) is its export).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md): how to report a bug, set up the repository, run the tests and send a pull request.

## License

[MIT](LICENSE) © Daniel Rodriguez Aires
