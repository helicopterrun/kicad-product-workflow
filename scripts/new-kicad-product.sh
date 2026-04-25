#!/usr/bin/env bash
#
# new-kicad-product.sh — scaffold a KiCAD hardware product monorepo
#
# Usage:
#   new-kicad-product.sh <product-name> [board1 board2 ...]
#   new-kicad-product.sh -d ~/projects wildlife-cam main-board
#
# Creates the following structure:
#   product-name/
#   ├── README.md, CHANGELOG.md, .gitignore
#   ├── docs/{architecture.md, requirements.md, datasheets/}
#   ├── hardware/<board>/{lib/, output/, README.md}
#   ├── firmware/
#   ├── mechanical/
#   ├── releases/
#   └── tools/
#
# Initializes a git repo and makes the initial commit if git is installed.

set -euo pipefail

SCRIPT_NAME="$(basename "$0")"

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} [-d PARENT_DIR] <product-name> [board1 board2 ...]

Arguments:
  product-name        Product directory name (kebab-case recommended)
  board1 board2 ...   Board subfolders (default: main-board)

Options:
  -d, --dir PARENT    Parent directory to create product in (default: .)
  -h, --help          Show this help

Examples:
  ${SCRIPT_NAME} wildlife-cam
  ${SCRIPT_NAME} climate-chamber main-board sensor-board
  ${SCRIPT_NAME} -d ~/projects phyn-monitor main-board rf-board
EOF
}

die() { echo "Error: $*" >&2; exit 1; }

# ---- parse arguments ---------------------------------------------------------
PARENT_DIR="."
POSITIONAL=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)  usage; exit 0 ;;
    -d|--dir)   [[ $# -ge 2 ]] || die "--dir requires a value"
                PARENT_DIR="$2"; shift 2 ;;
    --)         shift; POSITIONAL+=("$@"); break ;;
    -*)         die "Unknown option: $1" ;;
    *)          POSITIONAL+=("$1"); shift ;;
  esac
done

