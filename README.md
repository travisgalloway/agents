# agents

Configuration, skills, subagents, rules, hooks, and scripts for coding agents, shared between machines and readable by other people.

> **Current status (as of Nov 2026):** **Antigravity (`antigravity/`)** is my primary daily driver and receives all active development. The **`claude/`** skills, hooks, and configuration are **stale** and kept for historical reference only. `gemini/` is reserved for non-plugin Gemini CLI configuration.

## Layout

| Path | Status | Holds |
|---|---|---|
| `antigravity/` | **Active (Primary)** | Native Antigravity `workflow-suite` plugin: 24 skills, 6 model-independent subagents, 7 rules, 3 hook groups (`hooks.json`), 24 scripts (including `subagent-watchdog.sh`, `run-with-timeout.sh`, `run-local-ci.sh`, `wait-pr-checks.sh`, `ship-branch.sh`, `install-hooks.sh`), templates, and 5 test suites (`antigravity/tests/`). |
| `AGENTS.md` | **Active** | Repository-level agent guide noting `claude/` is archived and Antigravity CLI + Gemini Chat are active. |
| `install/antigravity.sh` | **Active (Primary)** | Installs `antigravity/` into `~/.gemini/config/plugins/workflow-suite`, merges `hooks.json` into `~/.gemini/config/hooks.json`, and supports `install`, `capture`, `diff`, and `uninstall`. |
| `openspec/` | **Active** | OpenSpec main specifications (`openspec/specs/`) and archived change history (`openspec/changes/archive/`) for this repository. |
| `templates/` | **Active** | Starter hybrid CI workflow (`templates/ci-hybrid-workflow.yml`, synced with `antigravity/templates/ci-hybrid-workflow.yml`). |
| `claude/` | **Stale (Legacy)** | Older mirror of `~/.claude` skills, hooks, and agents. No longer updated since moving to Antigravity in Nov 2026. |
| `install/claude.sh` | **Stale (Legacy)** | Installer for the legacy `claude/` mirror (`install`, `capture`, `diff`, `uninstall`, `plugins`). |
| `install/install-hooks.sh` | **Stale (Legacy)** | Legacy git-hook shim installer pointing at `~/.claude/git-hooks` (for Antigravity, use `antigravity/scripts/install-hooks.sh`). |
| `install/claude-plugins.txt` | **Stale (Legacy)** | Marketplace plugin list from the legacy Claude Code setup. |
| `docs/` | **Reference (Legacy)** | Legacy Claude Code catalog ([docs/claude-catalog.md](docs/claude-catalog.md)), workflow notes ([docs/claude-workflow.md](docs/claude-workflow.md)), and third-party skill list ([docs/vendored-skills.md](docs/vendored-skills.md)). |
| `gemini/` | **Reserved** | Reserved for non-plugin Gemini CLI configuration. See [gemini/README.md](gemini/README.md). |

## Antigravity (`workflow-suite` Plugin)

The `antigravity/` directory is a complete Antigravity plugin (`antigravity/plugin.json`) built around single-branch E2E delivery, OpenSpec multi-change orchestration, model-independent capability-tier routing (`Model: "inherit" | "flash" | "pro"`), changed-file-scoped local CI, and autonomous workflow safety rails:

- **Skills (`antigravity/skills/`)**:
  - **Delivery & Spec Pipelines**: `/work`, `/backlog`, `/work-spec` & `/backlog-spec` (parse issues, cluster related tasks into ordered cohesive OpenSpec changes, and run `propose → apply → adversarial QA & workflow docs → code-review → sync & archive` per change), and `/automerge`.
  - **Verification & Audits**: `/qa`, `/code-review`, `/ci`, `/reviews`, `/audit`, `/closure-audit`, `/api-audit`, `/design-audit`, `/requirements-audit`, `/ux-audit`, `/ui-polish`.
  - **Daily Git & Workspace Hygiene**: `/commit`, `/pr`, `/feature-closure`, `/deslop`, `/reap`, `/status`, `/sync`, `/work-clear`.
