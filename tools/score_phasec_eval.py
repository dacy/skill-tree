#!/usr/bin/env python3
"""Score the Phase C 20-entry accuracy eval (plan Task 10 Step 4).

Reads the JSON that PhaseCEvalUITests writes to /tmp/phasec-eval-results.json.
An entry passes when the REFINED result's chips include the expected primary
category (or the also-acceptable one). Entries with no ✦ within the envelope
are fails for scoring but reported separately (timeout, not accuracy).

Usage: python3 tools/score_phasec_eval.py [path-to-results.json]
"""
import json
import sys

# Category id -> display name, from KnowledgeBase.json (chips show names).
NAMES = {
    "ai-engineering": "AI Engineering",
    "ai-infrastructure": "AI Infrastructure",
    "cloud-architecture": "Cloud Architecture",
    "software-engineering": "Software Engineering",
    "data-science": "Data Science & Analytics",
    "business-entrepreneurship": "Business & Entrepreneurship",
    "public-speaking": "Public Speaking",
    "visual-art-design": "Visual Art & Design",
    "music": "Music",
    "writing": "Writing",
    "leadership-management": "Leadership & Management",
    "personal-finance": "Personal Finance",
    "health-fitness": "Health & Fitness",
    "languages": "Language Learning",
}


def chip_names(chips):
    return [c.rsplit(", ", 1)[0] for c in chips]


def chip_xp(chips):
    out = []
    for c in chips:
        try:
            out.append(int(c.rsplit(", ", 1)[1].split(" ")[0]))
        except (IndexError, ValueError):
            pass
    return out


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else "/tmp/phasec-eval-results.json"
    records = json.load(open(path))
    passes, fallbacks, xp_violations = 0, [], []
    print(f"{'#':>2} {'✦':1} {'wait':>5}  {'result':6}  entry / chips")
    for r in sorted(records, key=lambda r: r["index"]):
        names = chip_names(r["chips"])
        accepted = [NAMES[r["expected"]]] + ([NAMES[r["alsoOK"]]] if r["alsoOK"] else [])
        hit = r["refined"] and any(a in names for a in accepted)
        if hit:
            passes += 1
        if not r["refined"]:
            fallbacks.append(r["index"])
        for xp in chip_xp(r["chips"]):
            if r["refined"] and not (10 <= xp <= 50):
                xp_violations.append((r["index"], xp))
        mark = "✦" if r["refined"] else "·"
        verdict = "PASS" if hit else "FAIL"
        print(f"{r['index']:>2} {mark} {r['waitSeconds']:>4}s  {verdict:6}  {r['text'][:52]}")
        print(f"{'':13}expected {accepted} | got {names}")
    print(f"\nScore: {passes}/20 (gate: >=15)  "
          f"{'GATE PASSED' if passes >= 15 else 'GATE FAILED'}")
    if fallbacks:
        print(f"Keyword-only fallbacks (no ✦ in envelope, timeout not accuracy): "
              f"{fallbacks}")
    if xp_violations:
        print(f"XP CLAMP VIOLATIONS (must be 10-50): {xp_violations}")
    else:
        print("XP clamp 10-50: all refined chips within range.")


if __name__ == "__main__":
    main()
