# UI/UX Audit — Notifications Screen

Date: 2026-11-24
Files: `lib/screens/notifications_screen.dart`, push handling in `lib/main.dart` (`_listenPushMessages`)
Opened from: bell icon on Home and Feed.
Method: code walk-through of every icon, tap target and state (no device run).

## Every icon / option checked
| Element | Action | Status |
|---|---|---|
| ← Back | pop | OK |
| "FOLLOW REQUESTS · N" list | — | Only content type shown |
| Request row (avatar + name) | → athlete profile | Works |
| Confirm pill | accept follow | Works |
| Delete pill | decline follow | Works; no confirm/undo |
| Busy spinner per row | while responding | OK |
| Empty "You're all caught up" (bell) | — | OK |
| Error "Couldn't load notifications" + Retry | reload | Works |
| Pull to refresh | reload | Works |

## P1 — Missing Core Function

1. **Only follow requests are shown**
   - Problem: the screen is a follow-request inbox. Reactions, comments, new followers and plan updates never appear, even though social push sends them. A user who gets a "X reacted to your run" push finds nothing here.
   - Fix: an activity list (reactions, comments, new followers, accepted requests) with unread state; follow requests as a section on top.

2. **Tapping a push notification goes nowhere**
   - Problem: `onMessageOpenedApp` only logs; no `getInitialMessage` for cold start; foreground messages are dropped silently.
   - Fix: route by payload (run → Activity detail, follow → profile / Notifications), handle cold start, show an in-app banner for foreground messages.

## P2 — UX Gaps

3. **"Delete" wording, no undo** — declining is labelled "Delete" and is instant; use "Decline" and an Undo snackbar.
4. **Pills are small `GestureDetector`s** — ~34px tall, no Semantics/ripple; make them ≥44px buttons with labels ("Confirm Alex's follow request").
5. **No unread badge / mark-as-read** — ties to the missing bell badge on Home and Feed.
6. **Bare spinner on load** — use a few skeleton rows.
7. **No link to notification settings** — add a gear in the app bar once Settings has notification preferences.

## Fix status (2026-11-28)

All 7 handled. Not committed, not device-checked. Push delivery itself still not live (send-social-push secrets pending), so routing is untested end-to-end.
1. Activity list (`lib/services/notifications_service.dart`): cheers + comments on your runs (`activity_reactions` / `activity_comments` joined `runs!inner` on owner) and accepted follows, last 30 days, newest first; profiles via `public_profiles` (`SocialService.profilesFor`). No new table. Follow requests stay on top. Accepted-request events can't be listed (no accepted_at column).
2. `lib/services/push_router.dart`: `appNavigatorKey` / `appMessengerKey` on MaterialApp; reaction/comment → own run by cloud id (`DatabaseService.getRunByCloudId`, `screens/open_own_run.dart`), follow/follow_accept → profile, follow_request → Notifications; cold start via getInitialMessage; foreground → floating banner with View.
3. "Delete" → "Decline"; row disappears, server delete only after the 5 s Undo snackbar closes without Undo.
4. Confirm / Decline = 44px Material buttons, spoken "Confirm Arun's follow request".
5. Unread: `notifications_last_seen` pref; new items get a dot + tint; bell badge on Home + Feed = requests + unread activity (`unreadCount`), refreshed via `seenTick`.
6. Skeleton rows while loading.
7. Gear in the app bar → Settings.
Follow-up (user, 2026-11-28): in activity rows the photo (`activity-avatar-*`) and the name (TapGestureRecognizer) open the person's profile; the rest of a cheer/comment row still opens the run. Screen readers get an "Open X's profile" custom action.
