# Phase C follow-ups & handoff

## Update 2026-07-15: simulator ship-gate run — 3 blockers found & fixed, eval gate passed

The eval turned out to be runnable on the iOS simulator (Apple-silicon Metal works in-sim; single warm generation ≈ 5–6 s) and it caught **three compounding ship-blockers** in the LLM plumbing that mocked unit tests could not see — plus a below-gate accuracy score that prompt tuning fixed. All four are in the working tree as of this update:

1. **KV-cache accumulation (crash + silent failures).** LocalLLMClient 0.5.0's `.chat` path never clears the llama KV cache between independent prompts (its prefix cache is for *conversations* that extend each other). Independent classifications filled the 2048-token context after ~3 generations; a failed decode then left `llama_batch` residue and a later `llama_batch.add` force-unwrap SIGTRAPed the app (two crash reports on file). Fix: `LlamaSession` renders single-turn ChatML itself and uses `.plain`, which clears the context every call (`LlamaSessionTests`).
2. **Actor reentrancy (concurrent decodes on one context).** `LLMRuntime` suspends at `await`, so composer refinement + background sweep could interleave decodes on one llama context, corrupting its shared batch. Fix: chained-tail serialization inside the actor (`LLMRuntimeTests.concurrentCallersNeverOverlapOnTheSession`).
3. **Grammar-sampler exhaustion (one non-empty reply per session).** 0.5.0 builds the GBNF sampler once per client with no reset (upstream `main` has no fix either); after the first completed reply the automaton sits in its accepting state and every later generation can only emit EOS → empty. This capped EVERY app session at one successful classification. Fix: `LLMRuntime` builds a **fresh session per generation** (`LLMRuntimeTests.everyGenerationRunsOnAFreshSession`); the model file is mmapped so per-call construction costs seconds, not memory, and the 10 s timeout races only the generation, not session init.
4. **Accuracy below gate → prompt tuned (allowed by Task 10 Step 6).** With the pipeline actually working, Qwen3-0.6B scored 8/20 (strong tech-category bias). `LLMEntryClassifier.systemPrompt` wording was tuned — per-category description grounding, a literal-subject-matter instruction, a tech-quartet disambiguation line, four few-shot examples including an empty — schema/ids/grammar/clamps untouched (`LLMEntryClassifierPromptTests` still green). Iterations scored 8 → 13 → 14 → **15/20: GATE PASSED** (scored via `SkillTreeTests/ModelProbeTests` scoring mode = the app's exact prompt+grammar+decode pipeline on the real GGUF, timeout race excluded; 20 keyword-invisible failures separately impossible since every entry classified non-empty). Remaining 5 fails are honest 0.6B limits (tech-adjacent confusion). **Note: 15 is exactly at the gate — expect ±1 sampling wobble; re-run on hardware before App Store ship.**

5. **Timeout raised 10 s → 30 s (LLMRuntime default).** Instrumentation showed session init is only ~0.4 s (mmap — the fresh-session design is nearly free), but a healthy grammar-constrained generation measured ~11 s via a bare client and ~20 s through the runtime's task-group path on the simulator (an executor-context slowdown ~2×, unattributed — profile on hardware). At 10 s the runtime discarded CORRECT results wholesale. Since fresh-per-generation sessions make timeouts state-safe, the bound is UX pacing only; 30 s keeps slow-but-healthy environments functional. The plan's "✦ within 10 s" stays a hardware envelope check. A generation-priority pin (`.userInitiated`) was also added so sweeper-initiated (`.utility`) inference doesn't run slower than composer-initiated.

Still hardware-only before release: the latency envelope (sim: init ~0.4 s + generation ~11–20 s with the tuned longer prompt; hardware expected several× faster — validate ✦ ≤ 10 s and profile the runtime-path 2× slowdown), peak-memory gauge under Xcode, and the V1–V3 manual checklists (run manually on simulator this session by the user — see session notes).

Eval harness now in-repo: `SkillTreeUITests` (own scheme; composer-driving eval), `SkillTreeTests/ModelProbeTests.swift` (file-triggered raw-output probe + scoring mode), `tools/add_ui_test_target.rb`, `tools/score_phasec_eval.py`.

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
