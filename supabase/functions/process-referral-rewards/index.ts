// Delivers referral rewards to RevenueCat. Woken by the database (redemption and
// a 5-minute cron tick), never by the app. Safe to run at any time and any number
// of times: see referral_claim_due_rewards and referral_prepare_reward.
//
// Requires secrets (supabase secrets set ...):
//   REFERRAL_WORKER_SECRET     same value as Vault secret 'referral_worker_secret'
//   REVENUECAT_V2_SECRET_KEY   v2 key with customer_information:customers:read_write
//   REVENUECAT_PROJECT_ID      proj...
//   REVENUECAT_ENTITLEMENT_ID  entl... (the internal id of endura_pro, not its name)
//
// The RevenueCat key must never ship in the app. verify_jwt = false (config.toml):
// the caller is the database, authenticated by the shared secret instead.
//
// Grants run alongside store subscriptions and never change them, so paid access
// can't be shortened. See docs/referrals.md.

import { createClient } from "npm:@supabase/supabase-js@2";

import { secretsMatch } from "../_shared/referral_logic.ts";
import {
  deliverReward,
  type RevenueCatConfig,
  type Reward,
} from "../_shared/reward_delivery.ts";

const BATCH_SIZE = 10;
// Leaves room for a slow batch to finish inside the Edge Function time limit.
const TIME_BUDGET_MS = 90_000;

Deno.serve(async (req) => {
  const secret = Deno.env.get("REFERRAL_WORKER_SECRET") ?? "";
  if (!secretsMatch(req.headers.get("x-worker-secret"), secret)) {
    return json({ error: "unauthorized" }, 401);
  }

  const key = Deno.env.get("REVENUECAT_V2_SECRET_KEY");
  const projectId = Deno.env.get("REVENUECAT_PROJECT_ID");
  const entitlementId = Deno.env.get("REVENUECAT_ENTITLEMENT_ID");
  if (!key || !projectId || !entitlementId) {
    // Rewards stay pending, so they go through once the secrets are set.
    console.error("[process-referral-rewards] RevenueCat secrets not configured");
    return json({ error: "not configured" }, 500);
  }
  const rc: RevenueCatConfig = { key, projectId, entitlementId };

  const db = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );

  const startedAt = Date.now();
  let processed = 0;
  while (Date.now() - startedAt < TIME_BUDGET_MS) {
    const { data, error } = await db.rpc("referral_claim_due_rewards", {
      p_limit: BATCH_SIZE,
    });
    if (error) {
      console.error(`[process-referral-rewards] claim failed: ${error.message}`);
      return json({ error: "claim failed" }, 500);
    }
    const rewards = (data ?? []) as Reward[];
    if (rewards.length === 0) break;

    // A claim holds at most one reward per user, so these can't interfere.
    await Promise.all(rewards.map((reward) => deliverReward(db, rc, reward)));
    processed += rewards.length;
  }

  return json({ ok: true, processed }, 200);
});

function json(body: unknown, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}
