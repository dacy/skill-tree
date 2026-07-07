# SkillTree Gamification Design Doc

**Status:** v1.0 — research-grounded design decisions
**Author:** Game-design research (SkillTree)
**Date:** 2026-07-07
**Scope:** XP economy, tier ladder, level curve, milestones, streaks, re-engagement, sharing, ethical guardrails.

---

## 0. Design thesis

SkillTree is not a game that borrows life; it is a life that borrows game *legibility*. The XP system exists to make invisible skill growth visible, not to manufacture compulsion. Every mechanic below is filtered through one test:

> **Would the user endorse this mechanic on reflection, after a month away from the app?**

If a mechanic only "works" while the user is inside the dopamine loop, it fails the test. This is the operational difference between *motivational design* and a dark pattern.

---

## 1. Theoretical foundations

### 1.1 Self-Determination Theory (Deci & Ryan)

SDT holds that durable intrinsic motivation requires satisfying three basic psychological needs:

- **Autonomy** — the user chooses which domains to grow, which milestones to pursue, and what counts as an accomplishment. The app *never* assigns mandatory daily quests. Suggested milestones are editable and skippable; users can author custom milestones.
- **Competence** — the core product loop. XP, tiers, and milestone nodes are *informational feedback about genuine capability growth*. SDT's critical warning (from Cognitive Evaluation Theory, the SDT sub-theory on rewards): rewards experienced as **controlling** ("do X to get the token") undermine intrinsic motivation — the classic overjustification effect (Deci 1971; Lepper, Greene & Nisbett 1973; Deci, Koestner & Ryan 1999 meta-analysis). Rewards experienced as **informational** ("this token reflects what you can now do") support it. Therefore: XP language is always framed as *measurement* ("You logged 40 XP of AI-engineering work"), never as *payment* ("Earn 40 XP by logging!").
- **Relatedness** — deferred to a later release (opt-in sharing, mentor endorsements on milestones). We deliberately do not ship leaderboards in v1: forced social comparison converts informational feedback into controlling pressure and punishes the median user.

**Design consequence:** the entire economy is calibrated so that the *accomplishment* is the star and the XP is the receipt.

### 1.2 Flow (Csikszentmihalyi)

Flow occurs when perceived challenge slightly exceeds current skill, with clear goals and immediate feedback. Applications:

- **Clear goals:** milestone nodes are concrete capability statements ("Give a 5-minute talk to strangers"), not vague aspirations.
- **Immediate feedback:** XP is granted at log time, per detected domain, with a visible progress delta.
- **Challenge–skill balance:** the tier ladder ensures the *next visible milestone* is always in the "stretch but reachable" band. Tier N+1 milestones are visible but locked (see §6), so users see the growth edge without being overwhelmed by expert-level goals on day one.

### 1.3 Dreyfus model of skill acquisition

Dreyfus & Dreyfus (1980, "A Five-Stage Model of the Mental Activities Involved in Directed Skill Acquisition") describe progression: **Novice → Advanced Beginner → Competent → Proficient → Expert**, characterized by the shift from context-free rule-following to intuitive, situationally-embedded judgment. This is our tier skeleton. We rename tiers for dignity and cross-domain universality (§4), but each tier's *milestone authoring guidance* maps to Dreyfus semantics:

| Tier | Dreyfus stage | Milestone character |
|---|---|---|
| 1 | Novice | Follow a recipe end-to-end; first contact with real materials |
| 2 | Advanced Beginner | Recognize recurring situations; complete small unaided tasks |
| 3 | Competent | Plan and execute a multi-step project; troubleshoot deliberately |
| 4 | Proficient | Fluent performance; teach others; handle novel situations |
| 5 | Expert | Recognized capability; original contribution; intuition over rules |

### 1.4 Fogg Behavior Model & Tiny Habits

B = MAP (Behavior = Motivation × Ability × Prompt). Motivation is volatile; **ability (low friction) is the reliable lever**. Daily logging must be a "tiny habit":

- Logging one accomplishment must take **< 20 seconds**: free-text entry, automatic domain detection, XP granted without any manual categorization step.
- The prompt is an anchor, not an alarm: one configurable daily notification, default anchored to the user's stated wind-down time, with copy that prompts *reflection* ("What did you get done today?") rather than loss threats ("Your streak is about to die!").
- Fogg's "celebration" step: a brief, warm XP animation at log time — the emotional reinforcement happens at the moment of the behavior.

### 1.5 Goal-gradient effect

