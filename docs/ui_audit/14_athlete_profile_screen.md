# UI/UX Audit — Athlete Profile Screen

Date: 2026-12-04
Files: `lib/screens/athlete_profile_screen.dart`, `lib/widgets/athlete_profile_header.dart`, `lib/widgets/shoe_locker_view.dart`
Opened from: Feed card, Activity detail, athlete lists / search, Cheers list, Notifications, push tap.
Method: code walk-through of every icon, field and state (no device run).

## Every icon / option checked
| Element | Action | Status |
|---|---|---|
| Back | leave | Works |
| Avatar | none | Not tappable |
| Lock / PRO pill | status only | Works |
| Followers / Following | open list (only when you can view) | Works; counts not refreshed on return |
| Activities count | none | Dead end (no list anywhere) |
| Follow / Requested / Following | toggle, confirm for private unfollow, rollback on failure | Works |
| Edit Profile (self) | edit, returns updated profile | Works |
| Stats tab | week / all-time / records | Works |
| Gear tab | shoes; add / edit on own | Works |
| Private panel | locked message | Works; promises runs that aren't shown |

## P1 — Bugs

1. **Load errors look like facts or hang.** A network failure shows "This profile is unavailable or private." (`getAthlete` returns null), 0 followers / 0 following (`counts`), "no shoes in their locker" (`locker`). Nothing catches the other reads, so a throw leaves the spinner forever. No Retry, no pull-to-refresh.
2. **Follow state can be wrong.** If `followState` fails the button says Follow, even for someone already followed (and a private athlete you follow shows as locked).
3. **Header can overflow.** The header is fixed above the tabs and the private panel doesn't scroll; a long bio with large text on a small phone squeezes or overflows.

## P2 — UX gaps

4. **No runs on the profile.** You can follow someone but not see their activities here, although the private panel says "see their runs, stats and gear". Muted runs are meant to "stay on the athlete's profile" and currently show nowhere to others. Needs no migration (followers can already read runs).
5. **No relationship context.** No "Follows you" pill, no "Follow back" label (search rows have both), no "Followed by Mira + 2 others".
6. **No block or report for a person.** Only runs, photos and comments can be reported. Store user-content rules expect report and block. Needs a migration.
7. **Spinner on load** while other screens now use loading shapes.
8. **Small text** — record labels and units are 10 px (floor elsewhere is 11).
9. **Name repeated** in the app bar and directly below it.

## Fix status (2026-12-04)

All 9 built. Not committed, not device-checked; the block migration is NOT pushed.
1, 2. Errors show "Couldn't load this profile." + Try again; unknown counts show "–"; gear and activities have their own retry; a failed follow check fails the load; pull to refresh.
3. Header scrolls with the page (locked/blocked profiles are one list).
4. Activities tab (others only) with feed cards, "Show more" paging. No migration needed.
5. "Follows you" pill, "Follow back", "Followed by …" line.
6. Menu: Report / Block / Unblock; Settings → Blocked accounts. Migration `20261204174824_athlete_blocks.sql` (RLS enforced), tested on a local Postgres: `supabase/tests/referrals/blocks_db_test.mjs`.
7. Header-shaped loading placeholders. 8. 11 px floor. 9. App bar name appears after scrolling.

## Skill re-check (2026-12-09, ui-ux-pro-max checklist)
Text size: fine at 1.5x and 2x on 375 px (run in a widget test). New: **P2 — section labels (THIS WEEK, ALL-TIME, PERSONAL RECORDS) aren't announced as headings.**

Skill re-check items fixed 2026-12-09.
