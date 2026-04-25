#!/usr/bin/env bash
#
# freeze-release.sh — freeze a hardware release
#
# Usage:
#   tools/freeze-release.sh <version> [--skip-kibot]
#
# Example:
#   tools/freeze-release.sh v0.1-eval
#   tools/freeze-release.sh v1.0
#
# What it does:
#   1. Verifies working tree is clean
#   2. Verifies version matches semver-ish pattern
#   3. Runs ERC + DRC on every board; aborts on error
#   4. Optionally runs KiBot locally (or lets CI do it)
#   5. Creates and pushes annotated git tag
#
# Prerequisites:
#   - Run from product root (where .kibot.yaml lives)
#   - kicad-cli on PATH (from KiCad 7+ install)
#   - KiBot installed if not using --skip-kibot (pip install kibot)
#   - Git remote configured

set -euo pipefail

SCRIPT_NAME="$(basename "$0")"

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} <version> [--skip-kibot]

Arguments:
  version        Release version tag (e.g., v0.1-eval, v1.0, v2.3.1)

Options:
  --skip-kibot   Skip local KiBot run (CI will generate fab package on tag push)
  -h, --help     Show this help

Must be run from product root (where .kibot.yaml is located).
EOF
}

die() { echo "✗ $*" >&2; exit 1; }
info() { echo "→ $*"; }
ok()   { echo "✓ $*"; }

# ---- parse args --------------------------------------------------------------
SKIP_KIBOT=false
VERSION=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)       usage; exit 0 ;;
    --skip-kibot)    SKIP_KIBOT=true; shift ;;
    -*)              die "Unknown option: $1" ;;
    *)               [[ -z "$VERSION" ]] || die "Multiple versions given"
                     VERSION="$1"; shift ;;
  esac
done

[[ -n "$VERSION" ]] || { usage >&2; exit 1; }

# ---- validation --------------------------------------------------------------
# Version: v<major>.<minor>[.<patch>][-<suffix>]
if ! [[ "$VERSION" =~ ^v[0-9]+\.[0-9]+(\.[0-9]+)?(-[a-zA-Z0-9.-]+)?$ ]]; then
  die "Version '$VERSION' must match v<major>.<minor>[.<patch>][-<suffix>]"
fi

[[ -f ".kibot.yaml" ]] || die "No .kibot.yaml in current directory — run from product root"
[[ -d "hardware" ]]    || die "No hardware/ directory — not a product monorepo"

command -v kicad-cli >/dev/null || die "kicad-cli not found (install KiCad 7+)"
command -v git       >/dev/null || die "git not found"

if [[ "$SKIP_KIBOT" == "false" ]]; then
  command -v kibot >/dev/null || die "kibot not found (pip install kibot) — or pass --skip-kibot"
fi

# ---- clean tree check --------------------------------------------------------
info "Checking working tree is clean…"
if ! git diff-index --quiet HEAD --; then
  git status --short >&2
  die "Working tree has uncommitted changes — commit or stash first"
fi
ok "Tree clean"

# ---- tag already exists? -----------------------------------------------------
if git rev-parse "$VERSION" >/dev/null 2>&1; then
  die "Tag $VERSION already exists"
fi

# ---- discover boards ---------------------------------------------------------
mapfile -t BOARDS < <(find hardware -maxdepth 2 -name '*.kicad_pro' -exec dirname {} \; | sed 's|hardware/||')
[[ ${#BOARDS[@]} -gt 0 ]] || die "No boards found under hardware/"
info "Found ${#BOARDS[@]} board(s): ${BOARDS[*]}"

# ---- ERC + DRC per board -----------------------------------------------------
FAILED=0
for board in "${BOARDS[@]}"; do
  info "ERC: $board"
  mkdir -p "hardware/$board/output"
  if ! kicad-cli sch erc \
         --severity-error --exit-code-violations \
         --output "hardware/$board/output/erc_$VERSION.rpt" \
         "hardware/$board/$board.kicad_sch" > /dev/null; then
    echo "  ERC errors in $board — see hardware/$board/output/erc_$VERSION.rpt" >&2
    FAILED=$((FAILED+1))
  fi

  info "DRC: $board"
  if ! kicad-cli pcb drc \
         --severity-error --exit-code-violations \
         --schematic-parity \
         --output "hardware/$board/output/drc_$VERSION.rpt" \
         "hardware/$board/$board.kicad_pcb" > /dev/null; then
    echo "  DRC errors in $board — see hardware/$board/output/drc_$VERSION.rpt" >&2
    FAILED=$((FAILED+1))
  fi
done

if [[ $FAILED -gt 0 ]]; then
  die "$FAILED board(s) failed ERC/DRC — fix before releasing"
fi
ok "All boards passed ERC + DRC"

# ---- KiBot release build -----------------------------------------------------
if [[ "$SKIP_KIBOT" == "false" ]]; then
  for board in "${BOARDS[@]}"; do
    info "KiBot RELEASED: $board"
    release_dir="releases/$VERSION/$board"
    mkdir -p "$release_dir"
    kibot \
      -c .kibot.yaml \
      -d "$release_dir" \
      -e "hardware/$board/$board.kicad_sch" \
      -b "hardware/$board/$board.kicad_pcb" \
      --variant RELEASED
  done
  ok "KiBot complete — outputs in releases/$VERSION/"

  info "Committing release snapshot…"
  git add "releases/$VERSION"
  git commit -m "Freeze release $VERSION"
  ok "Committed"
else
  info "Skipped local KiBot (CI will generate fab package on tag push)"
fi

# ---- tag and push ------------------------------------------------------------
info "Tagging $VERSION…"
git tag -a "$VERSION" -m "Release $VERSION"
ok "Tagged"

if git remote get-url origin >/dev/null 2>&1; then
  info "Pushing commits and tag to origin…"
  git push origin HEAD
  git push origin "$VERSION"
  ok "Pushed — CI will build fab package on GitHub"
else
  ok "No remote configured — tag created locally, push manually when ready"
fi

cat <<EOF

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
✓ Release $VERSION frozen

  Boards:    ${BOARDS[*]}
  Tag:       $VERSION
EOF
[[ "$SKIP_KIBOT" == "false" ]] && echo "  Local:     releases/$VERSION/"
cat <<EOF
  Remote:    https://github.com/<owner>/<repo>/releases/tag/$VERSION (after CI)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
EOF
