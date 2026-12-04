import { assert, assertEquals } from "jsr:@std/assert@1";

import {
  classifyWebhookEvent,
  entitlementExpiry,
  grantIsConfirmed,
  isRetryableStatus,
  type RevenueCatEvent,
  secretsMatch,
} from "./referral_logic.ts";

const USER = "19b8de26-77c1-49f1-aa18-019a391603e2";
const PROD = { allowSandbox: false };

function event(overrides: Partial<RevenueCatEvent> = {}): RevenueCatEvent {
  return {
    id: "evt-1",
    type: "INITIAL_PURCHASE",
    app_user_id: USER,
    environment: "PRODUCTION",
    store: "PLAY_STORE",
    period_type: "NORMAL",
    price: 5.5,
    price_in_purchased_currency: 499,
    purchased_at_ms: 1_800_000_000_000,
    ...overrides,
  };
}

Deno.test("a first paid purchase counts", () => {
  const d = classifyWebhookEvent(event(), PROD);
  assertEquals(d.kind, "payment");
  if (d.kind === "payment") {
    assertEquals(d.userId, USER);
    assertEquals(d.paidAt.getTime(), 1_800_000_000_000);
  }
});

Deno.test("a trial conversion counts, because it's the first real charge", () => {
  assertEquals(classifyWebhookEvent(event({ type: "RENEWAL" }), PROD).kind, "payment");
});

Deno.test("a paid intro price counts", () => {
  assertEquals(classifyWebhookEvent(event({ period_type: "INTRO" }), PROD).kind, "payment");
});

Deno.test("starting a free trial doesn't count", () => {
  const d = classifyWebhookEvent(
    event({ period_type: "TRIAL", price: 0, price_in_purchased_currency: 0 }),
    PROD,
  );
  assertEquals(d, { kind: "ignore", reason: "trial" });
});

Deno.test("a free intro period doesn't count", () => {
  const d = classifyWebhookEvent(
    event({ period_type: "INTRO", price: 0, price_in_purchased_currency: 0 }),
    PROD,
  );
  assertEquals(d, { kind: "ignore", reason: "no_payment" });
});

Deno.test("the friend's own promo grant never pays the referrer", () => {
  const grant = classifyWebhookEvent(
    event({ type: "NON_RENEWING_PURCHASE", store: "PROMOTIONAL", period_type: "PROMOTIONAL" }),
    PROD,
  );
  assertEquals(grant, { kind: "ignore", reason: "promotional" });

  const oddlyTagged = classifyWebhookEvent(event({ store: "PROMOTIONAL" }), PROD);
  assertEquals(oddlyTagged.kind, "ignore");
});

Deno.test("other purchase-like events don't count", () => {
  for (const type of ["NON_RENEWING_PURCHASE", "PRODUCT_CHANGE", "UNCANCELLATION", "TEST"]) {
    assertEquals(
      classifyWebhookEvent(event({ type }), PROD),
      { kind: "ignore", reason: "irrelevant_type" },
    );
  }
});

Deno.test("sandbox events only count where allowed", () => {
  const sandbox = event({ environment: "SANDBOX" });
  assertEquals(classifyWebhookEvent(sandbox, PROD), { kind: "ignore", reason: "not_production" });
  assertEquals(classifyWebhookEvent(sandbox, { allowSandbox: true }).kind, "payment");
});

Deno.test("only a support refund is a refund", () => {
  const refund = classifyWebhookEvent(
    event({ type: "CANCELLATION", cancel_reason: "CUSTOMER_SUPPORT" }),
    PROD,
  );
  assertEquals(refund.kind, "refund");

  for (const cancel_reason of ["UNSUBSCRIBE", "BILLING_ERROR", "PRICE_INCREASE", null]) {
    assertEquals(
      classifyWebhookEvent(event({ type: "CANCELLATION", cancel_reason }), PROD).kind,
      "ignore",
    );
  }
});

Deno.test("removing a promo grant isn't a refund", () => {
  const d = classifyWebhookEvent(
    event({ type: "CANCELLATION", cancel_reason: "CUSTOMER_SUPPORT", store: "PROMOTIONAL" }),
    PROD,
  );
  assertEquals(d, { kind: "ignore", reason: "promotional" });
});

Deno.test("the Supabase id is found among aliases", () => {
  const d = classifyWebhookEvent(
    event({ app_user_id: "$RCAnonymousID:abc", aliases: ["$RCAnonymousID:abc", USER] }),
    PROD,
  );
  assertEquals(d.kind, "payment");
  if (d.kind === "payment") assertEquals(d.userId, USER);
});

Deno.test("an event with no Supabase user or id is ignored", () => {
  assertEquals(
    classifyWebhookEvent(event({ app_user_id: "$RCAnonymousID:abc" }), PROD),
    { kind: "ignore", reason: "no_supabase_user" },
  );
  assertEquals(
    classifyWebhookEvent(event({ id: undefined }), PROD),
    { kind: "ignore", reason: "malformed" },
  );
});

const ENTITLEMENT = "entl123";

function customer(expiresAt: number | null) {
  return {
    active_entitlements: {
      items: [
        { entitlement_id: "other", expires_at: 9_999_999_999_999 },
        { entitlement_id: ENTITLEMENT, expires_at: expiresAt },
      ],
    },
  };
}

Deno.test("expiry is read from the right entitlement only", () => {
  assertEquals(entitlementExpiry(customer(1000), ENTITLEMENT)?.getTime(), 1000);
  assertEquals(entitlementExpiry({ active_entitlements: { items: [] } }, ENTITLEMENT), null);
  assertEquals(entitlementExpiry({}, ENTITLEMENT), null);
});

Deno.test("a grant is confirmed once access reaches the target", () => {
  const target = new Date(1_800_000_000_000);
  const hour = 3_600_000;
  assert(grantIsConfirmed(customer(target.getTime()), ENTITLEMENT, target));
  assert(grantIsConfirmed(customer(target.getTime() + 100 * hour), ENTITLEMENT, target));
  // RevenueCat's duplicate window: an existing grant this close stands in for it.
  assert(grantIsConfirmed(customer(target.getTime() - hour), ENTITLEMENT, target));
  assert(!grantIsConfirmed(customer(target.getTime() - 3 * hour), ENTITLEMENT, target));
  assert(!grantIsConfirmed({}, ENTITLEMENT, target));
});

Deno.test("only malformed requests are never retried", () => {
  for (const status of [401, 403, 404, 409, 423, 429, 500, 503]) {
    assert(isRetryableStatus(status), `${status}`);
  }
  for (const status of [400, 422]) {
    assert(!isRetryableStatus(status), `${status}`);
  }
});

Deno.test("secrets must match exactly", () => {
  assert(secretsMatch("abc123", "abc123"));
  assert(!secretsMatch("abc124", "abc123"));
  assert(!secretsMatch("abc12", "abc123"));
  assert(!secretsMatch("abc1234", "abc123"));
  assert(!secretsMatch(null, "abc123"));
  // A missing secret must never let an empty header through.
  assert(!secretsMatch("", ""));
});
