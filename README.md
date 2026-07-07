# SkillTree

**Your life's skills, as a living skill tree.** SkillTree is an iOS app for
people who want to keep track of what they actually *do* — and watch it
compound. You log a line about your day, the app figures out which life-skill
areas that work feeds and awards experience, and over time your effort grows
into a set of RPG-style skill trees. The hard stuff — shipping your first LLM
app, giving a conference talk, passing a music grade — unlocks **milestones**
you claim with evidence, so a lit-up tree is proof of real capability you can
share.

It is built to be picked up every day for twenty seconds, to stay motivating
without manipulating, and to look and feel like it belongs on iOS.

---

## The idea in one loop

1. **Log** — one sentence about something you did (`"Rehearsed my talk twice and
   tightened the opening"`).
2. **SkillTree classifies it** on-device into skill domains and awards XP,
   showing you *why* (the keywords it matched). You can correct it before saving.
3. **Skills grow** — each domain has a level and a rank; consistent logging
   levels you up.
4. **Milestones unlock** — when your log sounds like a real achievement, the app
   nudges you to claim the matching milestone with evidence. Claimed nodes light
   up on the tree.
5. **Share** — your profile becomes a character sheet backed by what you've
   demonstrated, exportable as a social share card.

---

## The 14 skill domains

Chosen to span technical, creative, and personal life skills, each grounded in a
real-world progression framework so the milestones are authoritative rather than
arbitrary.

| Domain | Grounded in |
|---|---|
| AI Engineering | Practitioner LLM-app progression (prompting → RAG → agents → production) |
| AI Infrastructure | MLOps maturity, model-serving & training-infra practice |
| Cloud Architecture | AWS / Google / Azure certification ladders |
| Software Engineering | Industry IC progression & CS fundamentals |
| Data Science & Analytics | Analysis → modeling → deployed ML lifecycle |
| Business & Entrepreneurship | Lean-startup / customer-development milestones |
| Public Speaking | Toastmasters Pathways |
| Visual Art & Design | Atelier/portfolio & professional-practice progression |
| Music | ABRSM / RCM grade ladders |
| Writing | Craft → publication → paid-author progression |
| Leadership & Management | IC → manager → org-leadership competencies |
| Personal Finance | CFP body-of-knowledge milestones |
| Health & Fitness | ACSM / NSCA principles, WHO activity guidelines |
| Language Learning | CEFR (A1–C2) & ACTFL, with JLPT/HSK/DELE/DELF exams |

Each domain has **5 tiers × 4 milestones = 20 milestones** (280 total). The five
tiers — **Novice · Apprentice · Adept · Expert · Master** — map onto the Dreyfus
model of skill acquisition and are identical across every domain.

Full taxonomy: [`docs/taxonomy.json`](docs/taxonomy.json).

---

## Why it stays motivating (the game design)

The gamification is deliberately built on motivation science, not slot-machine
mechanics. Full rationale in [`docs/GAMIFICATION.md`](docs/GAMIFICATION.md);
the essentials:

- **XP is informational, not controlling.** A single log grants 10–50 XP to each
  detected domain by a *deterministic, visible* rubric — never a random roll,
  multiplier, or loot box. An XP number you can't game is worth something as
  evidence.
- **Levels measure effort; tiers certify capability.** The two are separate
  currencies and never exchangeable. You level up by *doing the work daily*
  (quadratic curve: `cumulativeXP(n) = 25·n·(n−1)` — level 2–3 in week one,
  level 10 in ~2–3 months). You *rank up* only by claiming milestones.
- **Milestones are hard and verifiable.** They're capability demonstrations a
  hiring manager, audition panel, or investor would accept — and they're
  jackpots relative to daily logs (a tier-1 milestone ≈ several days of logging;
  a tier-5 ≈ months). This is the anti-participation-trophy clause.
- **Tiers unlock on "60% + capstone."** The next tier opens when you've completed
  60% of the current tier *including its capstone* (the last, defining
  milestone). No grinding easy nodes to inflate a title; no forced completionism.
