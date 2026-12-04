// Server-side PostHog capture, for events that happen while the app may be
// closed. Best-effort: nothing here may throw, because analytics must never fail
// a referral.
//
// Requires secrets (supabase secrets set ...):
//   POSTHOG_PROJECT_API_KEY  the project key (phc_...), same one the app uses
//   POSTHOG_CAPTURE_HOST     optional, defaults to https://eu.i.posthog.com

export async function captureEvent(
  event: string,
  distinctId: string,
  properties: Record<string, unknown> = {},
): Promise<void> {
  try {
    const apiKey = Deno.env.get("POSTHOG_PROJECT_API_KEY");
    if (!apiKey) return;
    const host = Deno.env.get("POSTHOG_CAPTURE_HOST") ?? "https://eu.i.posthog.com";

    const res = await fetch(`${host}/i/v0/e/`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        api_key: apiKey,
        event,
        distinct_id: distinctId,
        properties,
      }),
      signal: AbortSignal.timeout(3000),
    });
    if (!res.ok) console.error(`[posthog] ${event}: HTTP ${res.status}`);
  } catch (e) {
    console.error(`[posthog] ${event}: ${e}`);
  }
}
