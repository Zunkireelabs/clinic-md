# Impeccable on ClinicMD (CMD-227, OPS-212)

Impeccable is a UI design-quality tool: a rule checker plus design skills. It is installed at **project scope**,
pinned to npm `impeccable@4.12.1` (engine 0.1.33), with **telemetry off** (`.impeccable/config.json`).
The design hook and live mode are **off**. Do not turn them on without Sadin's OK.

## What is in the repo
- `.claude/skills/impeccable/` and `.claude/agents/impeccable-*.md`: the skill and its helper agents.
- `.impeccable/config.json`: `telemetry: false`.
- `DESIGN.md`: the design system in Impeccable's format, restated from `docs/DESIGN-DIRECTION.md`.
  **`docs/DESIGN-DIRECTION.md` wins** if they disagree; change it first.
- `PRODUCT.md`: created by `/impeccable init` (an interview, so a person must answer). Not yet written.

## Setup on a fresh checkout
The skill files come with the repo. The checker engine downloads once to `~/.impeccable/bin/` on first use.
Run `npx impeccable@4.12.1 telemetry off` once per machine (it is a per-user setting too).

## How to use it
1. **Rule check a running screen** (local preview only):
   `npx impeccable@4.12.1 detect http://127.0.0.1:4029`
   **Never point it at app.clinicmd.pro.** Tell the lead session first: it switches branches on that preview.
2. **Check source:** `npx impeccable@4.12.1 detect src/` (no browser needed).
3. **Mockup match (comp-diff):**
   render a fresh board `tools/mockups/render-board.sh <module> <Board> board.png` (1440 wide), capture the built
   screen at the same width, then
   `npx impeccable@4.12.1 comp-diff --comp board.png --build build.png --threshold <N>`.
   **The pass mark is not calibrated for ClinicMD.** Upstream's 72% was set on its own AI comps. Treat the
   score as a similarity hint and read the side-by-side and heatmap; it does not name CSS differences.
4. **In Claude Code:** `/impeccable critique`, `audit`, `polish` read `DESIGN.md`. Where they conflict with
   `docs/DESIGN-DIRECTION.md`, the direction file wins.

## Reading the findings: legacy screens will light up
`DESIGN.md` describes the target (Astryx) scale. Screens not yet moved to Astryx use the old scale, so a scan of
`src/` reports hundreds of `design-system-font-size` and `design-system-color` advisories (first run: 516 and 51;
the app mostly uses `text-[11px]`, `text-[13px]`, `text-[10px]` against the 12/14/17/20/24 ramp). That is
migration debt, not a `DESIGN.md` error. Judge only screens that have moved to Astryx, or run with `--no-advisory`.

## Accepted risks (Sadin, 2026-12-01, pilot skipped)
- The safety review was partial (README only; source and engine binary not audited).
- The comp-diff pass mark is not calibrated.

## Remove
`rm -rf .impeccable .claude/skills/impeccable .claude/agents/impeccable-*`, drop the Impeccable block in
`.gitignore`, then `rm -rf ~/.impeccable`.
