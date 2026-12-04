// Receives RevenueCat events to tell when a referred friend first pays, or is
// refunded. It only records what happened; the reward itself is delivered later
// by process-referral-rewards, once the refund hold has passed.
//
// Requires secrets (supabase secrets set ...):
//   REVENUECAT_WEBHOOK_SECRET    same value as the Authorization header set on the
//                                webhook in the RevenueCat dashboard
//   REFERRAL_ALLOW_SANDBOX       optional, "true" on staging only
//
// verify_jwt = false (config.toml): the caller is RevenueCat, authenticated by
// the shared secret instead of a user JWT. Any non-200 makes RevenueCat retry
// (up to 5 times over about 80 minutes), and repeats are ignored by event id.

import { createClient } from "npm:@supabase/supabase-js@2";

import { captureEvent } from "../_shared/posthog.ts";
import {
  classifyWebhookEvent,
  type RevenueCatEvent,
  secretsMatch,
} from "../_shared/referral_logic.ts";

Deno.serve(async (req) => {
  const secret = Deno.env.get("REVENUECAT_WEBHOOK_SECRET") ?? "";
  if (!secretsMatch(req.headers.get("authorization"), secret)) {
    return json({ error: "unauthorized" }, 401);
  }

  let event: RevenueCatEvent | undefined;
  try {
    event = (await req.json())?.event;
  } catch {
    return json({ error: "bad payload" }, 400);
  }
  if (!event) return json({ error: "bad payload" }, 400);

  const decision = classifyWebhookEvent(event, {
    allowSandbox: Deno.env.get("REFERRAL_ALLOW_SANDBOX") === "true",
  });
  if (decision.kind === "ignore") {
    return json({ ok: true, ignored: decision.reason }, 200);
  }

  const db = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );

  if (decision.kind === "payment") {
    const { data, error } = await db.rpc("referral_handle_payment", {
      p_event_id: decision.eventId,
      p_event_type: decision.eventType,
      p_user_id: decision.userId,
      p_paid_at: decision.paidAt.toISOString(),
    });
    if (error) {
      console.error(`[revenuecat-webhook] payment failed: ${error.message}`);
      return json({ error: "processing failed" }, 500);
    }
    if (data?.qualified && data?.referrer_id) {
      await captureEvent("referral_qualification_completed", data.referrer_id, {
        hold_days: data.hold_days,
      });
    }
    return json({ ok: true, result: data }, 200);
  }

  const { data, error } = await db.rpc("referral_handle_refund", {
    p_event_id: decision.eventId,
    p_event_type: decision.eventType,
    p_user_id: decision.userId,
  });
  if (error) {
    console.error(`[revenuecat-webhook] refund failed: ${error.message}`);
    return json({ error: "processing failed" }, 500);
  }
  return json({ ok: true, result: data }, 200);
});

function json(body: unknown, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}