[[ ${#POSITIONAL[@]} -ge 1 ]] || { usage >&2; exit 1; }

PRODUCT="${POSITIONAL[0]}"
BOARDS=("${POSITIONAL[@]:1}")
[[ ${#BOARDS[@]} -gt 0 ]] || BOARDS=("main-board")

# Validate names (kebab-case, no spaces/special chars)
name_ok() { [[ "$1" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]]; }
name_ok "$PRODUCT" || die "product name must be lowercase kebab-case: '$PRODUCT'"
for b in "${BOARDS[@]}"; do
  name_ok "$b" || die "board name must be lowercase kebab-case: '$b'"
done

[[ -d "$PARENT_DIR" ]] || die "parent dir does not exist: $PARENT_DIR"

ROOT="${PARENT_DIR%/}/${PRODUCT}"
[[ -e "$ROOT" ]] && die "$ROOT already exists"

# ---- create directory tree ---------------------------------------------------
echo "Creating $PRODUCT at $ROOT"
echo "  boards: ${BOARDS[*]}"

mkdir -p "$ROOT"/{docs/datasheets,mechanical,firmware,releases,tools}

for board in "${BOARDS[@]}"; do
  mkdir -p "$ROOT/hardware/$board"/{lib,output}
  touch "$ROOT/hardware/$board/lib/.gitkeep"
  touch "$ROOT/hardware/$board/output/.gitkeep"
done

touch "$ROOT/docs/datasheets/.gitkeep" \
      "$ROOT/mechanical/.gitkeep" \
      "$ROOT/firmware/.gitkeep" \
      "$ROOT/releases/.gitkeep" \
      "$ROOT/tools/.gitkeep"

# ---- seed files --------------------------------------------------------------
# README.md
{
  echo "# $PRODUCT"
  echo
  echo "Brief description of the product."
  echo
  echo "## Structure"
  echo
  echo "- \`hardware/\` — KiCAD projects, one per board"
  echo "- \`firmware/\` — Embedded firmware"
  echo "- \`mechanical/\` — Enclosure CAD, STEP exports"
  echo "- \`docs/\` — Architecture, requirements, datasheets"
  echo "- \`releases/\` — Frozen release snapshots (gerbers, BOM, assembly drawings)"
  echo "- \`tools/\` — Project-specific scripts"
  echo
  echo "## Boards"
  echo
  for b in "${BOARDS[@]}"; do echo "- \`$b\`"; done
  echo
  echo "## Workflow"
  echo
  echo "1. Open \`hardware/<board>/<board>.kicad_pro\` in KiCAD"
  echo "2. Run ERC + DRC before every commit"
  echo "3. Freeze a release via \`tools/freeze_release.sh <version>\`"
} > "$ROOT/README.md"

# CHANGELOG.md
cat > "$ROOT/CHANGELOG.md" <<EOF
# Changelog

All notable changes to this product. Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added
- Initial project scaffold
EOF

# docs/architecture.md
{
  echo "# $PRODUCT — Architecture"
  echo
  echo "## System Overview"
  echo
  echo "Block diagram and high-level description of how the boards and firmware interact."
  echo
  echo "## Boards"
  for b in "${BOARDS[@]}"; do
    echo
    echo "### $b"
    echo
    echo "Purpose: TODO"
  done
  echo
  echo "## Interfaces"
  echo
  echo "Inter-board connectors, protocols, and pinouts."
} > "$ROOT/docs/architecture.md"

# docs/requirements.md
cat > "$ROOT/docs/requirements.md" <<'EOF'
# Requirements

## Functional
- TODO

## Electrical
- Input voltage:
- Power budget:
- Operating temperature:

## Mechanical
- Enclosure constraints:
- Mounting:

## Compliance
- FCC Part 15:
- IEC 61010 (if applicable):
- Safety / ESD:
EOF

# Per-board README
for board in "${BOARDS[@]}"; do
  cat > "$ROOT/hardware/$board/README.md" <<EOF
# $board

## Revision
Current: A (unreleased)

## Stackup
TODO — 2-layer / 4-layer controlled impedance / etc.

## Fab
- House:
- Min trace/space:
- Min via / drill:
- Surface finish:
- Panelization:

## Errata
None yet.
EOF
done

# .gitignore
cat > "$ROOT/.gitignore" <<'EOF'
# --- KiCAD: regeneratable artifacts ---
hardware/*/output/
hardware/*/*-backups/
hardware/*/fp-info-cache
hardware/*/*.kicad_prl

# --- KiCAD: lock / autosave ---
**/~*.lck
**/_autosave-*
**/*.bak

# --- firmware build artifacts ---
firmware/**/build/
firmware/**/.pio/
firmware/**/.pioenvs/
firmware/**/cmake-build-*/

# --- macOS ---
.DS_Store
._*

# --- editors ---
.vscode/
.idea/
*.swp
*~

# --- release staging is scratchpad; tagged releases are committed ---
releases/staging/
EOF

# Keep the 'output' dir but ignored (via .gitkeep already present)
# so KiCAD has somewhere to dump CLI exports.

# ---- git init ----------------------------------------------------------------
if command -v git >/dev/null 2>&1; then
  (
    cd "$ROOT"
    git init -q -b main 2>/dev/null || git init -q
    git add .
    if git config user.email >/dev/null && git config user.name >/dev/null; then
      git commit -q -m "Initial scaffold for $PRODUCT"
      echo "✓ Initialized git repo and made initial commit"
    else
      echo "✓ Initialized git repo (staged files, but no commit — git user.name/email not set)"
    fi
  )
else
  echo "⚠ git not found — skipped repo init"
fi

# ---- done --------------------------------------------------------------------
cat <<EOF

✓ Created $ROOT

Next steps:
  cd $ROOT
  # Open KiCAD → File → New Project
EOF
for b in "${BOARDS[@]}"; do
  echo "  #   → save as: hardware/$b/$b.kicad_pro"
done
