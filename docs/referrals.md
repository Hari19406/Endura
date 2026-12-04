# Referral programme

One single-use code per friend.

- **Friend:** 30 days of Endura Pro as soon as they redeem a code on a new, verified account.
- **Referrer:** 30 days of Endura Pro, 14 days after the friend's first real payment, unless that payment is refunded first.
- **Who can refer:** every registered user, free or paid.

Android only for now (`referralsAvailableOnThisPlatform`). Apple bars apps from using their own codes to unlock content (guideline 3.1.1), so check with App Review before opening it on iOS.

## How it works

| Step | Where | What happens |
|---|---|---|
| Generate | `generate_referral_code()` | Takes the user from the JWT, checks limits, creates a code |
| Redeem | `redeem_referral_code(code)` | Runs every check in one transaction and creates the friend's reward |
| Deliver | `process-referral-rewards` | Grants rewards through RevenueCat, with retries |
| Payment | `revenuecat-webhook` | The friend's first real payment creates the referrer's held reward |
| Refund | `revenuecat-webhook` | A refund during the hold cancels the referrer's reward |
| Upkeep | `referral_cron_tick()` | Every 5 minutes: expires codes, cleans up, wakes the worker |

Clients have no direct table access, only the three `generate`, `redeem` and `get_my_referrals` functions. A row in `referral_rewards` is the promise and the worker delivers it, so a RevenueCat outage can't corrupt a referral.

### Why rewards can't be granted twice

- `unique (referral_id, role)` allows one reward per side of each referral.
- The expiry is saved **before** calling RevenueCat, and retries reuse it. RevenueCat ignores a grant within two hours of an existing one.
- Workers claim at most one reward per user at a time.
- Webhook events are processed once, by event id.

### Paid subscribers

Grants run alongside store subscriptions and never change them, so paid access can't be shortened. The promo expiry is `latest of (now, current access, this user's last reward) + 30 days`.

Billing isn't paused. A subscriber who renews is charged as normal and the free days overlap, so the reward only has value if they don't renew. The Invite Friends screen says this. Google Play deferral would move the real renewal date, but needs a broader v1 key and isn't built.

## Setup

Do this on staging first, using a separate Supabase project and RevenueCat test project. Grants made in sandbox are labelled production, so testing on the live project pollutes its data.

**On staging, always name the project.** This repo is linked to production, so a bare `supabase secrets set` or `supabase functions deploy` lands on production. Add `--project-ref <staging ref>` to both, and use `supabase db push --remote=<staging ref>` for the migration. Don't run `supabase link` to staging, because it changes what later bare commands hit.

**A new staging project needs a bootstrap first.** `profiles` and `runs` were created by hand on production, so the migrations can't build a database from empty. Run this before the push:

```bash
npx supabase db query --remote=<staging ref> --file supabase/staging/bootstrap_base_tables.sql
```

Then on staging, unschedule `sync-races-aims-daily` (it calls production's function) and don't add `social_push_webhook_secret` to Vault (the triggers would post to production).

1. **RevenueCat:** create a v2 secret key with `customer_information:customers:read_write`. Note the project id (`proj...`) and the entitlement's internal id (`entl...`, not the name `endura_pro`).

2. **Vault:** generate two long random values, then run this once in the SQL editor. These are secrets, not schema.

   ```sql
   select vault.create_secret('<random value 1>', 'referral_worker_secret');
   select vault.create_secret('<random value 2>', 'referral_email_pepper');
   ```

   Never change or lose the pepper: existing email hashes stop matching, so people could claim a second reward. Until it exists, redemption fails closed.

3. **Function secrets:**

   ```bash
   supabase secrets set REFERRAL_WORKER_SECRET=<random value 1> REVENUECAT_V2_SECRET_KEY=<key> REVENUECAT_PROJECT_ID=<proj> REVENUECAT_ENTITLEMENT_ID=<entl> REVENUECAT_WEBHOOK_SECRET=<random value 3> POSTHOG_PROJECT_API_KEY=<phc key>
   ```

   | Secret | Purpose |
   |---|---|
   | `REFERRAL_WORKER_SECRET` | Same value as Vault's `referral_worker_secret` |
   | `REVENUECAT_V2_SECRET_KEY` | Grants rewards; never in the app |
   | `REVENUECAT_PROJECT_ID` | `proj...` |
   | `REVENUECAT_ENTITLEMENT_ID` | `entl...` |
   | `REVENUECAT_WEBHOOK_SECRET` | Same value as the webhook's Authorization header |
   | `POSTHOG_PROJECT_API_KEY` | Server-side analytics; optional |
   | `POSTHOG_CAPTURE_HOST` | Optional; defaults to `https://eu.i.posthog.com` |
   | `REFERRAL_ALLOW_SANDBOX` | `true` on staging only |

