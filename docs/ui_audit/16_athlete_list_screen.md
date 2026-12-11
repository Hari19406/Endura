# UI/UX Audit — Followers / Following list

Date: 2026-12-04
Files: `lib/screens/athlete_list_screen.dart`, `SocialService.followers / following`
Opened from: Athlete profile and You tab counts.
Method: code walk-through (no device run).

## Works
Back, row → profile, private lock, Remove on your own followers (confirms, spinner, error), error + Retry.

## P1 — Bugs
1. **Silently stops at 100 people** (no paging), while the count can be higher.
2. **Random order** — the query has no ordering.
3. **Wrong remove warning** — says they must follow again "to see your private activity", which isn't true for a public account (they can still see it).
4. **Stale after visiting a profile** — unfollowed or blocked people stay listed.

## P2 — UX gaps
5. **No Follow buttons** — you can't follow back from your followers; no "Follows you"; your own row isn't marked "You".
6. **No search in the list.**
7. **Spinner, no pull to refresh.**
8. **Empty state is just "Nobody here yet."** — no next step (Find runners).
9. **Can't switch between Followers and Following**, and the title doesn't say whose list.
10. **Remove button is 32 px tall.**

## Fix status
All 10 fixed 2026-12-04. Not committed, not device-checked. Paging is 30 per page, newest follow first. Name search covers loaded people plus the first 50 app-wide name matches checked against the list.

## Skill re-check (2026-12-09, ui-ux-pro-max checklist)
Text size: fine at 1.5x and 2x on 375 px. New:
- **P2 — search hint and row chevrons** use the faint grey (2.9:1; text needs 4.5, icons 3).
- **P2 — search box has no accessible name.**
- **P2 — Follow / ✕ / Show more areas are 44 px; Android guidance is 48.**

## App-wide token note
`textFaint` is used 58 times and fails contrast (dark 2.9:1, light 1.8:1). Light `textTertiary` is 4.35:1 on the page background (just under 4.5; about #707070 passes). A token change would fix all screens at once.

Skill re-check items fixed 2026-12-09 (tokens, search labelled, 48 px). `textFaint` and light `textTertiary` darkened app-wide (all four secondary greys now 4.5:1+; test/theme/text_token_contrast_test.dart).
