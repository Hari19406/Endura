// Runs delivery against a fake RevenueCat that follows the documented rules: a
// grant within two hours of an existing promo expiry is ignored, grants never
// touch a store subscription, and access lasts until the latest expiry.

import { assert, assertEquals } from "jsr:@std/assert@1";

import { deliverReward, type Reward, type RpcClient } from "./reward_delivery.ts";

const DAY = 86_400_000;
const TWO_HOURS = 7_200_000;
const RC = { key: "sk_test", projectId: "proj1", entitlementId: "entl1" };
const USER = "19b8de26-77c1-49f1-aa18-019a391603e2";

const REWARD: Reward = {
  id: "reward-1",
  user_id: USER,
  role: "friend",
  reward_days: 30,
  revenuecat_customer_id: USER,
};

class FakeRevenueCat {
  storeExpiry: number | null = null;
  promoGrants: number[] = [];
  grantCalls = 0;
  ignoredGrants = 0;
  failWith: number | null = null;
  failGrantOnly = false;
  exists = true;

  private customer() {
    const expiries = [...this.promoGrants];
    if (this.storeExpiry !== null) expiries.push(this.storeExpiry);
    return {
      active_entitlements: {
        items: expiries.length === 0
          ? []
          : [{ entitlement_id: RC.entitlementId, expires_at: Math.max(...expiries) }],
      },
    };
  }

  fetch: typeof fetch = (input, init) => {
    const isGrant = String(input).endsWith("/actions/grant_entitlement");
    if (this.failWith !== null && (!this.failGrantOnly || isGrant)) {
      return Promise.resolve(new Response("nope", { status: this.failWith }));
    }
    if (!this.exists) return Promise.resolve(new Response("not found", { status: 404 }));
    if (isGrant) {
      this.grantCalls++;
      const { expires_at } = JSON.parse(String(init?.body));
      const duplicate = this.promoGrants.some((e) => Math.abs(e - expires_at) < TWO_HOURS);
      if (duplicate) this.ignoredGrants++;
      else this.promoGrants.push(expires_at);
    }
    return Promise.resolve(Response.json(this.customer(), { status: isGrant ? 201 : 200 }));
  };
}

/** Mirrors the SQL functions the database tests cover directly. */
class FakeDb implements RpcClient {
  target: number | null = null;
  status = "processing";
  lastError: string | null = null;
  failMarkGranted = false;
  retryable: boolean | null = null;
  now = Date.now();

  rpc(fn: string, args: Record<string, unknown>) {
    switch (fn) {
      case "referral_prepare_reward": {
        if (this.target === null) {
          const current = args.p_current_expiry
            ? new Date(args.p_current_expiry as string).getTime()
            : 0;
          this.target = Math.max(this.now, current) + 30 * DAY;
        }
        return Promise.resolve({ data: new Date(this.target).toISOString(), error: null });
      }
      case "referral_mark_reward_granted":
        if (this.failMarkGranted) {
          return Promise.resolve({ data: null, error: { message: "db down" } });
        }
        this.status = "granted";
        return Promise.resolve({ data: null, error: null });
      case "referral_mark_reward_error":
        this.lastError = args.p_error as string;
        this.retryable = args.p_retryable as boolean;
        this.status = this.retryable ? "pending" : "failed";
        return Promise.resolve({ data: this.status, error: null });
      default:
        throw new Error(`unexpected rpc ${fn}`);
    }
  }
}

const quiet = async (fn: () => Promise<void>) => {
  const original = console.error;
  console.error = () => {};
  try {
    await fn();
  } finally {
    console.error = original;
  }
};

Deno.test("a free user gets 30 days from today", async () => {
  const rc = new FakeRevenueCat();
  const db = new FakeDb();
  await deliverReward(db, RC, REWARD, rc.fetch);

  assertEquals(db.status, "granted");
  assertEquals(rc.promoGrants, [db.now + 30 * DAY]);
});

