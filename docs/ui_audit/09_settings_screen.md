# UI/UX Audit — Settings Screen

Date: 2026-11-24
Files: `lib/screens/settings_screen.dart`
Opened from: You tab gear icon.
Method: code walk-through of every icon, row and state (no device run).

## Every icon / option checked
| Section | Row | Action | Status |
|---|---|---|---|
| — | ← Back | pop | OK |
| SUBSCRIPTION | Pro card (crown / seal ✓) | → Paywall (free) / details (Pro) | Works |
| | Manage Subscription (card icon) | opens Google Play subscriptions URL | Android-only |
| | Invite friends (gift) | → Invite screen | Works |
| APPEARANCE | Theme: Light / Dark / System | switch theme | Works (`GestureDetector`) |
| UNITS | "Use metric (km)" switch | km ↔ miles + snackbar | Works |
| TRAINING | Voice coaching switch | on/off + snackbar | Works |
| DEVICES | Heart rate monitor (heart) | pair sheet | Works |
| | Running cadence sensor | pair sheet | Works |
| | Health Connect / Apple Health (shield) | → import status | Works |
| | Max heart rate (heart) | dialog: Save / Use automatic / Cancel | Works |
| ACCOUNT | Backup row (cloud ✓ / ⚠) | back up now + snackbar | Works |
| | Sign out | confirm (warns about unsynced runs) | Works |
| DATA | Delete account | confirm → delete, error dialog on fail | Works |

## P1 — Trust / Store Requirements

1. **No Privacy Policy / Terms links**
   - Problem: Settings has no legal links (only the auth and paywall screens do). Apps with accounts + subscriptions are expected to expose these in-app at any time.
   - Fix: add an ABOUT section with Privacy Policy, Terms, and app version.

2. **"Manage Subscription" is hardcoded to Google Play**
   - Problem: always opens the Play Store URL with "Opens Google Play subscriptions" — wrong on iOS.
   - Fix: use the platform's management URL (RevenueCat `managementURL`), and per-platform copy.

## P2 — UX Gaps

3. **No Restore Purchases in Settings** — only on the paywall; add it under Subscription (expected on iOS).
4. **No notification preferences** — social push (follows, reactions, comments) can't be turned on/off here.
5. **No Feedback & Support link** — only at the bottom of You → Stats; add it here.
6. **Units as an on/off switch** — "Use metric (km) / switch off for miles" is awkward; use a km | mi segmented control.
7. **"Settings saved" snackbar on every toggle** — green toast each time is noisy; the switch itself is feedback.
8. **Voice coaching copy ignores units** — "every km" even for miles users.
9. **Theme options are `GestureDetector`s** — no Semantics/selected state for screen readers; use radio/segmented semantics.
10. **No account info** — signed-in email / profile shortcut isn't shown, so users can't tell which account they're on before signing out or deleting.

## Fix status (2026-11-28)

All 10 handled. Not committed, not device-checked.
1. ABOUT section: Privacy Policy + Terms (shared `lib/utils/legal_links.dart`, now also used by auth + paywall) and the real version via `package_info_plus` ("Endura 1.0.7 (21)"; the old hardcoded "v1.1.0" was wrong).
2. Manage Subscription uses `RevenueCatService.managementUrl()` (CustomerInfo.managementURL), falling back to App Store / Google Play by platform, with per-platform copy.
3. Restore Purchases row (for Pro and non-Pro) with result snackbar.
4. NOTIFICATIONS → "Social notifications" (pref `social_push_enabled`, default on). Off clears `profiles.push_token`; `_saveToken`/token refresh skip upload while off. Per-type switches need schema + edge-function change — not done. Social push itself still not live (secrets pending).
5. Feedback & Support — added with 06 You.
6. Units: km | mi and °C | °F segmented choices (48px, selected semantics).
7. "Settings saved" toast removed.
8. Voice copy: "every km" / "every mile".
9. Theme options: same segmented buttons with selected semantics.
10. ACCOUNT: "Signed in as <email>" row; Sign out subtitle no longer repeats the email.
