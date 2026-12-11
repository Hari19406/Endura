# Full-screen large-text pass (screens 01–35)

Method: `test/flutter_test_config.dart` now also sets a 360x800 phone view when
`--dart-define=TEXT_SCALE` is set (the old 800x600 default hid real overflows).
Every screen and onboarding test was run at 150% and 200%.

Result at 200%: 198 overflows -> 0. At 150%: 0.

## Fixed
- Activity detail: no-route placeholder, Route/Splits tab row, pace-zone and HR-zone rows, card headers with a trailing label.
- Paywall: legal links wrap, route marker label, price bar, plan option price column, trial tag, FREE/PRO column headings.
- Home: workout card action pill, "TODAY'S WORKOUT" row with weather chip.
- Manage plan: remove-plan sheet scrolls, "+ Add time", Danger zone heading.
- Run summary: "Pace & performance", "How did it feel?" heading. Share card quick actions wrap. Split strategy title. Photos add tile.
- Notifications: follow-request row stacks its buttons under the name at large text (the ListTile threw a layout error); empty state scrolls.
- Onboarding: goal, weekly-mileage and target-time pages scroll as one page at large text (`_PageBody`); info/distance chips, plan rows, build-plan ring, "Coming soon" badge, runs-per-week badge.

## Still failing under the probe (test artifacts, not app bugs)
About 29 tests at 200% / 13 at 150%: they tap a control that is now below the fold or off to the side (the page scrolls, the test doesn't). No overflows remain.

New test: `test/screens/large_text_full_screens_test.dart`.
