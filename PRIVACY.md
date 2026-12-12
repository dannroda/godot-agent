# Privacy and data use

**English** · [Español](PRIVACY.es.md)

Godot Agent Harness is an editor addon. It has no server, no account and no telemetry. It doesn't send your project anywhere on its own: the agent you choose does, to its provider and under that provider's terms. This page lists what goes where, what stays on your computer, and how to delete it.

## What the agent receives

The agent (Claude Code, Codex, Google Antigravity or another ACP agent) runs on your computer as a separate program and talks to its own provider (Anthropic, OpenAI, Google…). Everything it receives can reach that provider:

- what you write in the dock and what you attach: files, scene nodes, images, captures of the game or the editor;
- the context the dock adds to a prompt: the open scene and the selected nodes (you can remove them before sending);
- what it reads with the `godot.*` tools: scenes, scripts, project settings, editor and game errors, the Output panel, frames of the running game;
- the harness's instructions: project name and folder, Godot version and the path of the editor's binary;
- everything the agent reads on its own with its own tools (files, shell commands), as allowed by the permissions you set.

How the provider stores or uses that data is set by the provider and your account with it, not by the harness. See their policies: [Anthropic](https://www.anthropic.com/legal/privacy), [OpenAI](https://openai.com/policies/privacy-policy/), [Google](https://policies.google.com/privacy).

Remote Control (Claude Code) shares the session through claude.ai, with your Claude account. It's off until you turn it on.

## Connections the addon makes itself

| When | Where | What is sent |
|---|---|---|
| Editor start, once a day (Settings → General → *Check for a new version when the editor opens*) | `api.github.com` (this repository's releases) | A request for the release list. No project data. Updating downloads the zip from GitHub. |
| You open the ACP registry or add an agent from it | `cdn.agentclientprotocol.com` and the agent's download URL | A request for the list and, when you add one, its download (checked against the registry's sha256 when it has one). |
| You search, look at or install an addon from the Asset Store | `store.godotengine.org` | Your search and your Godot version. |
| Inline completion with an LLM (optional, off by default) | The endpoint of the LLM profile you configure | The code around the cursor and a summary of the project (node paths, classes, autoloads, input actions). The local presets (Ollama, LM Studio, llama.cpp) use `127.0.0.1`; remote ones (Mistral, Gemini) need a key and send the code to that provider. |
| You import review comments from a GitHub PR, or push a separate copy as a PR | GitHub, through your `gh` CLI and its login | What `gh` sends for those commands. |
| MCP servers you add in Settings | Those servers | What the agent sends to their tools, with their own permissions. |

The local inline completion (the default) never leaves the editor.

## The editor's MCP server

The addon's MCP server listens only on `127.0.0.1`, with a token that changes every time the editor starts, so other computers can't reach it. The token is masked wherever it could show (see [Secrets](#secrets)). A small shim for agents that use MCP over stdio lives in `user://godot_agent_mcp_shim/`; the agent gets the token through that shim or in the session's MCP configuration, because it needs it to call the editor.

## Secrets

The harness treats these values as secrets (8 characters or more): the MCP server's token (and the one each dock tab gets); in the agent's profile, the environment variables whose name looks like a secret (`key`, `token`, `secret`, `password`, `passwd`, `auth`…), whether written in, taken from a `$VARIABLE` or loaded from a local `secret:NAME` vault entry; the agent's API key variable (`ANTHROPIC_API_KEY` for Claude Code, `GEMINI_API_KEY` for Antigravity) when it is set in the editor's environment, since the agent inherits that environment (other variables of your shell that the agent inherits are not known to the harness, so they are not masked); and, for the MCP servers you add, every environment or header value taken from a `$VARIABLE`, whatever its name. Wherever one of them could show, `«secret»` appears instead: in the Agent Log, in the chat (what the agent says, its tool results, the diffs and commands on the permission cards), on the error cards and the status tooltip, in the session history on disk, and in the One-shot activity, report and saved runs. A session saved before a secret was registered is masked when you reopen it.

Two things are not masked, on purpose. What the agent writes or runs carries the real value: a file it writes or a command it starts would break with `«secret»` in it (what shows of that write or command in the chat is masked anyway). And the forms and sign-in links the agent sends as requests for you to answer stay as they are, because they have to keep working (a link inside a message of the agent is masked like the rest of the message). The agent itself receives the token and the keys, and what it does with them is its own business: see its documentation. What you type yourself is kept as you typed it, in the chat and in the session history: don't paste keys into the chat.

## What is stored on your computer

`user://` is the project's folder in the editor's user data (on Linux, `~/.local/share/godot/app_userdata/<project>/`).

| What | Where | Notes |
|---|---|---|
| Session history (the conversations, to reopen them) | `user://godot_agent/sessions/` | The last 100 sessions. Captures are not saved; long texts are trimmed; secrets are masked before writing. |
| Prompts you sent (↑ in the composer) | `user://godot_agent/prompt_history.json` | |
| One-shot runs | `user://godot_agent/oneshot/` | The last 20. Secrets are masked. |
| Addon updates and Asset Store downloads in progress | `user://godot_agent/update/`, `user://godot_agent/assets/` | Backups of the previous addon version stay in `update/`. |
| Agent profiles, MCP settings, completion settings, language | Editor settings, prefix `godot_agent/` | Profiles reference `$VARIABLE` or `secret:NAME`, never literal keys (Settings rejects a literal value in a variable named like a secret). |
| Local API keys (optional, when you choose **Local vault** in **+ By API key…**) | The editor's data folder, `godot_agent/secrets/<NAME>.key` | Outside the project (never committed to git, never exported with Settings). Restricted to your user (`0600` file, `0700` folder on Unix). |
| Agents downloaded from the ACP registry | The editor's data folder, `godot_agent/agents/` | Shared by all projects. |
| Project permissions, rules, budgets, MCP servers of the project | `res://addons/forge_agent/config/project_config.tres` | Part of the project: commit it or not, as you prefer. No keys. |
| What you save with `/remember` (or from the Memory tab) | A section between `<!-- godot-agent:remembered -->` markers in the active agent's instructions file (`CLAUDE.md`, `AGENTS.md`, `GEMINI.md`…) | Part of the project. The rest of the file is not touched. |
| Turn reports, playtest videos and frames, what playtests learned about the game (notes, scripts, saved regressions, findings marked not a bug), One-shot spec and progress, installed-asset list | `res://.godot_agent/` | Inside the project. Never exported with the game. |
| Snapshots of each turn, to show what changed and go back | git refs `refs/godot-agent/turns/*` in the project's repository | Local refs: they are not pushed unless you push them yourself. The last 60 per session. |
| What started a turn outside the chat (a message from another Claude Code session, a finished background task) | Read from the end of Claude Code's own transcript (`<account folder>/projects/…/<session>.jsonl`) and saved in the session history | Read on your computer only, from the last 256 KB of that file, when Claude Code answers something the dock didn't send. Secrets are masked like the rest of the history. |
| Agent Log | Memory only, unless you turn on saving | Up to 2000 entries, cleared when the editor closes. With **Also save the Agent Log to disk** (Settings → Advanced, off by default) each entry is also written to `user://godot_agent/logs/`, without the raw protocol message (which carries the conversation text), one file per editor start, the 5 newest kept. The **Save** button in the Agent Log writes it to a file you choose. Secrets are masked. It leaves your machine only if you copy or send it. |
| Diagnostic report (**Copy diagnostic report…**) | Nowhere: built when you open it | It goes to the clipboard only when you press **Copy**, after you see it. Only values from fixed lists (versions, operating system, agent adapter, connection state, failure category, counts of MCP tool calls): no paths, file names, conversation text, email or account. |

## What the harness never does

- It never writes API keys into the project, git or `EditorSettings` (keys saved in the optional local vault stay in `<editor_data_dir>/godot_agent/secrets/` with `0600` permissions) and never reads the agent's credential files. To show which account an agent uses, it asks the agent's own CLI (for Claude Code, `claude auth status`), and the plan quota the same way (`claude -p /usage`, local, no tokens, no session saved); the email appears in the dock but is not written to the log. To label the accounts in the agent menu, it reads only the email from Claude Code's `.claude.json` in each configuration folder (never `.credentials.json` or tokens). The **Memory** tab of Extensions also reads Claude Code's memories of this project: only the `.md` files in `<configuration folder>/projects/<this project's path>/memory/` of the active tab's account, nothing else from that folder, and only when you open that tab, never in the background. Deleting one from there moves it to the system trash (after asking) and removes its line from that folder's `MEMORY.md`. Those memories are shown, not sent to the agent.
- It never merges in git, and never pushes on its own. The one exception is **Push and open a PR**: off by default (Settings, «Offer to push and open a GitHub pull request when closing a separate copy»), and only when you choose it while closing a separate copy. It pushes that copy's branch to `origin` and opens the pull request with `gh`. If you choose **Push, open a PR and keep fixing it** instead, it also reads that pull request's checks, reviews and comments with `gh` every 90 seconds and pushes the agent's fixes to the same branch until the pull request is merged or closed, or you close the tab.
- It never sends analytics or usage data.
- Nothing from the addon ends up in an exported game.

## Deleting your data

- Conversations: delete them one by one from the session history in the dock, or remove `user://godot_agent/sessions/`.
- Everything the addon keeps for a project: remove `user://godot_agent/` and `res://.godot_agent/`.
- Turn snapshots: `git for-each-ref --format='%(refname)' refs/godot-agent/ | xargs -n1 git update-ref -d`.
- Downloaded agents: remove `godot_agent/agents/` from the editor's data folder.
- What the agent's provider kept: ask the provider, with the account you used.

Security problems: see [SECURITY.md](SECURITY.md).
