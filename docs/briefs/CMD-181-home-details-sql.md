# Brief: Home details, the SQL half (CMD-181)

Builder C. Branch `feature/CMD-181-home-details-sql`, on top of CMD-165's f2a1f73. Migration **030** (claimed in Plane). Follows `docs/briefs/CMD-165-card-details.md`.

## What
| Part | How |
|---|---|
| "Why: last visit 18 May · no upcoming booking · messages allowed on WhatsApp." + "View record" on drafts | `home_needs_you` adds `payload.why` = `{last_visit, has_upcoming, channel, consent}` (facts only). The screen writes the sentence and leaves out a part whose fact is missing. View record links to the patient. |
| Branch hours on the manager tiles ("3 chairs, 9:00 to 6:00") | `home_today` tiles add `open_time` / `close_time` (one branch in scope, real hours; else NULL, and the screen leaves them out). |
| Practitioner "Tomorrow you have N patients, the first at 10:00." | **No SQL.** Correction to step 0: `home_today` already returns `tomorrow_total` (own bookings for a practitioner) and `tomorrow_first`. Client only. |

## Decisions
- `CREATE OR REPLACE` of the two functions, payload keys only; same signatures, still SECURITY INVOKER. Rollback restores the 025 bodies.
- Facts are read as the caller, so RLS still applies (practitioners get no drafts at all, so no Why facts).
- "Messages allowed" = the latest `patient_channels` row for the patient, the draft's channel and purpose (default service) is `agreed`. Any other status leaves the part out.
- `last visit`, not the board's "last cleaning": the fact is the last Completed booking, whatever the treatment.
- "no upcoming booking" = no Pending/Confirmed booking dated today or later. Shown as a fact only when the patient is known.

## Gates
`npm test`, `npm run build`, `npm run test:rls` (local), 009 sweep and FUNC section clean, `EXPLAIN ANALYZE` of `home_needs_you` in the hand-back.
