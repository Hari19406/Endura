// Deletes the calling user's PostHog person profile as part of account
// deletion, while KEEPING their events (delete_events: false).
//
// Why keep events: once the person profile (properties) is gone and the
// Supabase account is deleted, the remaining events are tied only to a
// random UUID that no longer maps to anyone — anonymised usage data we can
// still use for funnels/retention. The client stopped sending email to
// PostHog, so events themselves carry no direct identifiers.
//
// Requires secrets (supabase secrets set ...):
//   POSTHOG_PERSONAL_API_KEY  personal API key with person:write scope
//   POSTHOG_PROJECT_ID        numeric PostHog project id
//   POSTHOG_API_HOST          optional, defaults to https://eu.posthog.com
//
// The personal API key must never ship in the app — that's why this runs
// server-side. JWT verification is on (default), so only a signed-in user
// can delete their own person, never someone else's.

import { createClient } from "npm:@supabase/supabase-js@2";

Deno.serve(async (req) => {
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) {
    return json({ error: "missing auth" }, 401);
  }

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_ANON_KEY")!,
    { global: { headers: { Authorization: authHeader } } },
  );
  const { data: { user }, error: userError } = await supabase.auth.getUser();
  if (userError || !user) {
    return json({ error: "invalid user" }, 401);
  }

  const apiKey = Deno.env.get("POSTHOG_PERSONAL_API_KEY");
  const projectId = Deno.env.get("POSTHOG_PROJECT_ID");
  const host = Deno.env.get("POSTHOG_API_HOST") ?? "https://eu.posthog.com";
  if (!apiKey || !projectId) {
    console.error("[delete-analytics-person] PostHog secrets not configured");
    return json({ error: "not configured" }, 500);
  }

  const res = await fetch(
    `${host}/api/projects/${projectId}/persons/bulk_delete/`,
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${apiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        distinct_ids: [user.id],
        delete_events: false,
        delete_recordings: true,
      }),
    },
  );

  if (!res.ok) {
    const body = await res.text();
    console.error(
      `[delete-analytics-person] PostHog ${res.status}: ${body.slice(0, 500)}`,
    );
    return json({ error: "posthog request failed", status: res.status }, 502);
  }

  return json({ ok: true, result: await res.json() }, 200);
});

function json(body: unknown, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}
