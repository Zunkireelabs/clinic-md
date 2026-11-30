# Brief: Home card details (165-A, no SQL) · CMD-165

Builder C. Branch `fix/CMD-165-card-details`. Split approved by the lead 2026-11-29: 165-A is this ticket; 165-B (SQL, migration 030:
Why line + View record, practitioner "Tomorrow you have N", tile opening hours) and three DECIDE tickets (discount limit, outage reason,
walk-ins) are separate.

## Step 0 findings (short)
| Item | Data | In 165-A? |
|---|---|---|
| Assigned by chip | `home_needs_you` payload already has `assigned_by_name` | yes |
| Open patient | `ref.customer_id`, patient route exists | yes |
| Paused at {time} | `home_agents_status.since` already returned | yes, only when set |
| Blocked | `act_work_approve` passes the message code through (`NO_CONSENT` from `act_message_send`) | yes, NO_CONSENT only |
| "reminded twice" | an open `not_confirmed` flag is raised only after two reminders (CMD-150 §2) | yes, fixed copy |
| Open tomorrow | calendar reads only `?booking` and `?newBooking`, no date | **left out** |
| Open/View conversation | no Inbox route on main | **left out** (comment in code) |
| Banner Details / Raise budget | no Agents Usage route on main | **left out** |
| Why + View record, practitioner tomorrow, tile hours | needs SQL | 165-B |
| Discount limit, outage reason, walk-ins | no data | DECIDE tickets |

## Lead's answers
Blocked copy comes from the FND · Agent patterns board: yellow "Blocked" chip + "<what>: no consent for <channel>"; the board's
"Ask for consent" link is left out (no feature). Map only provable codes; anything else keeps the generic "Not sent" card.
Hide what has no feature. No calendar params in this ticket.

## Gates
`npm test`, `npm run build`; screenshots at 1440 in `docs/qa/CMD-165/`.
