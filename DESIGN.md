---
name: ClinicMD
description: Neutral, modern, premium clinic software on Astryx. Colour appears only when it means something.
colors:
  page: "#f1f1f1"
  card: "#ffffff"
  line: "rgba(0, 0, 0, 0.08)"
  text-primary: "#000000"
  text-secondary: "#474747"
  accent: "#1b1b1b"
  on-accent: "#ffffff"
  neutral-fill: "rgba(0, 0, 0, 0.06)"
  chip-person-bg: "#e2e2e2"
  chip-person-text: "#1b1b1b"
  state-ok-bg: "#bce0bb"
  state-ok-text: "#00490b"
  state-attention-bg: "#fae19e"
  state-attention-text: "#4b3900"
  state-problem-bg: "#ffc4be"
  state-problem-text: "#76000c"
  agent: "#7B2FF7"
  agent-muted: "#F1EAFF"
  on-agent-muted: "#5A1FCF"
typography:
  heading-1:
    fontFamily: "Figtree, Noto Sans Devanagari, sans-serif"
    fontSize: "24px"
    fontWeight: 600
  heading-2:
    fontFamily: "Figtree, Noto Sans Devanagari, sans-serif"
    fontSize: "20px"
    fontWeight: 600
  heading-3:
    fontFamily: "Figtree, Noto Sans Devanagari, sans-serif"
    fontSize: "17px"
    fontWeight: 700
  body:
    fontFamily: "Figtree, Noto Sans Devanagari, sans-serif"
    fontSize: "14px"
    fontWeight: 400
  supporting:
    fontFamily: "Figtree, Noto Sans Devanagari, sans-serif"
    fontSize: "12px"
    fontWeight: 400
rounded:
  inner: "6px"
  element: "10px"
  container: "12px"
  badge: "9999px"
spacing:
  unit: "4px"
  card-padding: "16px"
  section-gap: "24px"
components:
  button-primary:
    backgroundColor: "{colors.accent}"
    textColor: "{colors.on-accent}"
    rounded: "{rounded.element}"
    padding: "0 12px"
    height: "36px"
  card:
    backgroundColor: "{colors.card}"
    rounded: "{rounded.container}"
    padding: "16px"
  chip-agent:
    backgroundColor: "{colors.agent-muted}"
    textColor: "{colors.on-agent-muted}"
    rounded: "{rounded.badge}"
    height: "20px"
  chip-person:
    backgroundColor: "{colors.chip-person-bg}"
    textColor: "{colors.chip-person-text}"
    rounded: "{rounded.badge}"
    height: "20px"
---

# Design System: ClinicMD

Source of truth: `docs/DESIGN-DIRECTION.md` (CMD-72). This file restates it in Impeccable's format so the
checker and skills can read it. **If the two disagree, `docs/DESIGN-DIRECTION.md` wins**; change it first,
then this file. Values are Astryx's neutral theme tokens unchanged, except the three agent tokens.

## Overview

**Creative North Star: "Calm work software"**

Neutral, modern and premium, built on Astryx. White cards on a soft grey page, near-black text and buttons.
**Purple means an agent did it** and nothing else. Green, amber and red show state. The screen should be calm to
sit in all day, with the eye going straight to what needs a person. Premium comes from restraint: generous
whitespace, consistent alignment, few font sizes, almost no colour.

**Key Characteristics:**
- Borders over shadows; comfortable (not sparse) density on desktop.
- Colour only with meaning; state always has a word beside it.
- Agent actions are always visibly marked; plain, short, first-person agent voice.

## Colors

Neutral base, three state colours, one reserved agent purple.

### Primary
- **Near-black** (#1b1b1b): the primary button. Never a brand colour.

### Secondary
- **Agent purple** (#7B2FF7) and **agent chip** (#F1EAFF on #5A1FCF): anything an agent did, drafted or handed
  off; the copilot; "AI drafted".

### Neutral
- **Page** (#f1f1f1), **Card** (#ffffff), **Line** (black at 8%), **Text** (#000000), **Secondary text**
  (#474747), **Neutral fill** (black at 6%: secondary button, active sidebar item), **Person chip**
  (#e2e2e2 on #1b1b1b).
- State badges: green (#bce0bb / #00490b) confirmed, paid, done; yellow (#fae19e / #4b3900) needs you, waiting;
  red (#ffc4be / #76000c) urgent, failed, overdue.

### Named Rules
**The Reserved Purple Rule.** Purple is never a normal button, link, selected tab or decoration. If it is purple,
an agent was involved. The old brand purple is dropped from the staff app.
**The Word Beside Colour Rule.** State colours are for state only and never the only signal.
**The No Raw Hex Rule.** Components use theme tokens, never raw hex values.

## Typography

**Display and Body Font:** Figtree (Astryx neutral), paired with Noto Sans Devanagari for Nepali at the same
step, line height 1.6.

**Character:** plain and quiet. Sentence case everywhere, no all-caps labels. Tabular figures wherever numbers
sit in a column (times, money, counts). Mixed Figtree + Devanagari at small sizes is UNVERIFIED.

### Hierarchy
- **Heading 1** (600, 24px): page title.
- **Heading 2** (600, 20px): section title.
- **Heading 3** (700, 17px): card title.
- **Body** (400, 14px): body and control labels. Base rises to 16px on touch screens.
- **Supporting** (400, 12px): supporting text, badges.

## Layout

Astryx 4px spacing scale; cards 16 to 20px padding, sections 24px apart. App shell: left sidebar (clinic and
branch on top, eight items, Settings and user at the bottom). Record screens: header, tabs, centre content, side
column. Home order is fixed: greeting, Ask or tell, Needs you (left, wide), Today and Done by agents (right).
Phone: bottom bar with four tabs plus More; columns stack, tables scroll inside their own box, panels become
bottom sheets; touch targets at least 44px.

## Elevation & Depth

Flat by default. Cards have a one-pixel line and no shadow. Astryx's low shadow is used only for things that
float: the Ask or tell bar, menus, side panels, dialogs.

## Shapes

Corners: 6px inside controls, 10px buttons and inputs, 12px cards, fully round badges. Control heights 36px
(`lg`) on desktop, 32px (`md`) and 28px (`sm`) in dense places; badges 20px tall with 8px side padding.

## Components

### Buttons
- **Primary:** near-black on white text, 36px, 12px side padding, medium weight. One primary per card.
- **Secondary:** neutral fill (black at 6%). **Tertiary** (Reject): plain.
- Action order on proposals: main action, Edit (outlined), Reject (plain).

### Chips
- **Agent:** purple chip with the agent mark and name ("Follow-up agent drafted").
- **Person:** grey chip ("Booked by Dr. Sharma"). Agent then person when a person approved an agent's work.

### Approval card
Who and what; plain title; the proposal exactly as it will be sent; why (records used, with a link); actions.

## Do's and Don'ts

### Do
- Use Astryx components first; custom only where Astryx has none (the calendar).
- Show Undo beside anything an agent did that can be undone; skeletons not spinners; contrast at least 4.5:1.

### Don't
- No gradients, glass effects, coloured page backgrounds, decorative illustration, stripe-down-one-side cards,
  emoji as icons, purple as a brand colour, dashboards of charts on Home, more than one primary button in a card,
  "magic" or "AI-powered" labels, fake or mock AI.