- **Subagents (`antigravity/agents/`)**: 6 model-independent subagents (`work-scout`, `work-plan`, `work-exec`, `remediator`, `code-reviewer`, and `debugger`) — all declaring `model: inherit` and routed via `invoke_subagent`'s native `Model` tier (`inherit` / `flash` / `pro`).
- **Hooks & Hang-Prevention Guards (`antigravity/hooks.json`, `antigravity/scripts/`)**:
  - `pre-run-command.sh` + `run-with-timeout.sh`: blocks `--no-verify` / `SKIP_*` bypasses and out-of-repo worktrees, automatically injects `CI=true` on JS/TS unit test runners (including monorepo `pnpm --filter` / `pnpm exec vitest` / `npx vitest`, while excluding `playwright test` and `test:e2e`) to prevent Vitest/Jest watch-mode hangs, and enforces hard wall-clock timeouts with full process-tree cleanup.
  - `subagent-watchdog.sh`: zero-LLM-turn background liveness watchdog for long-running autonomous workflows that monitors subagent transcripts and task logs, fast-detects interactive watch-mode prompts (`SUBAGENT_STUCK_WATCH_MODE`), alerts on stalls (`SUBAGENT_STALLED`) or max-runtime ceilings (`SUBAGENT_TIMEOUT`), and supports `--once` synchronous checks.
  - `pre-manage-polling.sh`: prevents tight polling loops and premature subagent kills while allowing immediate kill and same-turn retry once `subagent-watchdog.sh` flags a stall.
  - `session-start.sh` & `stop-guard.sh`: worktree pin re-anchoring (`/work-clear`), active-workflow continuation guards, and orphan process reaping.

### Installing Antigravity on a new machine

```bash
git clone git@github.com:travisgalloway/agents.git ~/github/agents
cd ~/github/agents
bash install/antigravity.sh install --dry-run   # preview links and hook sync
bash install/antigravity.sh install             # symlink plugin + sync hooks.json + validate
bash antigravity/tests/run-all.sh               # run all 5 plugin test suites
```

To wire a repository (or global git config) into the Antigravity pre-commit / pre-push gates:

```bash
bash ~/.gemini/config/plugins/workflow-suite/scripts/install-hooks.sh [repo-path | --global]
```

The installer links tracked files into `~/.gemini/config/plugins/workflow-suite` (creating real directories so directory walkers discover every skill, agent, rule, and script), merges `antigravity/hooks.json` into `~/.gemini/config/hooks.json`, backs up any overwritten file to `~/.gemini/backups/workflow-suite-<timestamp>/`, and runs `agy plugin validate --strict`.

| Command | Effect |
|---|---|
| `install/antigravity.sh install` | Symlinks `antigravity/` into `~/.gemini/config/plugins/workflow-suite` and syncs global hooks (pass `--copy` for detached copies). |
| `install/antigravity.sh diff` | Reports drift on every tracked file. Exits non-zero if any is found. |
| `install/antigravity.sh capture` | Pulls edits from rendered files back into the repository. |
| `install/antigravity.sh uninstall` | Removes managed files and unregisters the plugin's hook entries from `~/.gemini/config/hooks.json`. |

> **Note on linked installs:** By default, files in `~/.gemini/config/plugins/workflow-suite` are symlinks into this clone, so `git pull` deploys updates immediately to the next session. Pass `--copy` if you prefer explicit installs.

## Legacy / Stale: Claude Code (`claude/`)

> **Stale notice:** I switched to Antigravity as my primary daily driver in **Nov 2026**. The skills, agents, hooks, and docs under `claude/` and `docs/claude-*.md` are **stale** and no longer actively maintained.

If you are inspecting or installing the legacy Claude Code configuration for reference:

- Read `claude/settings.json` before installing: it disables `skipDangerousModePermissionPrompt` and `skipAutoPermissionPrompt`, uses a broad allowlist (`Bash(xargs:*)`, `Bash(git:*)`), declares `permissionMode: bypassPermissions` on four subagents, and symlinks live hooks into `~/.claude`.
- See [docs/claude-catalog.md](docs/claude-catalog.md) and [docs/claude-workflow.md](docs/claude-workflow.md) for the legacy layout, and [docs/vendored-skills.md](docs/vendored-skills.md) for third-party skills.

```bash
bash install/claude.sh install --dry-run
bash install/claude.sh install
bash install/claude.sh plugins
```

## What is deliberately not here

Runtime state is excluded and blocked by name in `.gitignore`: `.agents/` run state, `.worktrees/`, transcripts, background job state, caches, telemetry, and per-session rosters. That material carries private repository names and account identifiers and is never configuration.

## License

MIT. See [LICENSE](LICENSE).