Hull (1932, rats); Kivetz, Urminsky & Zheng (2006, café loyalty cards): effort accelerates as the goal nears, and progress-marking increases persistence. Applications:

- Progress bars everywhere show **distance to the next node**, not just totals ("120 XP to Apprentice II").
- Tier progress shows milestone fractions ("4 of 7 Novice milestones — 1 more unlocks Apprentice").
- We *never* fabricate proximity. Fake "you're almost there!" on arbitrary goals is a dark pattern; every gradient shown maps to a real threshold.

### 1.6 Endowed progress effect

Nunes & Drèze (2006): a 10-stamp card with 2 pre-stamped outperforms an 8-stamp card, despite identical effort remaining. Ethical application: **endow only real progress.**

- Onboarding asks users to log 2–3 *past* accomplishments per chosen domain. These grant real XP, so a new user starts at ~15–30% toward level 2 — endowed progress that is also *true*.
- The welcome-back flow (§8) re-surfaces existing progress ("You're 68% of the way to Adept") — endowment via reframing, not fabrication.
- We do NOT pre-fill fake XP or show inflated bars. Nunes & Drèze works because the frame changes ("already started" vs "not started"); truth-preserving framing captures the effect without deception.

### 1.7 Reward schedules: variable vs fixed — and the ethics

Operant conditioning (Skinner; Ferster & Skinner 1957): variable-ratio schedules produce the highest, most extinction-resistant response rates — which is precisely why slot machines, loot boxes, and pull-to-refresh feeds use them, and why we largely **refuse them**.

Our policy:

- **Deterministic core.** Daily-log XP is computed from entry content (effort, specificity, domain relevance) by a legible rubric, not a random roll. The same entry always scores the same. Users can see *why* an entry scored 35 XP. Trust requires predictability.
- **Natural variability is enough.** Life itself is a variable-reward generator — some days you ship something big. The *content* varies; the *scoring function* must not. This gives the texture of variable reward without the manipulation.
- **No random jackpots, no loot boxes, no "lucky day" multipliers, no spin wheels.** These optimize for compulsion, not competence, and they poison the app's authority: an XP number that can be inflated by luck is worthless as capability evidence (§10).
- One narrow exception: cosmetic celebration *flair* (confetti color, animation variant) may vary randomly. Variance in decoration is harmless; variance in *value* is not.

### 1.8 Loss aversion & streaks

Kahneman & Tversky (1979): losses loom ~2× larger than gains. Streaks weaponize this — the pain of losing a 200-day streak dwarfs the pleasure of day 201. Duolingo's own retention literature shows streaks drive DAU powerfully, and its **streak freeze** shows that *forgiveness increases long-run retention* (users who lose long streaks disproportionately churn entirely). Design in §7: keep the streak as a gentle rhythm-keeper, cap what it can gate, and make forgiveness structural rather than purchasable.

### 1.9 Why hard, verifiable milestones create meaning

- **Effort justification / IKEA effect** (Aronson & Mills 1959; Norton, Mochon & Ariely 2012): we value what we labored for. A node that required shipping an actual LLM app carries earned meaning; a node granted for opening the app 5 times is a participation trophy and *devalues every other node on the tree* (signal dilution).
- **Goal-setting theory** (Locke & Latham 1990/2002): specific, difficult goals reliably outperform vague or easy ones ("do your best") for both performance and satisfaction.
- **Competence feedback (SDT):** a milestone is informational only if it certifies something real. "Shipped my first LLM app," "Performed a song in front of people," "Gave a talk to 20+ strangers" — these are *capability demonstrations* with observable artifacts. Completing one changes the user's self-concept ("I am someone who ships"), which is the actual retention engine.
- **Verification without surveillance:** milestones support optional evidence attachment (photo, link, repo URL, note). Evidence is user-controlled and honor-based in v1 — the point is to make the *user's own record* credible to themselves and, when shared, to others (§9). No policing.

---

## 2. XP economy — concrete numbers

### 2.1 Daily log XP (per detected domain, per entry)

**`dailyLogXP = { min: 10, max: 50 }`**

Rubric (legible, deterministic):

| Band | XP | Criteria |
|---|---|---|
| Touched it | 10–15 | Brief practice/exposure ("read a chapter on transformers") |
| Worked it | 20–35 | Focused session with a concrete output ("debugged my RAG eval script") |
| Moved it | 40–50 | Substantial output or visible progress ("got streaming tool-calls working end-to-end") |

