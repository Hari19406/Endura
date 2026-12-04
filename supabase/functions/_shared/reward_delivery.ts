// Delivers one claimed referral reward to RevenueCat. Separate from the function
// entry point so tests can run it against a fake RevenueCat and database:
//   npx deno test --no-lock supabase/functions/_shared/reward_delivery_test.ts

import { captureEvent } from "./posthog.ts";
import {
  entitlementExpiry,
  grantIsConfirmed,
  isRetryableStatus,
  type RevenueCatCustomer,
} from "./referral_logic.ts";

const API_BASE = "https://api.revenuecat.com/v2";

export interface Reward {
  id: string;
  user_id: string;
  role: "friend" | "referrer";
  reward_days: number;
  revenuecat_customer_id: string;
}

export interface RevenueCatConfig {
  key: string;
  projectId: string;
  entitlementId: string;
}

/** The part of the Supabase client delivery needs. */
export interface RpcClient {
  rpc(
    fn: string,
    args: Record<string, unknown>,
  ): PromiseLike<{ data: unknown; error: { message: string } | null }>;
}

export type FetchFn = typeof fetch;

class RevenueCatError extends Error {
  constructor(readonly status: number, message: string) {
    super(message);
  }
}

export async function deliverReward(
  db: RpcClient,
  rc: RevenueCatConfig,
  reward: Reward,
  fetchFn: FetchFn = fetch,
): Promise<void> {
  try {
    const customer = await getCustomer(rc, reward.revenuecat_customer_id, fetchFn);
    const current = entitlementExpiry(customer, rc.entitlementId);

    const { data: targetIso, error: prepareError } = await db.rpc(
      "referral_prepare_reward",
      { p_reward_id: reward.id, p_current_expiry: current?.toISOString() ?? null },
    );
    if (prepareError) throw new Error(`prepare failed: ${prepareError.message}`);
    const target = new Date(targetIso as string);

    let result = await grant(rc, reward.revenuecat_customer_id, target, fetchFn);
    if (!grantIsConfirmed(result, rc.entitlementId, target)) {
      result = await getCustomer(rc, reward.revenuecat_customer_id, fetchFn);
      if (!grantIsConfirmed(result, rc.entitlementId, target)) {
        throw new Error("grant was not reflected on the customer");
      }
    }

    const { error: markError } = await db.rpc("referral_mark_reward_granted", {
      p_reward_id: reward.id,
    });
    // The grant landed, so a retry is harmless: RevenueCat ignores the repeat.
    if (markError) throw new Error(`mark granted failed: ${markError.message}`);

    await captureEvent("referral_reward_granted", reward.user_id, {
      role: reward.role,
      reward_days: reward.reward_days,
    });
  } catch (e) {
    const retryable = e instanceof RevenueCatError ? isRetryableStatus(e.status) : true;
    const message = e instanceof Error ? e.message : String(e);
    console.error(`[process-referral-rewards] reward ${reward.id}: ${message}`);

    const { data: status, error } = await db.rpc("referral_mark_reward_error", {
      p_reward_id: reward.id,
      p_error: message,
      p_retryable: retryable,
    });
    // If this fails too, the stale-claim sweep picks the reward up again.
    if (error) {
      console.error(`[process-referral-rewards] mark error failed: ${error.message}`);
    } else if (status === "failed") {
      await captureEvent("referral_reward_failed", reward.user_id, { role: reward.role });
    }
  }
}

function getCustomer(
  rc: RevenueCatConfig,
  customerId: string,
  fetchFn: FetchFn,
): Promise<RevenueCatCustomer> {
  return request(
    rc,
    "GET",
    `/projects/${rc.projectId}/customers/${encodeURIComponent(customerId)}`,
    undefined,
    fetchFn,
  );
}

function grant(
  rc: RevenueCatConfig,
  customerId: string,
  expiresAt: Date,
  fetchFn: FetchFn,
): Promise<RevenueCatCustomer> {
  return request(
    rc,
    "POST",
    `/projects/${rc.projectId}/customers/${encodeURIComponent(customerId)}/actions/grant_entitlement`,
    { entitlement_id: rc.entitlementId, expires_at: expiresAt.getTime() },
    fetchFn,
  );
}

async function request(
  rc: RevenueCatConfig,
  method: string,
  path: string,
  body: unknown,
  fetchFn: FetchFn,
): Promise<RevenueCatCustomer> {
  const res = await fetchFn(`${API_BASE}${path}`, {
    method,
    headers: {
      Authorization: `Bearer ${rc.key}`,
      "Content-Type": "application/json",
    },
    body: body === undefined ? undefined : JSON.stringify(body),
    signal: AbortSignal.timeout(15_000),
  });
  if (!res.ok) {
    const text = await res.text();
    throw new RevenueCatError(res.status, `RevenueCat ${res.status}: ${text.slice(0, 300)}`);
  }
  return await res.json() as RevenueCatCustomer;
}
