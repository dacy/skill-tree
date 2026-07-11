#!/usr/bin/env python3
"""Transform SkillTreeContent.json (V1 content pack) into KnowledgeBase.json (V2 KB).

Mapping (spec 2026-07-10-v2-evergreen-skill-trees-design.md section 2):
  - 14 domains          -> KB categories (aliases start empty; anchorText = description + tagline)
  - 280 milestones      -> capability atoms, ids preserved verbatim (claims reference them)
  - tier index          -> atom.tier (1-5)
  - LAST milestone of a tier -> capstoneEligible = true (V1 capstone rule), others false
  - milestone sfSymbol is dropped (rendering uses the category symbol in V2)

Deterministic: same input -> byte-identical output (sorted keys, fixed separators).

Usage: python3 tools/transform_content_to_kb.py
"""

import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "SkillTree", "Resources", "SkillTreeContent.json")
DST = os.path.join(ROOT, "SkillTree", "Resources", "KnowledgeBase.json")


def main():
    with open(SRC) as f:
        content = json.load(f)

    categories = []
    atoms = {}

    for domain in content["domains"]:
        categories.append({
            "id": domain["id"],
            "name": domain["name"],
            "aliases": [],
            "description": domain["description"],
            "keywords": domain["keywords"],
            "anchorText": domain["description"] + " " + domain["tagline"],
            "sfSymbol": domain["sfSymbol"],
            "colorHex": domain["colorHex"],
        })

        category_atoms = []
        for tier in domain["tiers"]:
            milestones = tier["milestones"]
            for index, milestone in enumerate(milestones):
                category_atoms.append({
                    "id": milestone["id"],
                    "title": milestone["title"],
                    "detail": milestone["detail"],
                    "evidencePrompt": milestone["evidencePrompt"],
                    "tier": tier["tier"],
                    "capstoneEligible": index == len(milestones) - 1,
                    "xp": milestone["xp"],
                    "suggestKeywords": milestone["suggestKeywords"],
                })
        atoms[domain["id"]] = category_atoms

    kb = {"version": 1, "categories": categories, "atoms": atoms}

    with open(DST, "w") as f:
        json.dump(kb, f, indent=1, sort_keys=True, ensure_ascii=False)
        f.write("\n")

    n_atoms = sum(len(a) for a in atoms.values())
    print(f"Wrote {DST}: {len(categories)} categories, {n_atoms} atoms")
    if len(categories) != 14 or n_atoms != 280:
        print("ERROR: expected 14 categories and 280 atoms", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
