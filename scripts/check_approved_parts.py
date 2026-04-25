#!/usr/bin/env python3
"""
check_approved_parts.py — enforce that every component in a schematic uses
an MPN from the approved_parts.csv allow-list.

Called from CI (see .github/workflows/hardware-ci.yml) with:
    python3 tools/check_approved_parts.py \\
        --schematic hardware/<board>/<board>.kicad_sch \\
        --approved approved_parts.csv \\
        --allow-missing-mpn false

Current behavior (v0.1 — stub):
    - Parses the schematic and extracts all (Reference, MPN) pairs
    - Loads approved MPNs from approved_parts.csv (including alt_mpn_1/2)
    - Flags components with missing MPNs (errors if --allow-missing-mpn false)
    - Flags components with MPNs not in the approved list (warnings only)
    - Exit nonzero only on missing-MPN errors

TODO (v1.0):
    - Promote unapproved-MPN findings to errors once the approved list
      is comprehensive enough not to produce false positives
    - Suggest nearest approved alternative by package + value
    - Support glob patterns in approved_parts.csv (e.g., `RC0603FR-07*`)
    - Check lifecycle_status column — fail on EOL/NRND parts
    - Integrate with distributor APIs for stock/pricing verification

Dependencies:
    - Python 3.8+
    - Uses sexpdata (pip install sexpdata) for KiCad 6+ S-expression parsing.
      Falls back to a regex-based extractor if sexpdata isn't available.
"""

from __future__ import annotations

import argparse
import csv
import re
import sys
from pathlib import Path


# ---------------------------------------------------------------------------
# Schematic parsing
# ---------------------------------------------------------------------------

def extract_components_sexp(schematic_path: Path) -> list[dict]:
    """Preferred path: proper S-expression parse via sexpdata."""
    try:
        import sexpdata  # type: ignore
    except ImportError:
        return extract_components_regex(schematic_path)

    with schematic_path.open() as f:
        data = sexpdata.load(f)

    components = []
    # Walk the tree looking for (symbol ...) nodes with property fields
    def walk(node):
        if isinstance(node, list) and node:
            head = node[0]
            if hasattr(head, "value") and head.value() == "symbol":
                comp = {"reference": "", "value": "", "mpn": ""}
                for item in node[1:]:
                    if (isinstance(item, list) and len(item) >= 3
                            and hasattr(item[0], "value")
                            and item[0].value() == "property"):
                        key, val = item[1], item[2]
                        if key == "Reference":    comp["reference"] = val
                        elif key == "Value":      comp["value"] = val
                        elif key in ("MPN", "Manufacturer Part Number"):
                            comp["mpn"] = val
                if comp["reference"]:
                    components.append(comp)
            for child in node[1:]:
                walk(child)

    walk(data)
    return components


def extract_components_regex(schematic_path: Path) -> list[dict]:
    """Fallback: regex extractor. Handles KiCad 6+ flat .kicad_sch format."""
    text = schematic_path.read_text()
    components = []
    # Rough pattern: match (symbol ... (property "Reference" "U1" ...)
    # (property "Value" "..." ...) (property "MPN" "..." ...) ...)
    symbol_blocks = re.split(r'\n\s*\(symbol\b', text)
    for block in symbol_blocks[1:]:
        comp = {"reference": "", "value": "", "mpn": ""}
        for m in re.finditer(r'\(property\s+"([^"]+)"\s+"([^"]*)"', block):
            key, val = m.group(1), m.group(2)
            if key == "Reference":       comp["reference"] = val
            elif key == "Value":         comp["value"] = val
            elif key in ("MPN", "Manufacturer Part Number"):
                comp["mpn"] = val
        # Skip power symbols (Reference starts with #) and hierarchical labels
        if comp["reference"] and not comp["reference"].startswith("#"):
            components.append(comp)
    return components


# ---------------------------------------------------------------------------
# Approved list
# ---------------------------------------------------------------------------

def load_approved_mpns(csv_path: Path) -> set[str]:
    """Load MPNs + alternates from approved_parts.csv into a set.

    Skips blank lines and comment rows (where mpn starts with #) so the CSV
    can be human-readable with section dividers.
    """
    approved: set[str] = set()
    with csv_path.open(newline="") as f:
        reader = csv.DictReader(f)
        for row in reader:
            mpn_cell = (row.get("mpn") or "").strip()
            if not mpn_cell or mpn_cell.startswith("#"):
                continue
            for key in ("mpn", "alt_mpn_1", "alt_mpn_2"):
                val = (row.get(key) or "").strip()
                if val and not val.startswith("#"):
                    approved.add(val)
    return approved


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

def main() -> int:
    p = argparse.ArgumentParser(description=__doc__.split("\n")[1])
    p.add_argument("--schematic", type=Path, required=True)
    p.add_argument("--approved",  type=Path, required=True)
    p.add_argument("--allow-missing-mpn",
                   default="false",
                   help="'true' to allow components without MPN (default: false)")
    args = p.parse_args()

    allow_missing = args.allow_missing_mpn.lower() in ("true", "1", "yes")

    if not args.schematic.exists():
        print(f"✗ Schematic not found: {args.schematic}", file=sys.stderr)
        return 2
    if not args.approved.exists():
        print(f"✗ Approved parts list not found: {args.approved}", file=sys.stderr)
        return 2

    components = extract_components_sexp(args.schematic)
    approved   = load_approved_mpns(args.approved)

    errors: list[str]   = []
    warnings: list[str] = []

    for comp in components:
        ref = comp["reference"]
        mpn = comp["mpn"].strip()

        # Skip power flags, mechanical-only symbols, testpoints
        if ref.startswith(("#PWR", "#FLG", "TP", "FID", "H")):
            continue

        if not mpn:
            msg = f"{ref} ({comp['value']}) — no MPN field"
            if allow_missing:
                warnings.append(msg)
            else:
                errors.append(msg)
        elif mpn not in approved:
            warnings.append(f"{ref} ({comp['value']}) — MPN '{mpn}' not in approved list")

    # Report
    print(f"Checked {len(components)} components against {len(approved)} approved MPNs")

    if warnings:
        print(f"\n⚠ {len(warnings)} warning(s):")
        for w in warnings:
            print(f"   {w}")

    if errors:
        print(f"\n✗ {len(errors)} error(s):", file=sys.stderr)
        for e in errors:
            print(f"   {e}", file=sys.stderr)
        return 1

    print("\n✓ Approved-parts check passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
