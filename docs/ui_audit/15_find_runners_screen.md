# UI/UX Audit — Find Runners

Date: 2026-12-04
Files: `lib/screens/athlete_discovery_screen.dart`, `AthleteRow` in `lib/screens/athlete_list_screen.dart`
Opened from: Feed header, You tab.
Method: code walk-through (no device run).

## Works
Search box (debounced), Clear, five suggestion sections, Recent ✕ / Clear, Follow / Follow back / Requested, row → profile, loading shapes, error + Try again, partial-failure line.

## P1 — Bugs
1. **Stale after visiting a profile** — follow, unfollow or block there and the row still shows the old button; a blocked person stays listed.
2. **Unfollowing a private runner has no confirm here** (the profile asks first); one tap loses access.

## P2 — UX gaps
3. **Keyboard opens on arrival** and covers the suggestion sections; scrolling doesn't close it.
4. **Follow button is 32 px tall** (touch floor 44).
5. **Results flash to placeholders on every keystroke.**
6. **No pull to refresh.**
7. **A broken photo URL leaves a blank circle** (no initials fallback; affects every avatar).
8. **No way to hide a suggestion** you don't want.

## Fix status
All 8 fixed 2026-12-04. Not committed, not device-checked. Hidden suggestions are stored on the phone (`HiddenSuggestions`); search still finds them.

## Skill re-check (2026-12-09, ui-ux-pro-max checklist)
Text size: fine at 1.5x and 2x on 375 px. New:
- **P2 — search hint contrast** 2.9:1 dark / 1.8:1 light (needs 4.5).
- **P2 — search box has no accessible name** (hint only).
- **P2 — my Follow / ✕ areas are 44 px; Android guidance is 48.**

Skill re-check items fixed 2026-12-09 (hint contrast via tokens, search labelled, 48 px Follow / ✕).
