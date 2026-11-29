# Brief: Agent activity page and read (CMD-172, 172-A)

Builder C. Branch `feature/CMD-172-agent-activity`, stacked on CMD-181's 7a60705 (Home's `DoneByAgents` header is touched by 165, 181 and this ticket). Migration **032** (claimed in Plane).
Boards: canvas "ClinicMD Mockups", Agents activity boards (Front desk Normal / Loading / Empty / Error / Paused, Manager, Owner, Read-only).

## Decisions (lead, 2026-11-29)
- A page at `/:org/agents/activity`: route + page header only. No Agents / Clinic brain / Usage tabs and no sidebar item (CMD-91 adds them); the entry is Home's "See all agent activity" link. Self-contained so CMD-91 can wrap it.
- Roles: staff, manager, admin, admin_viewer (read-only, no Undo). A practitioner is refused: 42501 in SQL and a route guard.
- Window: "Today and yesterday" only. Chips: All / Undone / Failed (no "Needs a look"). Filters: agent, branch (admin / admin_viewer), search by patient name or action name.
- Rows: `actor_kind` agent, rule, system. A person's approval shows as the row's "How" (`approved_by`), not as its own row. "How" parts we do not store (level, matched rule text, failure detail) are left out; a failure shows the plain message of its `error_code`.
- Paging: keyset in SQL (`created_at, id`); a plain "Load more" at the end of the table only when `has_more` is true.
- Left to 172-B: Needs a look, Retry, Call, Export, the paused System row, other ranges. The Weekly review card is its own ticket.

## SQL (032, read only)
`agent_activity(p_branch, p_filter, p_agent, p_search, p_before_at, p_before_id, p_limit)` -> `{since, rows, has_more, counts, today}`. SECURITY INVOKER; scope through `_home_scope`; raw facts only (the screen writes the sentences, like CMD-150). Rollback drops it.

## Gates
`npm test`, `npm run build`, `npm run test:rls` (local), 009 sweep + FUNC clean, `EXPLAIN ANALYZE` on about 1M `action_log` rows, 1440 screenshots for each state and read-only.