- One entry can award XP to multiple detected domains (each scored independently, each in 10–50).
- Soft daily cap per domain: **max 100 XP/day/domain** (2 strong entries) to keep the economy log-linear in *days of practice*, not in entry-spam. The cap is disclosed, not hidden.
- Expected value for a consistent logger: **~25 XP/day/domain** (mix of bands).

### 2.2 Milestone XP by tier (the jackpots)

Milestones must feel like events. Anchor: a tier-1 milestone ≥ 2–5 good days of logging; a tier-5 milestone ≈ 2–3 *months* of daily logging.

**`xpRangesByTier`:**

| Tier | Name | Milestone XP min | Milestone XP max | ≈ days of avg logging (25/day) |
|---|---|---|---|---|
| 1 | Novice | 100 | 250 | 4–10 |
| 2 | Apprentice | 250 | 500 | 10–20 |
| 3 | Adept | 500 | 1,000 | 20–40 |
| 4 | Expert | 1,000 | 2,000 | 40–80 |
| 5 | Master | 2,000 | 4,000 | 80–160 |

Within a tier, the exact value is set per-milestone at authoring time (harder capstones near max). Doubling per tier mirrors the roughly exponential effort growth in real skill acquisition and keeps late-tier milestones feeling like jackpots even against an inflated XP base.

### 2.3 Level curve (within a domain)

**`levelCurve: "cumulativeXPForLevel(n) = 25 * n * (n - 1)"`** — i.e., quadratic with per-level increment `xpToNext(n) = 50 * n` (level 1 → 2 costs 50; 2 → 3 costs 100; 9 → 10 costs 450).

Equivalent form: `xpForLevel(n) = 50 * n * (n - 1) / 2`.

**Tuning math** (consistent daily logger, ~25 XP/day/domain, plus early milestones):

| Level | Cumulative XP | Logging only (25/day) | Logging + early milestones |
|---|---|---|---|
| 2 | 50 | day 2 | day 1–2 |
| 3 | 150 | day 6 | day 3–5 (one tier-1 milestone ≈ +150) |
| 5 | 500 | day 20 | week 2–3 |
| 10 | 2,250 | day 90 | **day 50–75 (~2–2.5 months)** |
| 15 | 5,250 | — | month 5–6 |
| 20 | 9,500 | — | month 9–12 |

