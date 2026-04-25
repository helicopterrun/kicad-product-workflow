---
name: kicad-product-workflow
description: End-to-end hardware product workflow for KiCad-based products in a monorepo layout. Use this skill whenever the user mentions creating a new hardware product or board, scaffolding a KiCad project, reviewing a schematic or PCB design, running ERC or DRC, preparing fabrication files, freezing a hardware release, generating a BOM, checking approved parts compliance, or any task involving the product-monorepo structure (hardware/, firmware/, mechanical/, releases/). Also trigger when the user references .kicad_pro, .kicad_sch, .kicad_pcb files, KiBot, kicad-happy, gerbers, or fabrication handoff. Prefer this skill over generic advice for any KiCad file manipulation, CI/CD for hardware, or multi-board product layout work.
---

# KiCad Product Workflow

Integrated skill for scaffolding, reviewing, and releasing KiCad-based hardware products organized as product monorepos (one git repo per product, multiple boards per product, firmware + mechanical co-located).

This skill glues together three external tools rather than reimplementing them:
- **[kicad-happy](https://github.com/aklofas/kicad-happy)** — deterministic + LLM-powered design review
- **[KiBot](https://github.com/INTI-CMNB/KiBot)** — fabrication and documentation generation
- **kicad-cli** — the official KiCad CLI (ships with KiCad 7+), for ERC/DRC and exports

## Directory conventions (required)

Every product follows this layout (see `scripts/new-kicad-product.sh` to scaffold):

```
<product>/
├── hardware/<board>/          # one .kicad_pro per board
│   ├── <board>.kicad_pro
│   ├── <board>.kicad_sch
│   ├── <board>.kicad_pcb
│   ├── lib/                   # project-local symbols + footprints
│   └── output/                # gitignored, regeneratable
├── firmware/                  # PlatformIO / ESP-IDF / STM32Cube
├── mechanical/                # STEP exports, enclosure CAD
├── docs/{architecture,requirements}.md
├── releases/v<X.Y>/<board>/   # frozen fab packages, committed
├── tools/                     # project-specific automation
├── .github/workflows/         # CI
├── .kibot.yaml                # release automation config
└── approved_parts.csv         # MPN allow-list
```

**Invariant:** `hardware/*/output/` is always regeneratable from source; `releases/v*/` is the frozen record of what went to the fab. CI enforces this split.

## Workflow 1 — Scaffold a new product

**Trigger phrases:** "new product," "new board," "start a [X] project," "scaffold [X]," "create a KiCad project for..."

Use `scripts/new-kicad-product.sh`:

```bash
# Single-board product
new-kicad-product.sh wildlife-cam

# Multi-board product
new-kicad-product.sh climate-chamber main-board sensor-board

# In a specific parent directory
new-kicad-product.sh -d ~/projects phyn-monitor main-board rf-board
```

This creates the full tree, seeds stub docs, copies the CI workflow + KiBot config into the new product, initializes git, and makes the initial commit. After scaffolding, direct the user to open KiCad and save new projects at `hardware/<board>/<board>.kicad_pro`.

**Do not** create `.kicad_pro` files programmatically — KiCad's file format is version-dependent and we avoid the maintenance burden. One manual save from the KiCad UI is fine.

## Workflow 2 — Review a hardware design

**Trigger phrases:** "review this board/schematic/PCB," "check my design," "is this ready for fab," "what's wrong with this board," "audit this schematic," "run ERC/DRC."

### Step 1 — Run deterministic checks first

```bash
# From product root, for a given board:
BOARD=main-board
kicad-cli sch erc   hardware/$BOARD/$BOARD.kicad_sch --output hardware/$BOARD/output/erc.rpt
kicad-cli pcb drc   hardware/$BOARD/$BOARD.kicad_pcb --output hardware/$BOARD/output/drc.rpt
```

Summarize ERC/DRC findings by severity. If there are errors, report those before proceeding — the design isn't ready for deeper analysis.

### Step 2 — Run kicad-happy for structured analysis

```bash
# Requires kicad-happy installed: pip install kicad-happy (or follow repo instructions)
happy analyze schematic hardware/$BOARD/$BOARD.kicad_sch --output hardware/$BOARD/output/schematic.json
happy analyze pcb        hardware/$BOARD/$BOARD.kicad_pcb --output hardware/$BOARD/output/pcb.json --proximity
happy review             hardware/$BOARD --output hardware/$BOARD/output/review.md
```

The `review` output is a structured markdown report covering: subcircuit detection, power tree, decoupling adequacy, EMC pre-compliance (44 rule checks), thermal hotspots, and component cross-reference against datasheets. Read the full report and summarize findings grouped by severity (Critical / High / Medium / Low).

### Step 3 — Check approved parts compliance

Compare all MPNs in the schematic against `approved_parts.csv`. For any component without an approved MPN, flag it and propose the nearest approved alternative by function (regulator→regulator, cap→cap with matching package/value).

```bash
# There's no off-the-shelf tool for this — extract MPNs from the kicad-happy
# schematic.json output and diff against approved_parts.csv.
# Example pattern:
jq -r '.components[] | [.reference, .mpn] | @tsv' \
   hardware/$BOARD/output/schematic.json > /tmp/used_parts.tsv
# Then compare against approved_parts.csv
```

### Step 4 — Present the review

Organize the response as:
1. **Blocker issues** (ERC errors, DRC errors, non-approved parts, EMC criticals)
2. **Should-fix before fab** (decoupling gaps, thermal risks, DFM issues)
3. **Nice-to-have** (silkscreen, test points, documentation)
4. **Clean things to note** (what's working well)

Do not recommend re-ordering or mass-changing without explicit user go-ahead. The user's judgment on their own design outweighs the tool's suggestions.

## Workflow 3 — Freeze a release

**Trigger phrases:** "freeze release," "tag release," "prepare for fabrication," "generate gerbers for v1.0," "ship to JLC/PCBWay," "release the board."

Use `scripts/freeze-release.sh`:

```bash
./tools/freeze-release.sh v0.1-eval
```

This script:
1. Verifies the working tree is clean (no uncommitted changes)
2. Runs ERC + DRC on every board; aborts on any error
3. Runs KiBot with the `RELEASED` variant for every board
4. Copies outputs into `releases/<version>/<board>/`
5. Commits the release folder
6. Creates and pushes a git tag `<version>`

On GitHub, pushing the tag triggers the CI workflow's release job, which builds the full fab package and attaches it to a GitHub Release.

### What gets generated per board

- Gerber X2 files (ZIP, fab-ready)
- Excellon drill files (PTH + NPTH)
- IPC-D-356 netlist (for fab electrical test)
- Schematic PDF (one per sheet + combined)
- Board PDFs (top copper, bottom copper, silkscreen, assembly)
- Interactive HTML BOM (ibom)
- Pick-and-place CSV (centroid file)
- STEP 3D model (for mechanical handoff)
- BOM XLSX with MPN, distributor part numbers, stock, pricing

## Key integration points

### KiBot config (`.kibot.yaml`)

Per-product, lives at product root. Uses KiBot variants tied to project phase:
- `DRAFT` — schematic PDF + BOM only (no ERC required)
- `PRELIMINARY` — + PCB PDFs, no DRC required
- `CHECKED` — + ERC/DRC enforced
- `RELEASED` — + gerbers, drill, IPC-356, STEP, ibom, assembly docs

CI picks the variant based on branch: `dev`→DRAFT, `main`→CHECKED, `tag v*`→RELEASED.

### CI workflow (`.github/workflows/hardware-ci.yml`)

Triggers on push/PR touching `hardware/**`. Jobs:
1. **erc-drc** (always) — runs kicad-cli on every board
2. **analyze** (PR only) — runs kicad-happy, posts review as PR comment
3. **release** (tag `v*` only) — runs KiBot RELEASED variant, attaches artifacts to GitHub Release, commits `releases/<tag>/` back to main

### Approved parts enforcement (`approved_parts.csv`)

CSV columns: `mpn, manufacturer, alt_mpn_1, alt_mpn_2, lifecycle_status, preferred_distributor, min_qty_price, package, value, function, notes`.

The CI `erc-drc` job should include a step that extracts all MPN fields from every schematic and fails the build if any are not in `approved_parts.csv`. This is the startup-specific enforcement layer that distinguishes a templated workflow from an ad-hoc one.

## When *not* to use this skill

- Pure firmware questions with no hardware involvement → use normal coding flow
- KiCad UI questions ("where is the net highlighter?") → answer directly, no tooling needed
- Component value calculations (resistor divider, filter cutoff) → answer directly
- Quick schematic reading ("what does this net do?") — only open the file, don't invoke the full review pipeline
- One-off helper scripts unrelated to the product structure → don't scaffold a whole product

## Reference files

- `references/kicad-happy-integration.md` — installation, API keys, invocation patterns
- `references/release-workflow.md` — detailed release process, rollback procedures
- `references/approved-parts-format.md` — CSV schema and enforcement details

## Version compatibility

- **KiCad:** 8.x and 9.x (file format checked at skill invocation; 7.x and earlier require manual migration)
- **KiBot:** v1.8+ (uses the GitHub Action `INTI-CMNB/KiBot@v2`)
- **kicad-happy:** v2.0+ (first stable release; supports KiCad 5–10)

Pin these versions in `.kibot.yaml` and the CI workflow so builds are reproducible.
