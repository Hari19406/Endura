# Widget audit 8 – Onboarding / Manage plan (last group)

Widgets: `race_time_sheet`, `other_race_times` rows, `top_notice`, `redeem_referral_code_sheet` (hidden while `referralsLive` is false).

Probed at 2x text (`--dart-define=TEXT_SCALE=200`) with the onboarding and Manage plan tests.

## Fixed
- Race time sheet overflowed at 2x text: the content now scrolls.
- Distance chips were about 34px tall: now 48px minimum.
- "HH/MM/SS" wheel headings 10px -> 11px.
- Onboarding "Add a time for another distance" overflowed by 85px: text is Flexible and wraps.
- Race rows: distance label no longer a fixed 74px box (can grow to 110); "OTHER TIMES" and "NOT USED" 10.5 -> 11px.

## Checked, fine
- Top notice (wraps, live region), referral code sheet (Apply is a 48px Tappable).

Test: `test/widgets/race_sheet_notice_large_text_test.dart`.