- **The whole tree is visible from day one** — the goal-gradient and
  endowed-progress effects work only if you can see where you're headed.
- **Streaks are forgiving.** They gate nothing that matters (never XP, content,
  or tiers), earn a free "freeze" per week (max two banked) that auto-bridges a
  missed day, and never shame you. Come back after a gap and your progress is
  exactly where you left it.
- **Share cards prove capability, not usage.** They lead with evidence-backed
  milestones, not raw XP or growth hooks — meaningful to someone who's never
  heard of the app.

---

## Look & feel

Follows Apple's Human Interface Guidelines with a restrained game-inspired
layer. Full spec in [`docs/DESIGN.md`](docs/DESIGN.md). Highlights:

- **Three tabs** — Today / Skills / You — each its own `NavigationStack`.
- **SF Pro for prose, SF Rounded for every number** (XP, levels, streaks) — the
  rounded numerals give game warmth while staying fully native.
- **One accent per domain**, tuned for light and dark mode; Activity-style
  progress rings; soft colored glow on unlocked nodes.
- **Game feel the Apple way** — spring animations, `.sensoryFeedback` haptics on
  XP gain and milestone unlock, `.symbolEffect` bounces/pulses, a brief confetti
  burst on a claim. All of it honors **Reduce Motion** (flourishes become
  cross-fades) and ships with VoiceOver labels throughout.
- **Skill tree** rendered as a vertical quest chain: tiers stacked, milestone
  nodes connected, locked tiers dimmed behind a lock, capstones badged.
- **Share card** generated with `ImageRenderer` as a 4:5 portrait character
  sheet.

---

## Architecture

```
SkillTree/
├── SkillTreeApp.swift          App entry; refreshes streak on foreground
├── Models/
│   ├── Content.swift           Bundled skill content (domains, tiers, milestones) + loader
│   └── UserData.swift          Persisted user data (entries, completions, streak state)
├── Store/
│   └── AppStore.swift          @Observable single source of truth; JSON-file persistence
├── Engine/
│   ├── XPEngine.swift          Level curve, tier gating, rank, XP bounds
│   └── Classifier.swift        On-device keyword classifier → domains + XP + milestone hints
├── Theme/
│   └── Theme.swift             Colors, springs, fonts, reusable modifiers, SafeSymbol
├── Components/                 ProgressRing, chips, ConfettiBurst
├── Views/
│   ├── Today/                  Journal + composer + milestone-suggestion flow
│   ├── Skills/                 Domain grid, tiered skill tree, milestone detail/claim
│   ├── Profile/                Character sheet + share card
│   └── Onboarding/             Three-step first run
└── Resources/
    └── SkillTreeContent.json   14 domains × 20 milestones (generated from docs/)
```

- **No third-party dependencies.** SwiftUI + Observation + ImageRenderer only.
- **Content is data, not code.** All domains and milestones live in
  `SkillTreeContent.json`, generated from the research in `docs/`. Editing the
  skill trees never touches Swift.
- **All user data is one small JSON file** in the app's Documents directory —
  portable and inspectable.

---

## Building

Requires **Xcode 16+** (iOS 17.0 deployment target).

```bash
open SkillTree.xcodeproj
```

Select the **SkillTree** scheme and run on an iOS 17 simulator or device. The
project uses Xcode 16 synchronized folder groups, so new files added under
`SkillTree/` are picked up automatically.

> **Note on this environment:** the app is authored and reviewed on Linux, where
> no Swift/Xcode toolchain exists. In place of a compiler, the codebase was
> checked by a fan-out of reviewer agents (per-file compile checks, iOS-17 API
> availability, cross-file symbol resolution, gameplay-logic tracing, and
> project-file validation) with adversarial verification of each finding. Run a
> build in Xcode for the authoritative check.

---

## Credits

Skill taxonomy, gamification model, and design language were researched and
balanced specifically for this app; see [`docs/`](docs/) for the full write-ups
and the framework citations behind every domain.
