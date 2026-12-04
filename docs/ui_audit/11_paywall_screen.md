# UI/UX Audit — Paywall Screen

Date: 2026-11-24
Files: `lib/screens/paywall_screen.dart`
Opened from: Settings Pro card, Home locked workout, Plan Overview locked week, unlock sheets.
Method: code walk-through of every icon, tap target and state (no device run).

## Every icon / option checked
| Element | Action | Status |
|---|---|---|
| ✕ close | pop (false) | Works; no label |
| Hero (runner icon) + tagline | — | OK |
| Top price bar | shows selected price | OK |
| 1 Choose your plan: Annual (crown, BEST VALUE) / Monthly cards | select (✓ / ○) | Works; 10px badge |
| Trial line (clock icon) | "N-day free trial" | OK |
| CTA: Start free trial / Continue with Annual / Monthly | purchase | Works; spinner, timeout + friendly errors |
| Renewal note | "Cancel anytime in Google Play…" | Android-only copy |
| Restore purchases | restore + "No active subscription found" | Works |
| Terms of Use / Privacy Policy | open browser | Works |
| 2 Why Endura: feature table (crown), pillars (lightning / speaker / lock-open) | — | See P1 #2 |
| 3 Our commitment: guarantee card (shield), trust chips | — | OK |
| Offering unavailable card (cloud-slash) + Retry | reload | Works |

## P1 — Trust / Store Copy

1. **Store name hardcoded to Google Play**
   - Problem: "Cancel anytime in Google Play…" in the renewal note — wrong on iOS, where App Store wording is required.
   - Fix: per-platform copy (App Store / Google Play).

2. **"Audio Cues" sold as a reason to pay, but it's free**
   - Problem: the Why Endura pillars list "Audio Cues · Live pace coaching", yet voice coaching is a free Settings toggle. Also the feature table has only a Pro column, so users can't see what's free (weeks 1–2, run tracking, feed).
   - Fix: Free vs Pro columns; only list what Pro actually adds.

## P2 — UX Gaps

3. **Jargon** — "VDOT pace matching"; say "Paces matched to your fitness".
4. **"Cancel anytime" repeated 4×** (renewal note, pillar, guarantee card, trust chip) — say it once near the CTA; use the space for proof (plan preview, results).
5. **No annual savings / per-month price** — Annual card should show "≈ ₹304/mo · save 39%" (computed from store prices, no hardcoded currency).
6. **Close ✕ has no tooltip/Semantics** and sits in tertiary colour — fine to be subtle, but it needs an accessible label ("Close").
7. **Small text** — 10px "BEST VALUE" badge and 11px labels; floor at 11–12px.
8. **No plan preview** — users are paying to unlock "the full plan" but never see it; show a blurred week 3+ preview from their own plan.

## Fix status (2026-11-28)

All 8 handled. Not committed, not device-checked.
1. Renewal note names the phone's store ("the App Store" / "Google Play").
2. Feature table = Free | Pro columns, honest rows (Pro's only gate is plan weeks 3+ / guided workouts after week 2 — `isPlanWeekLocked`). "Audio Cues" pillar removed (voice coaching is free); pillars now Full plan / Guided runs / Adaptive.
3. "VDOT pace matching" → "Paces matched to your fitness".
4. "Cancel anytime" only in the renewal note by the CTA: removed from plan-card subtitles, pillar, trust chip; the guarantee card was deleted.
5. Already present before this pass (annual "/month" equivalent + "SAVE N%" from store prices).
6. Close ✕ has tooltip/semantics "Close".
7. Badge 10→12px; pillar/trust text 11→12px.
8. Section 3 "WHAT YOU UNLOCK": blurred preview of the athlete's own week 3 (`PlanStore` + `MaterializedWeekStrip`), hidden without a plan.
Follow-up (user, 2026-11-28): Free/Pro table uses ✓ / ✕ (PhosphorIconsBold.check / x); the crown is replaced by PhosphorIconsFill.sparkle app-wide (paywall ×3, Settings Pro card, profile PRO badge, free-trial page). The onboarding "first half" crown was a distance icon, not a Pro marker — it now shows "21".
