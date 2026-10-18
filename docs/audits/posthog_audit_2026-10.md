# PostHog Integration Audit — 2026-10-17

Audit only. No code was changed.

## What exists today

- **SDK:** `posthog_flutter` 5.24.1, EU host (`https://eu.i.posthog.com`), keys passed with `--dart-define-from-file`. `dart_defines.env` is gitignored, and `scripts/build_release.ps1` refuses to build when the keys are empty.
- **Init:** `lib/main.dart:81-104`. Manual `Posthog().setup(...)` with `captureApplicationLifecycleEvents = true`. If a user session already exists it calls identify, then fires `app_opened`. When the keys are missing, every call does nothing.
- **Wrapper:** `lib/services/analytics_service.dart` (static `Analytics` class). Every call is wrapped in try/catch so analytics can never crash the app. Most events have named helpers. 17 call sites still use raw `Analytics.capture('…')` with the event name typed as a string.
- **Identity:** `identify(user.id, {email})` runs on `signedIn` / `initialSession` (`main.dart:310`). `reset()` runs on `signedOut` (`main.dart:330`).
- **Events firing (about 45):** auth (signup/login), the onboarding funnel (step viewed, first-timer fitness, short-notice, plan reveal edits/scrub, completed), plan (created, day skipped, adaptation shown/accepted/dismissed, restart, locked week/workout), run (started/paused/resumed/completed/discarded/save failed), sharing, social (follow/unfollow/react/comment), activity detail, coaching insight shown, paywall viewed, subscription started.

Overall the wrapper pattern is solid and the onboarding funnel is well instrumented. The gaps are mostly in **revenue, identity hygiene/privacy, and screen-level coverage**.

---

## P0: fix before trusting the dashboards

### 1. The revenue funnel can't be measured
- `Analytics.paywallDismissed()` is defined but **never called**, so drop-off can't be computed.
- `paywall_viewed` has **no `source`**, yet there are 5 entry points: Home `home_screen.dart:1731`, Plan overview `:392`, Run screen `:2521`, Settings `:599`, and the unlock sheet `unlock_training_bottom_sheet.dart:180`. You can't tell which trigger converts.
- `subscription_started` has **no properties**: no package (`$rc_annual`/`$rc_monthly`), price, currency, or trial flag.
- No events for **purchase failed**, **purchase cancelled** (it returns silently, `paywall_screen.dart:113`), **restore success/fail**, **offering unavailable**, or the RC timeout.
- RevenueCat → PostHog server integration is **not set up**, so renewals, cancellations, refunds and trial conversions never reach PostHog. Client events alone only see the first purchase.

**Do:** add `paywall_viewed{source}`, `paywall_dismissed{source, selected_package}`, `purchase_failed{code}`, `purchase_cancelled`, `restore_completed{is_pro}`, `paywall_offering_unavailable`. Enrich `subscription_started` with `package`, `price`, `currency`, `is_trial`. Turn on the RevenueCat PostHog integration in the RC dashboard (it keys off the same app user ID = Supabase `user.id`, which already matches).

### 2. Deleting an account leaves the PostHog identity attached
`settings_screen.dart:346` calls `rpc('delete_current_user')`, clears prefs and restarts the app. It never calls `auth.signOut()` or `Analytics.reset()`, so the `signedOut` listener may never fire. The next account created on that device can merge into the deleted user's person profile. The PostHog person and their events are also **not deleted**, which matters for GDPR and the Play data-deletion declaration, especially on an EU host.

**Do:** call `Analytics.reset()` (and `signOut`) in the delete flow. Delete the PostHog person server-side, either from the `delete_current_user` path through an Edge Function calling the PostHog API or as a documented manual process.

### 3. Signup counts are inflated
- Google sign-in **always** fires `signup('google')` (`auth_screen.dart:257`), including for returning users. Google "logins" never show up.
- Email `signup` fires before email confirmation, so it counts attempts, not accounts.

**Do:** for Google, compare `user.createdAt` with `lastSignInAt` (or check whether a profile row existed) to choose between `signup` and `login`. For email, keep `signup_submitted` and add `signup_confirmed` on the first `signedIn` after confirmation.

