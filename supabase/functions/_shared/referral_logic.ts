// Pure referral decisions, kept apart from I/O so they can be unit tested:
//   npx deno test --no-lock supabase/functions/_shared/referral_logic_test.ts

const TWO_HOURS_MS = 2 * 60 * 60 * 1000;

const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export interface RevenueCatEvent {
  id?: string;
  type?: string;
  app_user_id?: string;
  original_app_user_id?: string | null;
  aliases?: string[] | null;
  environment?: string;
  store?: string;
  period_type?: string;
  price?: number | null;
  price_in_purchased_currency?: number | null;
  purchased_at_ms?: number | null;
  event_timestamp_ms?: number | null;
  cancel_reason?: string | null;
}

export type WebhookDecision =
  | { kind: "payment"; eventId: string; eventType: string; userId: string; paidAt: Date }
  | { kind: "refund"; eventId: string; eventType: string; userId: string }
  | { kind: "ignore"; reason: string };

/**
 * Decides what a RevenueCat webhook event means for referrals. Only money that
 * really changed hands counts. Promo grants matter most here: they arrive as
 * purchase events too, and counting them would pay a referrer for the friend's
 * free month.
 */
export function classifyWebhookEvent(
  event: RevenueCatEvent,
  options: { allowSandbox: boolean },
): WebhookDecision {
  if (!event.id || !event.type) return { kind: "ignore", reason: "malformed" };

  if (event.environment !== "PRODUCTION" && !options.allowSandbox) {
    return { kind: "ignore", reason: "not_production" };
  }

  if (event.store === "PROMOTIONAL" || event.period_type === "PROMOTIONAL") {
    return { kind: "ignore", reason: "promotional" };
  }

  const userId = resolveSupabaseUserId(event);
  if (!userId) return { kind: "ignore", reason: "no_supabase_user" };

  if (event.type === "INITIAL_PURCHASE" || event.type === "RENEWAL") {
    if (event.period_type === "TRIAL") return { kind: "ignore", reason: "trial" };

    const price = event.price_in_purchased_currency ?? event.price ?? 0;
    if (!(price > 0)) return { kind: "ignore", reason: "no_payment" };

    const paidAtMs = event.purchased_at_ms ?? event.event_timestamp_ms;
    if (!paidAtMs) return { kind: "ignore", reason: "malformed" };

    return {
      kind: "payment",
      eventId: event.id,
      eventType: event.type,
      userId,
      paidAt: new Date(paidAtMs),
    };
  }

  // A CANCELLATION can also mean "turned off auto-renew"; only this reason is a
  // refund.
  if (event.type === "CANCELLATION" && event.cancel_reason === "CUSTOMER_SUPPORT") {
    return { kind: "refund", eventId: event.id, eventType: event.type, userId };
  }

  return { kind: "ignore", reason: "irrelevant_type" };
}

/** The app identifies RevenueCat users by Supabase id, so look for a UUID. */
function resolveSupabaseUserId(event: RevenueCatEvent): string | null {
  const candidates = [
    event.app_user_id,
    event.original_app_user_id,
    ...(event.aliases ?? []),
  ];
  return candidates.find((id): id is string => !!id && UUID_RE.test(id)) ?? null;
}

export interface RevenueCatCustomer {
  active_entitlements?: {
    items?: { entitlement_id?: string; expires_at?: number | null }[];
  };
}

/** When the customer's access ends today, or null when they have none. */
export function entitlementExpiry(
  customer: RevenueCatCustomer,
  entitlementId: string,
): Date | null {
  const item = customer.active_entitlements?.items?.find(
    (i) => i.entitlement_id === entitlementId,
  );
  return item?.expires_at ? new Date(item.expires_at) : null;
}

/**
 * RevenueCat ignores a grant within two hours of an existing one, so a retry of
 * a grant that already landed also comes back here; either way, access reaching
 * that far is what we wanted.
 */
export function grantIsConfirmed(
  customer: RevenueCatCustomer,
  entitlementId: string,
  target: Date,
): boolean {
  const expiry = entitlementExpiry(customer, entitlementId);
  return expiry !== null && expiry.getTime() >= target.getTime() - TWO_HOURS_MS;
}

/**
 * Whether a RevenueCat failure is worth retrying. Auth errors are: they mean the
 * key needs fixing, and the rewards should go through once it is. A 404 means
 * the customer hasn't opened the app with RevenueCat yet, which can still happen.
 * Only a request RevenueCat calls malformed will never succeed.
 */
export function isRetryableStatus(status: number): boolean {
  return status !== 400 && status !== 422;
}

/** Compares secrets without leaking how much of the value matched. */
export function secretsMatch(actual: string | null, expected: string): boolean {
  if (actual === null || expected.length === 0) return false;
  const a = new TextEncoder().encode(actual);
  const b = new TextEncoder().encode(expected);
  let diff = a.length ^ b.length;
  for (let i = 0; i < b.length; i++) {
    diff |= (a[i] ?? 0) ^ b[i];
  }
  return diff === 0;
}
