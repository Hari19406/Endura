# UI/UX Audit — Invite Friends

Date: 2026-12-09 (ui-ux-pro-max checklist + 1.5x / 2x text run on a 375 px phone)
Files: `lib/screens/invite_friends_screen.dart`, `lib/widgets/redeem_referral_code_sheet.dart`
Opened from: Settings ("Invite friends") and the You header (gift icon), Android only.

## Every control checked
| Element | Action | Status |
|---|---|---|
| Back | leave | No name |
| Generate referral code / Share invite | server call / share sheet | Works; not announced as buttons |
| Copy (icon) | copies the code | Works |
| Invite another friend | new code | Works |
| Older codes | expand | Works; expanded state not announced |
| Have a referral code? → sheet | enter, Apply | Works; Apply ~38 px, errors not announced |
| Pull to refresh | reload | Works (not on the error screen) |

## P1 — Bugs
1. **Visible before the backend is live** — the entry points show on every Android build, but the referral database changes are NOT on production (the migration job failed). Opening the screen there shows "We couldn't load your referrals." Don't ship a build with these entry points until the migration is applied, or hide them behind a switch.
2. **Primary buttons aren't announced** — "Generate referral code", "Share invite" and the sheet's "Apply" are plain tap areas (no button role, no busy state); the back arrow has no name.

## P2 — UX gaps
3. **Spinner while loading**, and the error screen can't be pulled to refresh.
4. **Error and status text isn't announced** (the sheet's "That code isn't valid" etc.).
5. **Apply is ~38 px high** (48 needed); the code field has only a hint as its name.
6. **Expandable "other unused codes" doesn't say expanded / collapsed.**
7. **Terms are one 12 px paragraph** at the bottom (yearly limit, expiry, billing). Fine print is OK, but the yearly limit deserves to sit beside the counters.

Text size: fine at 1.5x and 2x.

## Fix status
All 7 handled 2026-12-09. Not committed, not device-checked.
1. New switch `referralsLive` (lib/services/referral_service.dart), OFF: hides Invite friends in Settings and You, the onboarding "referral code" link and the startup reward sync. Turn it on once `20261106182631_referral_system.sql` is applied to production. Tests run with it on (`test/flutter_test_config.dart`).
2. Generate / Share / Apply are real buttons with names; Back has a name.
3. Card-shaped loading placeholders; the error screen can be pulled to refresh.
4. The sheet's error is announced; code field named "Referral code".
5. Apply is 48 px high.
6. "Other unused codes" announces expanded / collapsed.
7. "N of M referrals used this year" now sits under the counters.
