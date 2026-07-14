# Phase C follow-ups & handoff

Phase C (on-device LLM interpreter) shipped 2026-07-13 on branch `claude/phase-c-llm-interpreter`, fast-forward merged to main. Plan: `2026-07-11-phase-c-llm-interpreter.md` (all 10 tasks + binding amendments A1–A4). Whole-phase adversarial review verdict: **READY_TO_MERGE** — zero blockers, zero importants.

## Release ship-gate still pending (needs a physical iPhone — cannot run in the dev environment)

Task 10 Steps 3–6 were **not** executed (no device available):

- **20-entry labeled accuracy eval** (table in the plan's Task 10 Step 4). Acceptance gate: **≥ 15 / 20 pass**. If below, tune only `LLMEntryClassifier.systemPrompt` wording (schema/ids/grammar/clamps are pinned by `LLMEntryClassifierPromptTests` — do not drift them) and re-run failures.
- **On-device loop checks** (Step 5): background/foreground sweep + re-score alert; "Make sense of my log" names an unmatched cluster + creates a skill whose tree renders empty (A2 hint); lifecycle unload on background + memory warning; 10 s timeout envelope; peak memory < ~1.5 GB.
- Model is pre-downloaded at `/tmp/Qwen3-0.6B-Q4_K_M.gguf` (sha256 `ac2d97712095a558e31573f62f466a3f9d93990898b0ec79d7c974c1780d524a`, matches the pinned `ModelSpec`); sideload it into the app's Application Support/Models or use the in-app Download.
- The V1–V3 manual simulator checklists (`2026-07-11-phase-b-views.md`) remain unrun (no touch automation) — still part of the pre-App-Store ship gate.

Record the eval score in an empty commit per the plan's Task 10 Step 6 once run on hardware.

## Carried MINOR (whole-phase review; not blocking)

- `SkillTree/Engine/LLM/LLMRuntime.swift` `generate(...)`: the 10 s timeout bounds *which result is used* (on timeout it throws `timedOut`, the classifier returns empty, and the keyword result silently stands) but may not bound *wall-clock time* — `withThrowingTaskGroup` awaits the still-running generation child on scope exit, and cancellation is cooperative, so if `LocalLLMClient` 0.5.0's native `generateText` does not poll `Task.isCancelled` mid-generation, `generate()` returns only after inference actually finishes. Impact bounded: always on a background sweeper / debounced-composer task, never on the save path, no invariant depends on prompt return. Matches the plan's verified code exactly. Revisit only if on-device profiling shows sweeps holding resources past the timeout.

## Notes for Phase D/E

- Cluster-created user categories have **empty trees until Phase D's milestone editor** (recorded user decision; A2 makes this honest in the UI). Phase D closes it.
- Everything else Phase D/E needs is already in `docs/ROADMAP.md`.