4. **Migration:** on production, pushing `main` applies it through CI, so there's nothing to do by hand. CI never touches staging, so push it there with the `--remote` command above. That reads the local files, so nothing needs committing first.

5. **Functions:** CI doesn't deploy these.

   ```bash
   supabase functions deploy process-referral-rewards
   ```

   ```bash
   supabase functions deploy revenuecat-webhook
   ```

6. **Webhook:** in RevenueCat, add `https://<project>.supabase.co/functions/v1/revenuecat-webhook`, with the Authorization header set to `REVENUECAT_WEBHOOK_SECRET`.

7. **Staging only:** point the database at staging's functions.

   ```sql
   update public.referral_config set functions_base_url = 'https://<staging>.supabase.co/functions/v1';
   ```

## Before launch

Check these on the RevenueCat test project, because the docs don't cover them:

- What a grant does for a customer who doesn't exist yet. The code retries a 404.
- Which expiry `active_entitlements` reports when a store subscription and a promo overlap. The stacking depends on it being the latest.
- What the response looks like for an ignored duplicate grant.

Also update the privacy policy, since the salted email hash outlives account deletion, and publish short programme terms.

## Admin

There's no admin app. Run these in the SQL editor.

```sql
-- Totals, including promo days granted
select * from public.referral_admin_summary;

-- Pending referrals
select * from public.referral_redemptions where qualification_status = 'awaiting_payment';

-- Failed grants, then retry them
select * from public.referral_admin_failed_rewards;
select public.referral_admin_retry_failed_rewards();

-- Review queue
select * from public.referral_flags where status = 'open';

-- Disable a code, or stop a user taking part
select public.referral_admin_disable_code('END-K7X92P');
select public.referral_admin_block_user('<user id>', 'reason');

-- Limits, reward length and thresholds; enabled = false is the kill switch
update public.referral_config set yearly_redemption_limit = 20, reward_days = 30, enabled = true;
```

## Tests

```bash
npx deno test --no-lock --allow-env supabase/functions/_shared/
```

```bash
cd supabase/tests/referrals && npm install && npm test
```

```bash
flutter test test/models/referral_models_test.dart test/services/referral_service_test.dart test/services/revenue_cat_pro_details_test.dart test/screens/invite_friends_screen_test.dart test/onboarding/goal_page_referral_link_test.dart
```

The database tests run the real migration, with truly concurrent connections, on a throwaway local Postgres. Auth, Vault, `pg_net` and `pg_cron` are stubs there, and the RevenueCat tests use a fake that follows the documented rules, so an end-to-end check on staging is still needed.

## Known limits

- **Second accounts:** someone with a second account and a new email can get a free month. This costs little, because they aren't paying anyway.
- **Missed webhooks:** RevenueCat stops retrying after about 80 minutes, so a longer outage could lose a referrer's reward.
- **Refunds after the hold:** the reward stays, because revoking removes all of that user's promotional grants.
- **Verified badge:** promo users get it, because `profiles.is_pro` mirrors the entitlement.
