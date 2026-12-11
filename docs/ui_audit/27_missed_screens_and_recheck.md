# 27 — Missed screens + re-check of screens 02–13 (ui-ux-pro-max)

Date: 2026-12-09. Not committed.

## Never audited, now fixed
- **Reset password**: light-theme hex colours → tokens; named Back/eye buttons; autofill hints; plain errors (`resetPasswordError`, expired link); error announced; labels tied to fields.
- **Comments sheet**: load failure no longer shows "No comments yet" (error + Try again); report someone else's comment (`SocialService.reportComment`); avatar opens profile; Close/Send/Delete/Report named, 48px; 2000-char limit with counter near the end; each comment read as one item.
- **Device pairing**: Back named; "RSSI -62" → Strong/Good/Weak; connect failure now says so; non-permanent permission denial offers Allow instead of blank.
- **Race history**: skeleton while loading; DB error is an error (Try again), not "No races yet"; rows announced as one sentence.
- **Plan complete card**: emoji → icon; CTA is a 48px `Tappable`; 11px labels; stat chips wrap at large text.
- **Rename sheet**: Save is a 48px `Tappable`.
- **Unlock sheet**: Close named; copy now matches the Free|Pro table (first 2 weeks free, Pro unlocks the rest).

## Re-check sweep (screens 02–13 and shared widgets)
- 9 unnamed icon buttons (Back/Close/Dismiss) now have tooltips.
- ~18 bare `GestureDetector` tap areas now announced as buttons (selected/label where relevant): shoe card, route-map taps, effort chips, home workout card + View plan, notification avatar, locked week card, countdown skip, best-effort tiles, race distance chips, RPE, unit toggle, share template picker, paywall plan card + legal links, onboarding add-race.
- RPE squares 36→48px tall; photo delete target 32→44px.

## Left alone (noted)
Pre-run check (dormant, flag off), free-trial page (hidden by flag), several decorative/tiny `<11px` captions in cards, History long-press rename discoverability.
