# How it works

[Home](Home.md) · [Español](../es/Como-funciona.md)

```
┌──────────────── Godot editor ────────────────┐
│  Dock / One-shot screen     Script Editor    │
│        │                          ▲          │
│  SessionController ── EditorSync ─┘          │
│     │       ▲                                │
│     │ ACP   │ MCP (HTTP, 127.0.0.1 + token)  │
└─────┼───────┼────────────────────────────────┘
      ▼       │
   Agent process (Claude Code, Antigravity…)
```

## The agent process and ACP

The agent runs as a child process of the editor. The harness talks to it over its stdin/stdout with the [Agent Client Protocol](https://agentclientprotocol.com) (JSON-RPC):

- `initialize` and `session/new` open a session in your project's folder;
- `session/prompt` sends what you write, plus a short harness context: the Godot version, the project, the mode and its rules;
- the agent streams back text, thoughts, tool calls, diffs and its plan, which the dock renders as they arrive;
- `session/request_permission` asks before acting, and the harness answers according to the [permission policy](Modes-and-permissions.md);
- `fs/read_text_file` and `fs/write_text_file` go through the editor, so open scripts and unsaved buffers are respected;
- `session/cancel` stops a turn (Esc).

The pipes are read on the editor's main thread, without threads, so reloading an addon script never crashes the editor.

The agent also gets the path of the running editor's binary, in `$GODOT` and in its instructions. When it runs Godot from the command line (`--headless`, `--import`, tests), it uses the same version as your editor, not another `godot` on your PATH.

## The MCP server: the editor tools

AnvilMcp starts an MCP server on `127.0.0.1`, never on another interface, with a Bearer token that changes on every start. The harness passes the server to the agent when the session opens. If an agent can't do MCP over HTTP, a stdio bridge run by the same Godot binary relays it.

Through it the agent calls the `godot.*` tools: read the scene tree, edit nodes, run the game, capture frames, read errors. See [Editor tools](Editor-tools.md). Each call passes through the permission policy first. Each tool also tells the client whether it only reads, can overwrite or delete, or reaches the internet; text from outside the harness (the game's output, scene texts, Asset Store pages) comes back inside an untrusted envelope; and a call longer than 2 seconds reports progress so the client keeps waiting. See [Editor tools → Details](Editor-tools.md#details).

## Two plugins

The editor tools and the agent are two separate plugins:

- **AnvilMcp** (`addons/anvil_mcp`, in [its own repository](https://github.com/dannroda/anvil-mcp)) is the MCP server with the `godot.*` tools. Without the harness it works the same with any agent that speaks MCP.
- **ForgeAgent** (`addons/forge_agent`) is the dock, the ACP client and everything else. It requires AnvilMcp: if it's missing, or its version is outside the range it accepts, it doesn't load and offers to download a compatible AnvilMcp release; if it's disabled, it enables it.
- `addons/anvil_mcp/common` is code both use. It comes inside AnvilMcp and is not a plugin.

The harness hooks into AnvilMcp inside the editor: each tab's permission cards, undo from the chat, @-mentions and the game chip come from there. If AnvilMcp is disabled, the harness lets go of it and takes it back when it's enabled again. A session opened in between gets the tools only when it's reopened.

### AnvilMcp with another agent

Tell the agent to read `addons/anvil_mcp/CONNECT.md` and connect: it explains the steps to any agent. For one-click setup, **Project → Tools → AnvilMcp: setup agents & doctor…** registers or updates the `godot` stdio MCP entry in Claude Code, Google Antigravity, Cursor, OpenCode and Codex (preserving sibling servers) and diagnoses the connection chain. A compact `● MCP · Ask / Auto` button in the editor bottom bar shows server status and pending project-tool approvals, and lets you switch external agents between **Ask** and **Auto** or open Setup & Doctor. While the editor is open, AnvilMcp keeps `.godot/anvil_mcp/connection.json` in the project (readable only by your user, and out of git and exports), with this start's address, a token of its own for outside agents and `mcpServers` entries ready to use. **Project → Tools → AnvilMcp: copy the MCP config** puts the stdio entry on the clipboard. Add it once, for your user: it works in every project.

The stdio entry runs a small bridge with the editor's Godot binary. The bridge looks up the open editors in a list each AnvilMcp keeps in the editor's data folder, and uses the newest editor of the project the agent runs in. So it keeps working after the editor restarts (the port changes, the token doesn't) and with several editors open, in one project or several. The `editors` tool lists them and switches to another one; outside a Godot project, with editors open in several projects, the agent has to pick one with it.

If the project has no editor open, the bridge starts an editor without a window the first time the agent calls a tool. That editor only answers the tools that read or diagnose; the others tell the agent to ask you to open the editor. When you open it, the tools move there and the windowless editor closes on its own. It also closes when the agent's session ends. It rewrites the project's editor layout when it starts, so the bridge saves the layout first and puts it back afterwards.

To change the token, delete `user://anvil_mcp/external_token` and restart the editor.

Without the harness, every tool that does more than read asks in an editor dialog: **Allow**, **Deny** or **Allow this kind of tool until the editor restarts**. If you don't answer in 5 minutes, it's denied. Read and diagnostic tools don't ask. Calls with that token ask in the dialog even when the harness is installed, because they belong to no tab.

## Keeping the editor in sync

Claude Code also writes files with its own tools, straight to disk. The harness catches that and updates the editor, so the "modified outside Godot" dialog doesn't appear:

- open scripts are updated in the Script Editor;
- open scenes without unsaved changes are reloaded;
- changes to `project.godot` (input actions, autoloads, main scene…) are applied to the editor's project settings, and the editor saves them.

A scene or script with unsaved changes is never overwritten: you get a conflict notice with the diff.

## Sessions and history

Every session is saved in `user://godot_agent/sessions/` once per turn, without images and with long results trimmed. **History** in the dock lists this project's sessions:

- if the agent supports `session/load` (Claude Code does), the session really resumes: the agent gets its context back;
- otherwise you see the conversation read-only, and writing starts a new session.

### Several sessions at once

**+** in the dock header › **New tab** opens another session in its own tab (the tab row shows up then), with its own agent, conversation and mode. Each agent can work on its own task in the same editor, and the harness keeps them from stepping on each other:

- **Files**: a file one session writes in its turn (with the agent's own edit tools or with the `godot.*` tools) is off limits to the others until that turn ends. Another session that tries is rejected, with the name of the session that holds it.
- **The game**: the session that ran the game keeps it until it stops. Another session's `run_scene` waits in line (up to a minute and a half), and the `godot.game_*` tools can't touch a game that isn't theirs.
- **A channel between them**: `godot.sessions` shows each agent the other sessions, what they're doing, the files they hold and who has the game. `godot.session_send` leaves a message for another session, which reaches its agent when its turn ends, as data and not as instructions; you approve each one, and never toward a session with more permissions.
- **What Claude Code gets from outside the chat**: when another Claude Code session sends it a message, or a background task it started finishes, Claude Code starts a turn on its own and the adapter only forwards the answer. The dock reads what started that turn from Claude Code's transcript of the session and shows it before the answer, as "✉ From opus-0" or "⚑ Background task finished", folded if it's long and kept in the history. For other agents, or when the transcript can't be found, the chat shows a notice instead.

The first tab is the main session: Review annotations and Remote Control use it, and it can't be closed (with other tabs open it shows a pin; to start over, use **+ → New session**). A One-shot run opens its own tab. The other tabs have the Ask, Review, Build and Auto modes, and the project's own project modes. Closing a tab ends its session.

**+** also offers **New tab in a separate copy (git worktree)**: the agent works in a copy of the project on a new branch (`agent/copy-<date>`), created next to the repo (`<repo>.godot-agent-copies/`) from your last commit, so uncommitted changes aren't in it. It doesn't touch the open editor: it edits files with its own tools and checks them with Godot headless, and the `godot.*` tools that edit the editor's project or run its game are rejected for it. When you close its tab, what it changed is committed to its branch and you choose: **Apply to the project** (as uncommitted changes, with `git apply`; if you changed the same files and it doesn't apply cleanly, the branch stays), **Keep the branch** or **Discard**. A copy without changes is removed on its own. **New tab from a GitHub issue…** asks for an issue URL or number (`#12`, from the `origin` repository), reads it with `gh` and opens such a copy with the agent, account and mode of the tab you were in (at least Build), already working on the issue. The issue's text and its last 10 comments reach the agent as data, not instructions.

Double-click a tab to rename it (leave it empty to go back to «Session N»). The name is also how the agents refer to that session, so two sessions can't share it. A dot on each tab shows its state: amber, with **⚠** in the name, while it waits for your permission (if it isn't in view, the editor also shows a notice); green while its agent works; blue when it finished a turn while you were in another tab (it goes away when you open it). With several tabs, a button next to them counts the ones waiting for you (**⚠ 2**, or a blue dot and **1** if they only finished a turn), lists them in its tooltip and takes you to the next one, those waiting for a permission or an answer first. The agent chip in the header shows the Claude Code account each session is signed in with.

## The plan quota

Claude Code reports the usage of your plan's windows (5 hours, weekly and, if your plan has one, the weekly limit of a single model such as Fable). The harness shows it, warns at 75 %, pauses One-shot at 90 % and, when the limit hits, blocks sending with a countdown until the window resets. It doesn't estimate the quota from tokens, doesn't call undocumented endpoints and doesn't read the agent's files. See [One-shot → quota](One-shot.md#plan-quota).

## The Agent Log

The bottom panel shows everything by channel:

- `proc`: the agent process;
- `acp`: protocol messages;
- `mcp`: tool calls;
- `fs`: file reads and writes through the editor;
- `perm`: permission decisions;
- `quota`;
- `cmp`: completion latencies;
- `state`: a session, the game launched by `run_scene` or a One-shot run changed state in a way the harness didn't expect. The change still happens; the line names both states.

Secrets (the MCP server's token, the keys the agent and the MCP servers take from the environment) are masked here, and also in the chat, on the permission and error cards, in the saved session history and in the One-shot report; what the agent writes or runs keeps the real value. It's the first place to look when something doesn't work: see [Troubleshooting](Troubleshooting.md).
