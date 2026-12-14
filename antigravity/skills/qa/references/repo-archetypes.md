# Repo Archetype Detection & QA Stack Playbook

Inspect manifests, config files, and directory signatures before selecting verification tools. A single repository may match multiple archetypes (e.g., a full-stack monorepo with Web UI + Backend API + CLI); activate every matching layer scoped to the changed or targeted surface.

---

## 1. Archetype Detection Matrix

| Archetype | Detection Signatures | Primary E2E Flow Runner | Contract, Fuzz & Resilience Checks |
|---|---|---|---|
| **Web UI / Full-Stack** | `playwright.config.*`, `cypress.config.*`, `next.config.*`, `vite.config.*`, `nuxt.config.*`, `svelte.config.*`, `app/`, `src/pages/` | **Playwright CLI** (`npx playwright test --reporter=line,json` or `playwright-cli`), Cypress, or repo browser E2E runner using semantic locators (`getByRole`, `getByLabel`, `getByText`) | Desktop (`1440px`) + mobile (`375px`) layout/overflow; `axe-core` serious/critical violations; console & network 4xx/5xx monitoring; 5-state UI completeness (loading, empty, error, filtered, populated); persistence across reload |
| **Backend API / Microservice** | `openapi.*`, `swagger.*`, `*.graphql`, `*.proto`, FastAPI/Django/Flask, Express/Fastify/Hono, Gin/Echo/net-http, Axum/Actix, Rails routes, `docker-compose*` | Multi-step HTTP/gRPC workflow tests (`pytest` + `TestClient`/`httpx`, `go test`, `vitest`/`supertest`, `cargo test`) against real backing stores (**Testcontainers** or ephemeral local DB) | **Schemathesis** (`schemathesis run` or `uvx schemathesis run` with stateless + stateful phases) for OpenAPI/GraphQL; **Pact** consumer/provider contract verification; idempotency, retry, authZ & tenant isolation checks |
| **Native Apple / Mobile / Desktop** | `*.xcodeproj`, `*.xcworkspace`, `Package.swift`, `ios/`, `android/`, `.maestro/`, `pubspec.yaml`, `app.json` (Expo/RN) | **XCUITest / Swift Testing** + `device-interaction` MCP (Apple-native depth); **Maestro** YAML flows (`maestro test`) or Detox for cross-platform iOS/Android/RN/Flutter | Accessibility labels, VoiceOver/Dynamic Type/contrast checks, state persistence across relaunch, permission/offline/error recovery |
| **CLI / Library / SDK** | `cmd/`, `bin/`, `Cargo.toml` `[[bin]]`, `pyproject.toml` `[project.scripts]`, `package.json` `"bin"`, `*.bats`, `tests/*.sh` | End-to-end CLI invocation harnesses (`bats-core`, Rust `assert_cmd`, Go `exec.Command`, Python `CliRunner`, shell test scripts) with exit code, stdout/stderr, and golden fixture assertions | Invalid/unknown flags, missing config/env, non-TTY/piped stdin, non-zero exit codes, signal/temp-file cleanup, idempotent re-runs |
| **Data Pipelines / AI Agent & LLM Tools** | `dbt_project.yml`, `great_expectations/`, `promptfooconfig.*`, `inspect_ai`, `deepeval`, `skills/*/SKILL.md`, `evals/` | **Hybrid deterministic + semantic**: deterministic CLI/schema/harness tests + **Promptfoo** / **Inspect AI** / **DeepEval** rubric & trajectory evals | `dbt test` (schema/nullability/uniqueness/freshness), structured output schema validation (`response_schema`/Zod/Pydantic), prompt-injection/safety/sandbox-boundary checks |
| **Cross-Repo / Producer-Consumer** | Multi-repo workspace or OpenSpec spanning ≥2 repos | Synchronized worktree integration & cross-boundary smoke flows | Pact HTTP/message contracts, OpenAPI/Protobuf backward-compatibility checks, producer → consumer handoff assertions |

---

## 2. Tool Availability & Ephemeral Runner Policy

1. **Prefer repo-installed tools first:** Run whatever is declared in `package.json`, `pyproject.toml`, `Cargo.toml`, `go.mod`, `Makefile`, or `.agents/ci.json`.
2. **Ephemeral runners (opt-in / non-mutating):** When a high-value tool (e.g., `schemathesis`, `playwright`, `stryker`) is not in local dependencies, you may invoke it via `uvx` or `npx --no-install` / `npx` **only** if `uvx`/`npx` is already on `PATH` and the repo has a matching schema/config (e.g., `openapi.json`, `playwright.config.*`). **Never** run `npm install -g`, `brew install`, or mutate global system toolchains.
3. **CLI-first over heavy MCP for Web QA:** Prefer `npx playwright test --reporter=line,json` or `playwright-cli` for multi-step E2E runs so DOM trees do not flood context; use Chrome DevTools MCP or `device-interaction` MCP for targeted interactive debugging or visual inspection.
4. **Honest `BLIND` reporting:** If a required runtime is missing (e.g., Docker unavailable for Testcontainers, no Xcode simulator booted, or staging credentials absent), record that surface as `BLIND` with the exact reason—never skip silently or mark `PASS`.

---

## 3. Dev Server & Process Lifecycle Hygiene

When `/qa` starts a local server or app process:

1. **Check `.agents/qa.json` or `.agents/ux-audit.json`** first for custom `startCommand`, `baseUrl`, `readyUrl`, or `seedCommand`; otherwise infer from `package.json` / `Makefile` / `pyproject.toml`.
2. **Capture PID and tear down descendants cleanly** on every exit path (pass, fail, or timeout):
   ```bash
   # Start server in background, logging to ephemeral .agents/qa/<run>/
   mkdir -p ".agents/qa/${RUN_ID}"
   <start_cmd> > ".agents/qa/${RUN_ID}/server.log" 2>&1 &
   SERVER_PID=$!

   # Poll readiness with bounded timeout (never unbounded sleep)
   bash ~/.gemini/config/plugins/workflow-suite/scripts/lib/run-with-timeout.sh 30 \
     bash -c 'until curl -sf "<ready_url>" >/dev/null 2>&1; do sleep 0.5; done'

   # Teardown (run unconditionally before exiting QA)
   cleanup_tree() {
     local pid="$1"
     for child in $(pgrep -P "$pid" 2>/dev/null); do cleanup_tree "$child"; done
     kill -TERM "$pid" 2>/dev/null || true
   }
   cleanup_tree "$SERVER_PID"
   sleep 1
   kill -KILL "$SERVER_PID" 2>/dev/null || true
   ps -p "$SERVER_PID" >/dev/null 2>&1 && echo "WARNING: server still running"
   ```
3. **Keep artifacts out of git:** Ensure `.agents/qa/` is listed in `.git/info/exclude` (`grep -qxF '.agents/qa/' "$(git rev-parse --git-common-dir)/info/exclude" 2>/dev/null || printf '.agents/qa/\n' >> "$(git rev-parse --git-common-dir)/info/exclude"`), and store all screenshots, Playwright traces, Schemathesis reports, and server logs under `.agents/qa/<run>/`.
