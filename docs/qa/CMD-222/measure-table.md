# CMD-222 measured pass: CalFrontDeskDay board vs the app (2026-12-02)
Both measured in the same browser at 1501x900 (so the app's page content box is 1144 px wide, like the board's), computed styles and rects, relative to the toolbar's top-left corner. Fonts: Figtree loaded in both (checked via document.fonts). App at 4c683ab + the fixes in the commit that follows it. Scripts: scratchpad measure.js / cmp.py / card.js / g2.js. App data = night seed (names carry "CMD-222 "), board = mock copy, so text widths that depend on copy differ by design.

| # | Element | Board | App (after fixes) | Fixed? |
|---|---|---|---|---|
| 1 | Page padding | 24/32/32, gap 24 | content box 1144 at 1501 wide; toolbar→strip gap 24, strip→grid 24, grid→legend 24 | Match (the shell gutter is A's) |
| 2 | Toolbar gaps | 8 | 8, 8, 8, 8 (was 6/4/4/6/6) | Fixed |
| 3 | Today | 62x36, pad 12, r10, 14/500 | 62x36, pad 12, r10, 14/500 (was pad 10, 61 wide) | Fixed |
| 4 | Prev / Next | 36x36, r10 | 36x36, r10 (was 32 wide); font weight 500 vs 400 is invisible on an icon | Fixed |
| 5 | Date title | h36, 17/600, pad 8 | h36, 17/600, pad 8; width differs only by copy ("Tuesday 1 December") | Match (copy) |
| 6 | Dropdowns | h36, pad 12, r10, 1px rgba(0,0,0,.16), 14/500 | h36, pad 12, r10, same border, 14/500; 139.6 / 168 wide both (was pad 10) | Fixed |
| 7 | View segment | group pad 2 gap 2 r10; buttons h32 pad 12 r8, 14/500; 248.3 wide | same; 248.3 wide (was pad 8) | Fixed |
| 8 | More (⋯) | 36x36 | 36x36 (was 32) | Fixed |
| 9 | New booking | h36 pad 12 r10 14/500, 129.9 wide | h36 pad 12 r10 14/500, 129.9 (was pad 10) | Fixed |
| 10 | Needs attention label | 13/600, lh 18.8 | 13/600, lh 18.8 (was lh 16) | Fixed |
| 11 | Strip card | pad 8 10, r10, 1px line, gap 10, h51.8 for a 2-line text | pad 8 10, r10, gap 10, 341.3 wide, h51.8 (was 68.7 with 3 lines and lh 1.45) | Fixed. A card with long copy still wraps to 3 lines (e.g. "CMD-222 Unassigned Uma" in the third card): that is copy length, not layout |
| 12 | Strip icon | 24x24 round | 24x24 round | Match |
| 13 | Strip text | 13px, lh 1.3 | 13px, lh 1.3 (the inner `strong` was inheriting 1.45; fixed by `line-height: inherit` on the calendar root) | Fixed |
| 14 | Strip action | h28 pad 10 r8, 12/600 | h28 pad 10 r8, 12/600, 85.8 wide (was 13px, 89.9 wide) | Fixed |
| 15 | Strip "clear" state | pad 8 12 r10 13px | same classes (unchanged); not rendered in the seeded day | Not measured |
| 16 | Grid frame | r12, 1px line, white, 24 below strip | r12, 1px line, 24 below strip | Match. Frame height follows the viewport (board is a fixed 1000 px board) |
| 17 | Header row | 55.8 with a late chip, gutter 56 | 55.8 (was 57.8 from a 2 px chip margin; removed), gutter 56 (was 64) | Fixed |
| 18 | Column avatar | 28x28 round, 11/600 | 28x28 round, 11/600 | Match |
| 19 | Column name / sub | 13/600 lh 18.8 / 12 lh 17.4 | 13/600 lh 18.8 / 12 lh 17.4 (was lh 16.3 / 15, and sub 13px) | Fixed |
| 20 | Unassigned column | 132 wide, 13/600 + 12 | 132 wide, same | Match |
| 21 | Hour label | 11px, lh 15.9, right edge 49, top = line − 7 | 11px, lh 15.9, right 49, top = line − 7 (was right 56, top −10) | Fixed |
| 22 | Hour height | 88 px | 88 px (was 72) | Fixed in 4c683ab |
| 23 | First hour | grid starts at the first row; no label on the first line | grid has a 12 px top pad and scrolls to the opening hour; the opening hour's label is shown, 5 px below the header, fully visible (not cut). A 9 am row above it is scrollable | Reason: kept so the first label is readable; board draws no label on its first line. Needs a decision |
| 24 | Booking card box | inset 4 L/R, top +2, h −4, pad 5 8, r8, 1px rgba(0,0,0,.14), gap 1 | same (inset added in 4c683ab) | Fixed |
| 25 | Card name | 13/600 lh 1.3 (16.9) | 13/600 16.9 (was 15) | Fixed |
| 26 | Card time/treatment | 12px lh 15.6 | 12px lh 15.6 (was 13px, 14) | Fixed |
| 27 | Status text row | 11/600, lh 15.95, 2 px above | 11/600 lh 15.95, mt 2 (was lh 13, no margin) | Fixed |
| 28 | Chips | h18 pad 6 pill 11/600 | h18 pad 6 pill 11/600 | Match |
| 29 | Agent mark | 18x18 round, spark 11 | 18x18 (unchanged) | Match |
| 30 | Done / running-over / dashed unassigned | opacity .55 / dashed ext / dashed #4b3900 on #fff8e1 | same styles (seen in the 1 Dec shots) | Match |
| 31 | Card extra line | none | tall cards in Dentist mode show a third grey line "Chair 1" (existing app line, not on the board) | DIFFERENCE, not removed: it is information; needs a decision |
| 32 | Lunch / not-working | r8 neutral 11px / hatch rgba(0,0,0,.04) | same | Match |
| 33 | Legend | 12px lh 17.4, gap 14, row h18 vs 20 | 12px lh 17.4, gap 14; row 18 vs 20 (board chips are 20 high in the legend, app 18) | Fixed font; 2px row height left |
| 34 | Hover card | board hovercard() | text-xs→12px for chips/note; not otherwise measured | Partly |
| 35 | Panel | board sheet() | not measured in this pass | Not done |
| 36 | Impeccable comp-diff | n/a | skipped (blocked for A too) | Skipped |

Other root causes found: `font-body`/`font-data`/`font-heading` classes forced Inter on the calendar controls (removed, so they inherit the shell's Figtree); `text-xs` is 13 px in this theme (set 12 px explicitly); the global `* { line-height: normal }` removed the board's 1.45 (restored for the calendar root only: `.cal-board`).
