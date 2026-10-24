// Sends a social push (new follower / reaction / comment) to the recipient's
// device via FCM HTTP v1. Called only by the `notify_social_push` Postgres
// trigger (see migration 20261022141827_social_push_triggers.sql).
//
// Requires secrets (supabase secrets set ...):
//   SOCIAL_PUSH_WEBHOOK_SECRET  same value as Vault secret
//                               'social_push_webhook_secret'
//   FCM_SERVICE_ACCOUNT         full JSON of a Firebase service account for
//                               project coach-f41f1 (Cloud Messaging sender)
//
// verify_jwt = false (config.toml): the caller is the database, authenticated
// by the shared webhook secret instead of a user JWT.

import { createClient } from "npm:@supabase/supabase-js@2";

interface Payload {
  type:
    | "follow"
    | "follow_request"
    | "follow_accept"
    | "reaction"
    | "comment";
  actor_id: string;
  recipient_id: string;
  run_id: number | null;
  comment: string | null;
}

interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
}

Deno.serve(async (req) => {
  const secret = Deno.env.get("SOCIAL_PUSH_WEBHOOK_SECRET");
  if (!secret || req.headers.get("x-webhook-secret") !== secret) {
    return json({ error: "unauthorized" }, 401);
  }

  const saRaw = Deno.env.get("FCM_SERVICE_ACCOUNT");
  if (!saRaw) {
    console.error("[send-social-push] FCM_SERVICE_ACCOUNT not configured");
    return json({ error: "not configured" }, 500);
  }
  const sa = JSON.parse(saRaw) as ServiceAccount;

  const p = (await req.json()) as Payload;
  if (!p.recipient_id || !p.actor_id || !p.type) {
    return json({ error: "bad payload" }, 400);
  }

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );

  const [{ data: recipient }, { data: actor }] = await Promise.all([
    supabase.from("profiles").select("push_token").eq("id", p.recipient_id)
      .maybeSingle(),
    supabase.from("profiles").select("display_name").eq("id", p.actor_id)
      .maybeSingle(),
  ]);
  const token = recipient?.push_token as string | null | undefined;
  if (!token) return json({ skipped: "no token" });

  const name = (actor?.display_name as string | null)?.trim() || "Someone";
  const { title, body } = buildText(p, name);

  const res = await fetch(
    `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`,
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${await accessToken(sa)}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        message: {
          token,
          notification: { title, body },
          data: {
            type: p.type,
            actor_id: p.actor_id,
            ...(p.run_id != null ? { run_id: String(p.run_id) } : {}),
          },
          android: { priority: "high" },
        },
      }),
    },
  );

  if (!res.ok) {
    const err = await res.text();
    // Token no longer valid (app uninstalled / token rotated): forget it so
    // we stop trying. Only clear if it's still the same token.
    if (res.status === 404 || err.includes("UNREGISTERED")) {
      await supabase.from("profiles").update({ push_token: null })
        .eq("id", p.recipient_id).eq("push_token", token);
      return json({ skipped: "stale token cleared" });
    }
    console.error(`[send-social-push] FCM ${res.status}: ${err}`);
    return json({ error: "fcm failed" }, 502);
  }
  return json({ sent: true });
});

function buildText(p: Payload, name: string): { title: string; body: string } {
  switch (p.type) {
    case "follow":
      return { title: "New follower", body: `${name} started following you` };
    case "follow_request":
      return { title: "Follow request", body: `${name} wants to follow you` };
    case "follow_accept":
      return {
        title: "Request accepted",
        body: `${name} accepted your follow request`,
      };
    case "reaction":
      return { title: "New reaction", body: `${name} reacted to your run` };
    case "comment":
      return {
        title: `${name} commented on your run`,
        body: p.comment ?? "",
      };
  }
}

// ── Google OAuth (service-account JWT → access token), cached per instance ──

let cached: { token: string; expiresAt: number } | null = null;

async function accessToken(sa: ServiceAccount): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cached && cached.expiresAt - 60 > now) return cached.token;

  const header = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claims = b64url(JSON.stringify({
    iss: sa.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  }));
  const unsigned = `${header}.${claims}`;

  const pem = sa.private_key.replace(/-----[^-]+-----/g, "").replace(/\s/g, "");
  const key = await crypto.subtle.importKey(
    "pkcs8",
    Uint8Array.from(atob(pem), (c) => c.charCodeAt(0)),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(unsigned),
  );

  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: `${unsigned}.${b64url(new Uint8Array(sig))}`,
    }),
  });
  if (!res.ok) throw new Error(`oauth ${res.status}: ${await res.text()}`);
  const { access_token, expires_in } = await res.json();
  cached = { token: access_token, expiresAt: now + expires_in };
  return access_token;
}

function b64url(input: string | Uint8Array): string {
  const bytes = typeof input === "string"
    ? new TextEncoder().encode(input)
    : input;
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}
