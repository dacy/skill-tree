# SkillTree — Design Language

**Platform:** iOS 17+ (SwiftUI) · **Reference era:** Apple HIG 2024/2025 (iOS 17/18)
**Brief:** "Look and feel must follow Apple's design principles — simple and elegant — with a certain game-inspired feel."

The governing idea: SkillTree should feel like an Apple app that happens to be a game, not a game skinned to look like iOS. Every "game" element in this doc has a direct precedent in Apple's own software — Fitness rings, Apple Watch awards, Game Center, Duolingo-style streaks done the Apple way. When in doubt, subtract.

---

## 1. Navigation & Information Architecture

### Tab structure — 3 tabs

```
TabView:
  Today   (sun.max / calendar)      — log accomplishments, today's XP, streak
  Skills  (tree / point.3.filled.connected.trianglepath.dotted) — the skill trees
  You     (person.crop.circle)      — profile, awards, stats, settings
```

- **Three tabs, not five.** HIG: tabs should reflect the app's core areas, and fewer tabs = clearer mental model. "Today" is the daily-loop home; "Skills" is the game board; "You" is identity + trophy case. Settings lives inside **You** (gear in the nav bar), not as a tab.
- Use plain nouns for tab titles. SF Symbols only, `.symbolEffect(.bounce)` optionally on tab selection is acceptable in iOS 17+ (the system tab bar already animates symbols with variable color/bounce on selection in Apple's apps).
- If iOS 18 is a target, adopt the new `Tab` API (`TabView { Tab("Today", systemImage: "sun.max") { … } }`) which also gets iPadOS 18's top tab bar/sidebar adaptivity for free.

### NavigationStack patterns

- **One `NavigationStack` per tab**, each with its own `NavigationPath`. Never nest stacks.
- Use **value-based navigation** (`NavigationLink(value:)` + `.navigationDestination(for:)`) with `Hashable` route enums per tab — enables deep links ("open the Fitness tree at node X" from a notification) and state restoration.
- **Push** = drill-down into hierarchy: Skills list → a skill tree → a node detail. Pushing means "going deeper into the same content."
- Large titles (`.navigationBarTitleDisplayMode(.large)`) on tab roots; inline on pushed detail screens.

### Sheets vs push — the rule

| Interaction | Presentation |
|---|---|
| Log an accomplishment | **Sheet** (`.presentationDetents([.medium, .large])`) |
| View a skill tree / node detail | **Push** |
| Node detail *from within the tree canvas* | **Sheet, medium detent** — keeps the tree visible behind `.presentationBackground(.regularMaterial)` |
| Milestone/level-up celebration | **Full-screen cover**, self-dismissing or one-tap dismiss |
| Share card | System share sheet (`ShareLink`) |
| Settings sub-pages | Push (within You tab) |

HIG rationale: sheets are for **self-contained tasks and modal moments** (create, celebrate, configure); push is for **traversing content hierarchy**. The medium-detent node sheet over the visible tree is the same pattern as Maps/Find My — context stays on screen.

- Always provide a visible dismiss affordance on sheets (Cancel/Done or the drag indicator via `.presentationDragIndicator(.visible)`).
- Never gate dismissal of a celebration — one tap anywhere dismisses.

---

## 2. Typography

### Fonts: SF Pro for prose, SF Rounded for game numerals

This is the single cheapest way to get "game feel while staying native." Apple itself uses **SF Rounded for friendly/quantified UI** — Fitness, Sleep, Timers, Reminders counts.

- **Body, titles, navigation, settings:** default SF Pro via semantic styles (`.body`, `.headline`, `.title2`…). Do not specify point sizes for text content.
- **XP counters, level numbers, streak counts, progress percentages:** `.fontDesign(.rounded)` + `.fontWeight(.semibold/.bold)`.
- **Monospaced digits for anything that ticks:** `.monospacedDigit()` on XP counters so animating numbers don't jitter horizontally.

```swift
Text("\(xp) XP")
    .font(.system(.title, design: .rounded, weight: .bold))
    .monospacedDigit()
    .contentTransition(.numericText(value: Double(xp)))  // iOS 17 rolling-odometer effect
```

`.contentTransition(.numericText)` is the Apple-sanctioned "score goes up" animation (used in Weather/Fitness) — use it for every XP change instead of custom counters.

### Dynamic Type — non-negotiable

- Every text uses a semantic style; never `Font.system(size: 17)` for content.
- Custom sizes only via `@ScaledMetric` or `.font(.system(.title, design: .rounded))` so they scale.
- Test at **AX5**. The skill tree canvas is the hard case: node *labels* must scale; if the graph becomes cramped at accessibility sizes, switch the tree to a **list representation** (see §5) rather than truncating.
- Support `@Environment(\.dynamicTypeSize)`; at `.accessibility1`+ prefer vertical layouts (`ViewThatFits` is your friend for stat rows).

---

## 3. Color & Materials

### Domain accent colors

Each skill domain gets one accent (e.g. Fitness = red/orange, Learning = blue, Craft = orange, Social = pink, Mind = purple, Finance = green). Rules:

1. **Define in the asset catalog with light + dark variants.** Dark-mode variants should be slightly desaturated/brightened (Apple's system colors do exactly this — `systemBlue` differs between modes).
2. **One accent on screen at a time.** Inside a tree, that domain's color owns the screen: tint, progress, glows. The Skills grid is the only place multiple accents coexist (like Fitness's ring trio or Home's accessory colors).
3. The **app-global tint** stays neutral (system default blue or a restrained brand color) — domain colors are content, not chrome.
4. Never encode meaning in color alone (locked vs unlocked also differs by icon + saturation + label — see §5).

### Gradients

- Use **subtle same-hue gradients** (`LinearGradient` between a color and its 20%-darker sibling) on progress rings, XP bars, and unlocked-node fills — this is the Fitness-rings look.
- Avoid multi-hue rainbow gradients except possibly a single "all skills" hero moment.
- `foregroundStyle` with a gradient on SF Symbols (`.foregroundStyle(.linearGradient(...))`) gives badge icons depth for free.

### Materials

- **`.ultraThinMaterial` / `.regularMaterial`** for layered surfaces: the floating "today's XP" summary bar over the tree canvas, sheet backgrounds (`.presentationBackground(.regularMaterial)`), stat capsules over colorful content.
- Materials, not hardcoded translucent grays — they adapt to light/dark and to what's behind them.
- Text over materials: use **vibrancy** via `.foregroundStyle(.primary/.secondary)` — never fixed colors.
- Backgrounds: `Color(.systemBackground)` / `.systemGroupedBackground` hierarchy; cards use `.secondarySystemGroupedBackground`. Do not invent your own grays.

### Dark mode

- Design dark mode **first** for the tree canvas — glows and colored nodes look best on dark; verify they still read on white.
- Glows (§4) need reduced opacity in light mode (a shadow of the accent color at ~25% vs ~45% in dark).
- Use `@Environment(\.colorScheme)` only for these tuned exceptions; everything else adapts via semantic colors and materials.
- Support pure semantic elevation: never `Color.black` backgrounds (breaks in light) or `Color.white` text (breaks in dark).

---

## 4. Depth & Game Feel — the Apple Way

Precedents to imitate: **Fitness rings** (progress as glanceable geometry, celebrated on close), **Apple Watch awards** (3D badges that shine lazily when earned, grayscale when not), **Game Center** (profile + achievements with system chrome). Common thread: *the celebration is earned, brief, and physical; the rest of the time the UI is calm.*

### Spring animations — house parameters

Use the iOS 17 spring API. Three named springs, used everywhere (consistency reads as polish):

```swift
extension Animation {
    /// Standard UI: selection, sheet content, small state changes
    static let uiSpring = Animation.spring(duration: 0.35, bounce: 0.15)
    /// Playful: XP bar fills, node taps, symbol pops
    static let gameSpring = Animation.spring(duration: 0.5, bounce: 0.3)
    /// Celebration: unlock reveal, badge entrance
    static let celebrationSpring = Animation.spring(duration: 0.7, bounce: 0.42)
}
```

- Bounce > 0.45 starts to feel cartoonish — cap there.
- Chain celebration phases with `PhaseAnimator` (iOS 17) — e.g. badge: appear (scale 0.5→1.1) → settle (1.0) → shine sweep.
- Interactive gestures (dragging the tree canvas) use `.interactiveSpring` while dragging, hand off to `uiSpring` on release.

### Sensory feedback (haptics)

Use the SwiftUI-native `.sensoryFeedback` (iOS 17) — not raw `UIImpactFeedbackGenerator` — so feedback stays declarative and respects system settings:

| Event | Feedback |
|---|---|
| Accomplishment logged | `.sensoryFeedback(.success, trigger: logCount)` |
| XP gained (counter ticks) | `.sensoryFeedback(.impact(weight: .light), trigger: xp)` |
| Node **unlocked** (milestone) | `.sensoryFeedback(.impact(weight: .heavy), trigger: unlockedID)` followed by `.success` at animation end |
| Level up | `.success` |
| Tree pan snapping to a tier | `.selection` |
| Errors / can't unlock yet | `.warning` — sparingly |

Restraint: haptics accompany **discrete meaningful events**, never continuous scrolling or every list tap. One haptic per event — don't stack.

### SF Symbols effects (iOS 17+)

- `symbolEffect(.bounce, value: xp)` on the XP star/bolt when XP is gained.
- `.symbolEffect(.pulse)` on a "ready to unlock" node's icon — a quiet attractor, Apple's own "look here" idiom.
- `.symbolEffect(.variableColor)` for in-progress states (e.g. syncing).
- iOS 18 bonus: `.symbolEffect(.wiggle)` for a nudge, `.breathe` for gentle liveness — use at most one ambient effect per screen.
- Prefer hierarchical rendering (`.symbolRenderingMode(.hierarchical)`) with the domain tint; multicolor only for the award gallery.

### Progress rings (Activity-style)

XP-to-next-level is a **ring**, not a bar, on Today and node details:

```swift
Circle()
    .trim(from: 0, to: progress)
    .stroke(
        AngularGradient(colors: [accent, accent.opacity(0.7)], center: .center),
        style: StrokeStyle(lineWidth: 10, lineCap: .round)
    )
    .rotationEffect(.degrees(-90))
    .animation(.gameSpring, value: progress)
```

- Round line caps, track ring at `accent.opacity(0.15)` behind it, number centered in SF Rounded.
- When a ring **closes** (level up): brief overshoot rotation + heavy haptic + one particle-free flash of the accent — Fitness closes rings without confetti; so do we.

### Glow for unlocked nodes — tasteful

Glow = **soft shadow in the accent color**, not a Photoshop outer-glow:

```swift
.shadow(color: accent.opacity(colorScheme == .dark ? 0.45 : 0.25), radius: 10)
.shadow(color: accent.opacity(colorScheme == .dark ? 0.20 : 0.10), radius: 24) // second, wider pass
```

- Only the **most recently unlocked** node and **ready-to-unlock** nodes glow persistently. Long-unlocked nodes are simply filled with their accent — a screen of 30 glowing nodes reads as noise.
- Watch-awards "lazy shine": on the award/badge detail view, a slow specular sweep (a masked `LinearGradient` white streak animated across the badge once on appear, ~1.2 s, then stops). Optional: subtle tilt via `rotation3DEffect` bound to device motion, only on the single badge-detail screen, disabled under Reduce Motion.

### Restraint rules — when NOT to animate

1. **Never animate on mere appearance** of routine screens (no staggered list fly-ins).
2. **One celebration per event.** Level-up = full-screen moment; ordinary XP gain = counter roll + light haptic + symbol bounce, nothing more.
3. **No looping ambient animation** on screens the user reads (Today list). Pulse is reserved for exactly one actionable element.
4. **No confetti/particle systems.** Apple celebrates with geometry, light, and haptics (ring close, badge shine) — not particles.
5. Anything longer than ~0.8 s must be **skippable by tap**.
6. Celebrations must never block input or data entry.
7. Respect **Reduce Motion** everywhere (§7).

---

## 5. Skill Tree Rendering

### Layout model: vertical tiers, top-to-bottom

- **Tiered DAG, rendered as vertical levels** (tier 1 at top or bottom — recommend **bottom-up**: roots at bottom, growth upward, matching the "tree" metaphor and putting early nodes near the thumb).
- Assign each node `(tier, indexInTier)`; compute positions with a simple layered layout: tier = row, nodes centered horizontally within row, `spacing = max(72pt, nodeSize + 24)`.

### SwiftUI implementation

- **Canvas of positioned nodes inside a `ScrollView([.vertical, .horizontal])`** (or vertical-only if trees stay ≤ 3 nodes wide — prefer designing trees ≤ 3 wide so horizontal scrolling is never needed).
- Nodes: `ZStack` with explicit `.position()` from the layout pass, **or** a `Grid`/`VStack`-of-`HStack`s when the tree is a strict tier structure (simpler, better for accessibility ordering). Recommend the structured `VStack(tiers) { HStack(nodes) }` approach first; drop to manual positioning only if cross-tier edges demand it.
- **Connector lines:** a single `Canvas` (or `Path` layer) drawn *behind* the nodes, using anchor positions captured via `PreferenceKey` + `anchorPreference` (matched by node ID). Draw as cubic curves with `lineWidth: 3, lineCap: .round`.
  - Edge to a locked node: `Color(.systemGray4)`.
  - Edge between unlocked nodes: domain accent at 70%, optionally animate `trim` from 0→1 once when the child unlocks (the "power flows" moment).
- Node visual states:

| State | Treatment |
|---|---|
| Locked | `.fill(Color(.systemGray5))`, icon `.foregroundStyle(.secondary)` grayscale, small `lock.fill` badge at bottom-right, label `.secondary` |
| Ready to unlock | Accent-stroked border, `.symbolEffect(.pulse)` on icon, no fill yet |
| Unlocked | Accent gradient fill, white/hierarchical icon, recent ones glow (§4) |
| Mastered | Unlocked + laurel/star micro-badge, shown in award gallery |

- Node = 56–64 pt circle (or rounded hexagon if you want more game flavor — pick one shape app-wide), **44 pt minimum tap target guaranteed**.
- Tap node → medium-detent sheet (§1) with description, requirements, progress ring, and the unlock CTA.
- Keep trees **shallow and legible**: ≤ 6 tiers visible per screenful, ≤ 3 nodes per tier. If a domain needs more, split into sub-trees ("branches") selectable via a segmented control or horizontal pager.

### Accessibility of the graph

- The `Canvas` edge layer is `.accessibilityHidden(true)` — decoration.
- Each node is a single accessibility element: `.accessibilityLabel("Meal Prep, tier 2")`, `.accessibilityValue("Locked. Requires Basic Cooking.")` / `"Unlocked. 60 percent to mastery."`, `.accessibilityAddTraits(.isButton)`.
- Because tiers are `VStack`/`HStack` structured, VoiceOver order is naturally tier-by-tier. If using manual positioning, set `.accessibilitySortPriority` per tier/index.
- Provide **"List view"** toggle (also auto-engaged at `.accessibility3`+ Dynamic Type): the same tree as a grouped `List` of tiers — fully equivalent functionality, HIG-compliant fallback.

---

## 6. Share Cards (ImageRenderer)

- Render a dedicated `ShareCardView` (never screenshot live UI) via `ImageRenderer`, `renderer.scale = 3` (crisp on any device), then hand `UIImage`/`Image` to `ShareLink`.
- **Size: 1080 × 1350 pt @1x design frame (4:5)** — the portrait-social sweet spot; also render a **1080 × 1080** square variant. Design once with a vertically centered core so both crops work.
- Content — keep it trophy-like, minimal:
  - Domain-accent gradient background (dark, rich variant regardless of user's color scheme — cards are marketing surfaces).
  - The badge/node icon large (SF Symbol, hierarchical white) or the closed progress ring.
  - Achievement line: "Unlocked **Meal Prep**" / "Level 7 · Fitness" in SF Rounded Bold.
  - Streak/date footnote, small app wordmark bottom corner.
  - **No user-private data** (no full accomplishment text) by default.
- ImageRenderer caveats: it renders SwiftUI content **without** dynamic system dependencies — pass all data in explicitly, use fixed `.environment(\.colorScheme, .dark)`, fixed frame (`.frame(width: 1080, height: 1350)`), and avoid materials (they render without the blur source — use opaque gradient fills instead).
- Trigger: offer share from the celebration screen (secondary button) and from award detail — never auto-present the share sheet.

---

## 7. Accessibility

### VoiceOver

- Progress ring: `.accessibilityElement(children: .ignore)`, label "Fitness level progress", value "1,240 of 2,000 XP. 62 percent." Update via `.accessibilityValue` so changes announce.
- XP gains: post announcements for meaningful events only — `AccessibilityNotification.Announcement("Gained 50 XP").post()` on log; milestone unlocks announce "Meal Prep unlocked."
- Celebration full-screen cover: focus lands on the headline (`.accessibilityFocused`), dismiss button is reachable, cover is announced as a screen change.
- All tap targets ≥ 44×44 pt; tree nodes per §5.
- Buttons/haptic-only affordances always have text or label equivalents; never rely on the glow/pulse alone to convey "ready to unlock" (the node sheet states it in words).

### Reduce Motion

`@Environment(\.accessibilityReduceMotion)` gates every game flourish:

| Full motion | Reduced |
|---|---|
| Celebration spring + badge shine | Cross-fade (`.opacity` transition), no shine sweep |
| `.contentTransition(.numericText)` | Plain text swap |
| Edge `trim` draw-on | Instant colored edge |
| Symbol `.bounce` / `.pulse` | Static symbol; "ready" shown via border + label |
| 3D badge tilt | Off |

Haptics and color changes remain — reduced motion isn't reduced feedback. Also honor **Reduce Transparency** (materials automatically adapt) and **Increase Contrast** (test locked-state grays at ≥ 3:1 against background; add borders under increased contrast via `\.accessibilityDifferentiateWithoutColor`).

---

## 8. Empty States & Onboarding

### First run

- **Three-screen max welcome** (or a single scrollable screen): what SkillTree is → pick 2–3 starting domains → notification permission *with context* ("Get a nudge to log your day") asked only after the value is shown, never at launch.
- Follow Apple's welcome-screen pattern (like Apple's own apps' "What's New" sheets): large title, 3 icon+text feature rows, one prominent continue button. No account requirement to start — let users log their first accomplishment within 60 seconds.
- **Seed the experience:** the chosen domains' trees start with tier-1 nodes "ready to unlock" and pulsing — the first log should unlock something immediately. The tutorial *is* the first unlock (celebration teaches the loop).

### Empty states

- Use **`ContentUnavailableView`** (iOS 17) — the system-standard empty state — with a domain-tinted hierarchical symbol, one encouraging line, and one action button:
  - Today, nothing logged: symbol `sparkles`, "Nothing logged yet today", button "Log an accomplishment".
  - Skills tab before setup: "Choose your first skill" + button.
  - You/awards, none earned: grayscale badge symbol, "Your awards will appear here" — mirroring Apple Watch's grayscale unearned awards, which double as a goal preview.
- Empty states are invitations, not apologies — always include the primary action; never a dead end.

---

## Appendix: quick decision table

| Question | Answer |
|---|---|
| Tabs | Today / Skills / You (3) |
| Game numerals | SF Rounded, semibold+, monospaced digits, `.numericText` transitions |
| One-accent rule | Domain color owns its screens; global tint neutral |
| Standard springs | ui 0.35/0.15 · game 0.5/0.3 · celebration 0.7/0.42 |
| Haptics API | `.sensoryFeedback` (iOS 17) |
| Progress | Rings (Activity-style), round caps, angular gradient |
| Glow | Two-pass accent shadow; only recent + ready nodes |
| Tree layout | Bottom-up tiers, ≤3 wide, VStack/HStack + Canvas edges via PreferenceKey |
| Share card | ImageRenderer, scale 3, 1080×1350 + square, dark gradient, no materials |
| Empty states | `ContentUnavailableView` + one action |
| Motion fallback | Cross-fades; haptics stay |
