# UI/UX Audit — You Screen

Date: 2026-11-24
Files: `lib/screens/you_screen.dart` + `AthleteProfileHeader`, `WeekHeroCard`, `ConsistencyCard`, `TrendsCard`, `RecordsCard`, `ObservedPerformanceCard`, `WeatherPerformanceCard`, `HistoryTab`, `ShoeLockerView`
Method: code walk-through of every icon, tap target and state (no device run).

## Every icon / option checked
| Element | Action | Status |
|---|---|---|
| Search icon | → Find runners | Works |
| Gift icon (if referrals on) | → Invite friends | Works |
| Gear icon | → Settings | Works |
| Profile header: avatar / Edit profile | → Edit profile | Works (`GestureDetector`, no Semantics) |
| Followers / Following counts | → athlete list | Works (`GestureDetector`, no Semantics) |
| "Add your name" card | → Edit profile | Works |
| Tabs: Stats / History / Gear | switch tab | Tap only (no swipe) |
| Week hero: ‹ / › / "This week" | change week | Works |
| Consistency heatmap day | shows that day's info | Doesn't open the run |
| Trends range chips + chart tap | change range / inspect | Works; 5 tiny labels |
| Records: category / See all | → Best Efforts | Works |
| Observed performance / Weather performance | info / toggles | OK |
| Milestones "See all" | → Milestones | Works |
| "Feedback & Support ›" | → Feedback | Works; buried at bottom |
| History tab rows | → Activity detail, rename | Works; good Semantics |
| Gear: shoe tile / Add shoe | edit / add shoe sheet | Works (`GestureDetector`) |
| Loading / error | spinner / message + Retry | OK (spinner only) |

## P1 — Accessibility

1. **Profile header and gear tiles aren't real buttons**
   - Problem: Edit profile, Followers/Following, follow toggle, shoe tiles and "Add shoe" are bare `GestureDetector`s — no Semantics, no ripple, sizes not guaranteed ≥44px.
   - Fix: use `InkWell`/buttons with Semantics labels ("Followers, 12") and 48px min height.

## P2 — UX Gaps

2. **Heatmap day tap doesn't open the run** — selecting a day with a run should offer "Open run".
3. **Tabs can't be swiped** — `NeverScrollableScrollPhysics` on Stats/History/Gear (to avoid fighting the root swipe nav). At least make the tab bar's hit areas generous and consider an edge-swipe.
4. **Full-screen spinner on load** — a header skeleton already exists; extend it to cards so the screen doesn't blank on every refresh.
5. **Feedback & Support buried** — only at the very bottom of Stats; also surface it in Settings.
6. **Very long Stats tab** — ~9 cards (week, heatmap, trends, records, observed, weather, milestones…) with no grouping; consider collapsing lower-value cards.
7. **Small text** — tiny labels (<11px) in Trends (5), Consistency (3) and others.
8. **Hardcoded colours** — heatmap empty cells use `Colors.white/black` instead of tokens.

## Fix status (2026-11-28)

All 8 handled. Not committed, not device-checked.
1. New `lib/widgets/tappable.dart` (ripple via Ink, button semantics, 48px min). Used for Edit Profile, Follow, Followers/Following ("Followers, 12"), shoe tiles (spoken mileage) and Add a shoe.
2. Heatmap selected day → "Open run ›" (one run) / "Open runs ›" → picker sheet; opens the same Activity detail as History. `HeatmapRun.runId` added.
3. Kept tap-only on purpose (root swipe nav). Tab hit areas were already 52px — no change needed.
4. First load = header + tab + card shapes (`_YouLoadingSkeleton`); refresh keeps stats on screen; failed refresh = snackbar; error page copy "Couldn't load your stats." + 48px Try again.
5. Settings → SUPPORT → "Feedback & Support" (Stats link kept).
6. Section headings OVERVIEW · PROGRESS · MORE (not "THIS WEEK" — the week card already says "This week"). Nothing hidden.
7. All sub-11px text in Stats cards (Consistency, Trends, Week, Observed, Weather), PRO badge and shoe badges → 11px.
8. Heatmap empty cells = `c.textPrimary` at 6% (token), not Colors.white/black.
