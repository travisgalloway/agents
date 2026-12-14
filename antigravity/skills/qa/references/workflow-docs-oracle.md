# Documentation-as-QA & Diátaxis Workflow Oracles

Treat workflow documentation as both a user/operator deliverable and an executable QA oracle. When a workflow is painful to explain clearly, that friction is a signal to challenge and remediate the implementation first.

---

## 1. Detect the Repository's Documentation Surface

Inspect the repository before drafting or updating docs:

1. **End-user documentation surface exists** (e.g., `docs/guides/`, `docs/user/`, `docs/workflows/`, Docusaurus, Mintlify, MkDocs, VitePress, Starlight, help-center site, or user-facing `README.md` guides):
   - Draft or update **end-user workflow guides** in that established location, matching the repository's tone, formatting, and sidebar/nav/index files.
2. **No end-user documentation surface exists** (e.g., backend service, internal platform, SDK, CLI, infra, or agent tooling repo):
   - Document **internally** in the repository's internal docs location (`docs/workflows/`, `docs/guides/`, `docs/architecture/`, `docs/runbooks/`, `docs/`, or `README.md` if no `docs/` directory exists).
   - Frame workflows around the real consumers: operators, developers, integrators, or AI agents invoking the API, CLI, or library.

---

## 2. Diátaxis Mapping to Executable Verification

Organize docs around **logical human or agent workflows** rather than raw file or symbol inventories:

| Diátaxis Quadrant | Workflow Doc Role | Paired Verification Oracle |
|---|---|---|
| **Tutorials** (learning / onboarding) | Zero-to-first-success journey for a new user, developer, or agent | **Golden-path E2E test** from a clean state |
| **How-To Guides** (goal-oriented tasks) | Step-by-step recipe for a specific real-world feature or operational workflow | **Feature E2E workflow test** (Playwright, Maestro, XCUITest, HTTP/gRPC, or CLI harness) mirroring the exact steps |
| **Reference** (technical contracts) | API schemas, CLI flags, config keys, exit codes, error envelopes | **Contract & schema verification** (Schemathesis, Pact, CLI flag tests) |
| **Explanation** (concepts / architecture) | Mental model, trade-offs, state-machine diagrams (` ```mermaid `) | Review for alignment with actual behavior and ADRs |

---

## 3. Ordering & Quality Bar

1. **Challenge and remediate *before* finalizing docs:** Never document around a confusing flag, missing default, unclear error message, or broken UX step. Run Pass A (Adversarial QA & Remediation) first, then run Pass B (Workflow Documenter) against the final verified implementation.
2. **Consistent workflow structure:** Every workflow guide should cover:
   - **Goal / When to use**
   - **Prerequisites** (auth, env vars, required state)
   - **Step-by-step workflow** (exact UI labels, commands, routes, or payloads verified against code and passing tests)
   - **Expected outcome** (observable result)
   - **Common errors & recovery** (real error codes/messages and how to recover)
3. **Sync indexes in the same pass:** Update relevant TOC, sidebar, `README.md`, `docs/feature-matrix.md`, or `docs/test-plan.md` links so new workflows are discoverable.