Deno.test("a paying subscriber's access is never shortened", async () => {
  const rc = new FakeRevenueCat();
  const paidUntil = Date.now() + 300 * DAY;
  rc.storeExpiry = paidUntil;
  const db = new FakeDb();
  await deliverReward(db, RC, REWARD, rc.fetch);

  assertEquals(db.status, "granted");
  // The 30 days start after the paid period, and the store subscription is untouched.
  assertEquals(rc.promoGrants, [paidUntil + 30 * DAY]);
  assertEquals(rc.storeExpiry, paidUntil);
});

Deno.test("a RevenueCat outage keeps the reward retryable", async () => {
  for (const status of [500, 503, 429, 423]) {
    const rc = new FakeRevenueCat();
    rc.failWith = status;
    const db = new FakeDb();
    await quiet(() => deliverReward(db, RC, REWARD, rc.fetch));

    assertEquals(db.status, "pending", `${status}`);
    assertEquals(db.retryable, true);
    assert(db.lastError?.includes(String(status)));
    assertEquals(rc.promoGrants, []);
  }
});

Deno.test("recovery after an outage grants exactly once", async () => {
  const rc = new FakeRevenueCat();
  rc.failWith = 503;
  rc.failGrantOnly = true;
  const db = new FakeDb();
  await quiet(() => deliverReward(db, RC, REWARD, rc.fetch));
  assertEquals(db.status, "pending");

  rc.failWith = null;
  db.status = "processing";
  await deliverReward(db, RC, REWARD, rc.fetch);

  assertEquals(db.status, "granted");
  assertEquals(rc.promoGrants.length, 1);
});

Deno.test("a grant that landed but wasn't recorded doesn't add days on retry", async () => {
  const rc = new FakeRevenueCat();
  const db = new FakeDb();
  db.failMarkGranted = true;
  await quiet(() => deliverReward(db, RC, REWARD, rc.fetch));
  assertEquals(db.status, "pending");
  assertEquals(rc.promoGrants.length, 1);
  const granted = rc.promoGrants[0];

  // Retried with the database back: the saved target goes to RevenueCat again.
  db.failMarkGranted = false;
  db.status = "processing";
  await deliverReward(db, RC, REWARD, rc.fetch);

  assertEquals(db.status, "granted");
  assertEquals(rc.promoGrants, [granted]);
  assertEquals(rc.ignoredGrants, 1);
});

Deno.test("repeated delivery of the same reward never stacks", async () => {
  const rc = new FakeRevenueCat();
  const db = new FakeDb();
  for (let i = 0; i < 5; i++) {
    db.status = "processing";
    await deliverReward(db, RC, REWARD, rc.fetch);
  }
  assertEquals(rc.promoGrants.length, 1);
  assertEquals(rc.ignoredGrants, 4);
});

Deno.test("a customer RevenueCat hasn't seen yet is retried", async () => {
  const rc = new FakeRevenueCat();
  rc.exists = false;
  const db = new FakeDb();
  await quiet(() => deliverReward(db, RC, REWARD, rc.fetch));
  assertEquals(db.status, "pending");
  assertEquals(db.retryable, true);
});

Deno.test("a malformed request fails for review instead of retrying forever", async () => {
  const rc = new FakeRevenueCat();
  rc.failWith = 400;
  const db = new FakeDb();
  await quiet(() => deliverReward(db, RC, REWARD, rc.fetch));
  assertEquals(db.status, "failed");
  assertEquals(db.retryable, false);
});

Deno.test("a bad API key stays retryable, so rewards recover once it's fixed", async () => {
  const rc = new FakeRevenueCat();
  rc.failWith = 403;
  const db = new FakeDb();
  await quiet(() => deliverReward(db, RC, REWARD, rc.fetch));
  assertEquals(db.status, "pending");
});

Deno.test("a grant RevenueCat accepts but doesn't reflect isn't marked granted", async () => {
  const db = new FakeDb();
  const lying: typeof fetch = () =>
    Promise.resolve(Response.json({ active_entitlements: { items: [] } }));
  await quiet(() => deliverReward(db, RC, REWARD, lying));
  assertEquals(db.status, "pending");
  assert(db.lastError?.includes("not reflected"));
});