### 4. Debug runs pollute production data
`main.dart` initializes PostHog in every build mode. `flutter run` on the emulator or your phone sends events to the same project as real users. (`main_dev.dart` doesn't init PostHog, so the Dev Launcher is fine.)

**Do:** either use a separate PostHog project key for debug, or gate with `kReleaseMode` / register `is_debug: true` as a super property and filter it in insights.

---

## P1: important gaps

### 5. No screen tracking
There's no `PosthogObserver`, and routes are unnamed `MaterialPageRoute`s plus a swipeable `PageView` root nav, so adding the observer alone would capture nothing useful. Today you can't answer "how many people open Stats / Feed / Coach".

**Do:** add `PosthogObserver(nameExtractor: …)` to `MaterialApp.navigatorObservers` and give key routes `RouteSettings(name: …)`. Call `Posthog().screen(...)` on root `PageView` tab change.

### 6. Person properties and super properties are thin
Only `email` is set. Useful cohort properties are missing: `goal`, `experience_level`, `runs_per_week`, `has_active_plan`, `plan_weeks`, `is_pro`, `units`, `theme`, `health_connected`, `onboarding_completed_at`.

**Do:** set these through `identify(userProperties: …)` (or `$set`) after onboarding, on plan create/remove, and after RevenueCat entitlement changes. Register `is_pro` as a super property so every event can be split free/pro.

### 7. PII and consent
- `email` goes to PostHog on every identify. That's acceptable if it's intended, but it should be a deliberate choice and listed in the privacy policy and Play Data Safety form. When the email is null, it sends `''`, which overwrites a real value.
- There's no analytics opt-out in Settings and no use of `Posthog().disable()` / `enable()`.
- Social events send raw `target` user IDs and `run_id`s. That's fine for joins, but they are other users' identifiers.

**Do:** drop `email`, or only send it when it's non-empty. Add a "Share usage analytics" toggle in Settings that calls `Posthog().disable()` / `enable()` and is persisted. Make sure the privacy policy names PostHog.

### 8. `plan_created` has two sources and they can't be told apart
It fires from onboarding (`onboarding_screen.dart:1364`, not awaited) and from Home plan regeneration (`home_screen.dart:942`). There's no property to separate a new plan from a regenerated one.

**Do:** add `source: 'onboarding' | 'home_regen' | 'restart'`, plus `goal_kind` and `plan_weeks`.

### 9. Missing events for core features
None of these are tracked:
- **Permissions:** location (always/when-in-use), notifications, Health Connect/HealthKit, with granted/denied outcomes. This is a major drop-off point for a GPS run app.
- **Coach Max:** messages viewed or opened, briefing viewed (`pre_run_briefing` only logs link/skip).
- **Stats/Trends/Best Efforts/Weather cards:** viewed or interacted with.
- **Feed:** viewed, profile opened, friend search used.
- **Plan lifecycle:** remove plan, Manage Plan edits, full-plan view opened.
- **Run quality:** `run_saved` success, GPS warm-up gate time-to-ready, auto-paused.
- **Settings:** units or theme changed, sign out.
- **Push:** notification received or opened (FCM is wired, but there's no attribution).
- **Share:** only the final share is logged. A `share_sheet_opened` event would give a funnel.

### 10. Event naming and property hygiene
- 17 raw-string `capture()` call sites bypass the wrapper's "names in one place" goal. Move them into named helpers.
- `workout_completed` uses `distance` / `duration` with no units in the key. Rename to `distance_km` and `duration_s` to match `activity_detail_viewed{distance_km}`.
- `app_opened` duplicates the SDK's `Application Opened` lifecycle event. Keep one.

---

## P2: nice to have

11. **Native auto-init:** the docs say manual-setup apps should set `com.posthog.posthog.AUTO_INIT=false` in `AndroidManifest.xml` and `Info.plist`. It isn't set. Low risk, but it's a one-line fix each.
12. **Feature flags / experiments:** not used. They would be useful for paywall copy, the price display test and the onboarding short-notice interception, which `shortNoticeChoice` already tries to evaluate.
13. **Session replay:** off. If you turn it on, mask the map and text inputs (`PostHogWidget` / masking config).
14. **Error tracking:** Crashlytics already covers crashes, so leave it off in PostHog to avoid paying twice.
15. **Tests:** the static `Analytics` class can't be faked, so no test asserts that events fire. Add an injectable sink, or a `@visibleForTesting` override, and cover the paywall and onboarding funnel events.
16. **Flush on background:** consider `Posthog().flush()` when a run is completed, so the event isn't lost if the OS kills the app.

---

## Suggested order
1. Revenue events + RC→PostHog integration (#1)
2. Delete-account reset + person deletion (#2)
3. Google signup/login split (#3) and debug-data separation (#4)
4. Person and super properties incl. `is_pro` (#6), plus `plan_created.source` (#8)
5. Screen tracking (#5) and permission events (#9)
6. Opt-out toggle and PII cleanup (#7)
7. Naming cleanup, AUTO_INIT, tests (#10, #11, #15)