- **Week one → level 2–3** from logging alone; hitting one tier-1 milestone in week one (typical with onboarding's endowed past-accomplishment logging) puts the user at level 3. ✅
- **Level 10 in ~2–3 months:** pure logging lands at day 90; a realistic mix (logging + 3–4 tier-1/2 milestones ≈ +700–1,200 XP) lands at ~7–10 weeks. ✅
- Quadratic (not exponential) is deliberate: exponential curves make late levels feel futile and pressure designers into XP inflation; quadratic keeps each level ≈ `2n` extra days — perceptible but fair, echoing real learning-curve deceleration.
- Levels are **per-domain** and cosmetic-informational (they title your progress: "AI Engineering — Level 12 Adept"). Tiers, not levels, gate milestone visibility.

---

## 3. Tier names

**`tierNames = ["Novice", "Apprentice", "Adept", "Expert", "Master"]`**

Rationale: universal across domains (works for lutherie and LLMs alike), dignified guild-craft register rather than childish game slang, one word each, unambiguous ordering, and a clean mapping onto Dreyfus stages (§1.3). "Apprentice/Adept/Master" carry the RPG flavor; "Novice/Expert" carry the credibility. Rejected: "Grandmaster" (chess-specific), "Legend/Hero" (participation-trophy energy), "Journeyman" (dated), literal Dreyfus terms ("Advanced Beginner" is accurate but demoralizing on a share card).

---

## 4. Milestone ↔ tier interaction (the specific rule)

**Rule: "60% + capstone" unlock.**

1. Every tier has **5–9 milestones**, of which exactly **one is flagged as the capstone** (the tier's defining capability demonstration, e.g. Novice/AI-engineering capstone: "Shipped my first LLM app").
2. **All five tiers are visible from day one** (silhouetted nodes with names) — the whole tree is the promise; hiding it wastes the goal-gradient and endowed-progress framing.
3. Tier N+1 milestones become **claimable** when the user has completed **≥ 60% of tier N's milestones (rounded up) AND tier N's capstone**.
4. Completing a lower tier is never mandatory retroactively — users who arrive mid-skill can log past accomplishments against lower-tier milestones during onboarding (truthful endowed progress) or petition-skip a tier by completing its capstone alone plus any 2 other milestones ("challenge the tier"), respecting autonomy for non-beginners.
5. Tier *title* (shown on profile/share cards) is granted on capstone completion, not on XP thresholds — titles certify demonstrated capability, XP measures accumulated effort. Two currencies, two meanings, never exchangeable.

Why 60%-plus-capstone rather than "all" or "majority": requiring 100% punishes autonomy (some milestones won't fit every life); bare majority without the capstone lets users tier-up on the easy nodes and hollows out the title's meaning. The capstone requirement is what keeps SkillTree's tiers *hard and verifiable* — the anti-participation-trophy clause in structural form.

---

## 5. Streak design

### 5.1 What the streak is

A **"practice rhythm"** counter: consecutive days with ≥1 log in *any* domain. Framed as tempo, not debt.

### 5.2 Forgiveness mechanics (structural, free)

- **2 streak shields, auto-equipped**, refilled at a rate of 1 per 7 consecutive logged days (max 2 banked). A missed day silently consumes a shield; the user is told the next morning ("A shield covered yesterday — rhythm intact").
- **Repair window:** logging before noon the next day counts as yesterday (life happens at 11:58pm).
- **Planned rest:** users can schedule up to 2 rest days/week in advance (sabbath, travel) that never consume shields. Rest is a setting, not a sin.
- **Soft landing on loss:** if the streak does break, the app shows lifetime stats ("214 total practice days — that history is permanent") and starts a new streak with a one-tap "revive at half" option **once per 90 days** (a 30-day streak restarts at 15). Never purchasable. Never rng.

### 5.3 What the streak gates — and must NOT gate

| Gates (allowed) | Must NOT gate |
|---|---|
| Cosmetic flame/laurel on profile | XP amounts (no streak multipliers — they turn one missed day into real economic loss, weaponizing loss aversion) |
| A "rhythm" stat on share cards (opt-in) | Milestone or tier access |
| Gentle copy variants ("21 days of momentum") | Any content, feature, or domain |
| | Notification tone (no "your streak will DIE" threats — explicitly banned copy) |

The streak is decoration on top of a fully functional app. A user who logs 3 days/week forever should experience zero punishment beyond a smaller flame.

---

## 6. Anti-abandonment: the 2-week-gap return

Principles: **zero shame, endowed progress, tiny re-entry ask.**

1. **Welcome-back screen** (not a guilt screen): "Welcome back. Here's where you stand." Shows per-domain tier, level, and — critically — *distance framing*: "You're 68% of the way to Adept in Music. That progress is permanent." (Endowed progress, truthfully framed; XP never decays. Decay mechanics are explicitly banned — they convert the record into a treadmill and destroy its authority as a capability ledger.)
2. **Backfill invitation:** "Did anything happen while you were away?" — users may log up to 5 accomplishments from the gap period at full XP. This converts the gap from a hole into a harvest, and it is usually *true* (life continued).
3. **One tiny ask** (Fogg): the return CTA is a single 20-second log, not a plan, not a goal-setting wizard, not "recommit to your streak!". B=MAP: at the return moment motivation is fragile, so ability must be maximal.
4. **Nearest-node surfacing** (goal-gradient): the home screen highlights the single closest milestone/level threshold ("1 more Novice milestone unlocks Apprentice").
5. **Notification policy:** after 4 days of silence, notifications drop to at most 1/week, and the copy is forward-looking ("Your Adept tree is waiting — 2 nodes to go"), never loss-framed ("You lost your streak", "Your skills miss you 😢" — banned). After 30 days silent: one final "we'll be quiet now; your record is safe whenever you return," then stop. Respecting exit is part of being trustworthy — and paradoxically the strongest re-entry brand signal.
6. **No re-onboarding friction:** returning users land on their tree, not on a paywall, survey, or "what's new" carousel.

---

## 7. Share cards: progress as credible capability proof

**Psychology:** people share things that build identity capital with their audience. Raw XP is noise to outsiders ("2,250 XP" means nothing and smells of gamer cringe); a *verified-feeling capability claim* is signal ("Shipped my first LLM app — Novice capstone, AI Engineering"). Costly signaling theory: a claim is credible in proportion to how hard it would be to fake — so cards lead with **evidence-backed milestones**, not points.

**Card anatomy (milestone card — the primary shareable):**

- Headline: the capability statement in plain language ("Gave my first talk to 20+ strangers").
- Evidence slot: the user-attached artifact (photo, repo link, event) — the credibility core; cards without evidence render without the "evidence" affordance, visually quieter.
- Context strip: domain, tier reached, date, and *effort receipt* ("after 34 logged practice days") — effort framing converts the brag into a story of work, which audiences reward.
- Deliberately absent: XP numbers, streak flames (opt-in only), app-growth CTAs ("Beat my score!"), and any referral hooks. The card serves the *user's* reputation, and by being useful it serves ours.
- Tier-title cards (secondary): "Reached Adept — Music" listing the 4–5 completed milestones beneath — a milestone résumé, not a number.

Rule of thumb: **every element on a share card must be meaningful to someone who has never heard of SkillTree.** That is what makes it function as capability proof rather than app advertising — and coincidentally what makes people actually willing to post it.

---

## 8. Ethical guardrails — what we explicitly do NOT copy

| Banned pattern | Seen in | Why banned |
|---|---|---|
| Streak-loss terror notifications, sad-mascot guilt copy | Duolingo | Weaponized loss aversion + social-guilt manipulation; corrodes trust |
| Purchasable streak repairs / freezes | Duolingo | Monetizing manufactured anxiety |
| Reciprocity-trap dyad streaks (both users must act daily) | Snapchat Streaks | Social hostage-taking; obligation ≠ motivation |
| Variable-ratio value rewards (chests, spins, random XP) | Countless F2P | Slot-machine conditioning; destroys XP's informational value |
| Decaying XP / league demotion pressure | Duolingo leagues | Treadmill anxiety; punishes rest; forced comparison |
| Fake goal-gradients ("almost there!" on arbitrary meters) | Growth-hacked apps | Deception; breaks the reflective-endorsement test |
| Appointment mechanics / FOMO-timed rewards ("2× XP for 1 hour!") | Mobile F2P | Schedules the user's life around the app instead of vice versa |
| Participation-trophy nodes ("Opened the app 7 days!") | Generic gamification | Signal dilution — devalues real milestones |
| Hidden scoring rules | Everywhere | Illegibility reads as manipulation; our rubric is public |
| Infinite-scroll social feeds inside the app | Everywhere | Attention capture is not our business model |

**Positive commitments:** XP is permanent, deterministic, and explained; the streak gates nothing that matters; notifications respect silence; all progress framing is truthful; the app must remain fully valuable to a 3-day-a-week user.

---

## 9. Summary of concrete decisions

1. **Tiers:** Novice, Apprentice, Adept, Expert, Master (Dreyfus-mapped).
2. **Milestone XP:** T1 100–250, T2 250–500, T3 500–1,000, T4 1,000–2,000, T5 2,000–4,000.
3. **Daily log XP:** 10–50 per domain per entry (soft cap 100/day/domain), deterministic rubric.
4. **Level curve:** `cumulativeXPForLevel(n) = 25 * n * (n - 1)` → level 2–3 in week one; level 10 at ~50–90 days.
5. **Tier unlock:** ≥60% of current tier's milestones **and** its capstone; whole tree visible from day one; tier titles come from capstones, never XP.
6. **Streaks:** any-domain daily rhythm; 2 auto shields (+1 per 7-day run), noon repair window, scheduled rest days, half-revive once/90 days; gates cosmetics only.
7. **Return flow:** welcome-back with permanent-progress framing, gap backfill at full XP, one tiny log ask, nearest-node surfacing, notifications that go quiet gracefully.
8. **Share cards:** evidence-backed milestone claims with effort receipts; no XP numbers, no growth hooks.

---

## References (selected)

- Deci, E. L. & Ryan, R. M. — Self-Determination Theory; *Intrinsic Motivation and Self-Determination in Human Behavior* (1985); Deci, Koestner & Ryan (1999) meta-analysis on extrinsic rewards.
- Csikszentmihalyi, M. — *Flow: The Psychology of Optimal Experience* (1990).
- Dreyfus, S. E. & Dreyfus, H. L. — *A Five-Stage Model of the Mental Activities Involved in Directed Skill Acquisition* (1980).
- Fogg, B. J. — Fogg Behavior Model (2009); *Tiny Habits* (2019).
- Hull, C. L. (1932) — goal-gradient hypothesis; Kivetz, Urminsky & Zheng (2006) — goal-gradient in loyalty programs.
- Nunes, J. C. & Drèze, X. (2006) — *The Endowed Progress Effect*.
- Ferster, C. B. & Skinner, B. F. (1957) — *Schedules of Reinforcement*.
- Kahneman, D. & Tversky, A. (1979) — *Prospect Theory* (loss aversion).
- Locke, E. A. & Latham, G. P. (2002) — goal-setting theory.
- Norton, Mochon & Ariely (2012) — the IKEA effect; Aronson & Mills (1959) — effort justification.
