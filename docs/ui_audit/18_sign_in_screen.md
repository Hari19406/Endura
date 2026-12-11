# UI/UX Audit — Sign-in / Sign-up

Date: 2026-12-09 (checked against the ui-ux-pro-max pre-delivery checklist)
Files: `lib/screens/auth_screen.dart`
Method: code walk-through, contrast ratios computed from the colours, and a widget run at 1.5x / 2x text on a 375 px phone.

## Every control checked
| Element | Action | Status |
|---|---|---|
| Google button | Google sign-in | Works; label just "Google" (P2 #9) |
| Email / Password | validated on submit | Works; no autofill (P1 #2) |
| Eye icon | show / hide password | Works; no label (P2 #8) |
| Forgot password | sends reset link | No feedback on success (P1 #1) |
| Sign Up / Sign In | submit, lock against double taps | Works |
| "Log in" / "Sign up" toggle | switch mode | Tiny target (P1 #5) |
| Terms / Privacy | open in browser | 11 px links (P1 #5) |
| "Check your email" dialog | go to sign in | No resend (P2 #6) |

## P1 — Bugs
1. **Forgot password shows nothing on success** — the "we sent a reset link" message is only in the error path, so a working request just stops the spinner.
2. **No password-manager support** — no autofill hints, so managers can't fill or save.
3. **Raw server or network text can reach the user** (anything not in the friendly list).
4. **Overflows at large text** — "Already have an account? Log in" overflows at 1.5x and 2x text.
5. **Tiny, unlabeled targets** — the Log in / Sign up toggle, Forgot password and the legal links are a few px high and not announced as buttons or links.

## P2 — UX gaps
6. **Dead end on confirmation** — no Resend email or Open mail app, also on "Please confirm your email".
7. **Low contrast** — hints, "Or" and the legal text are 3.3–3.9:1 (4.5 needed); field borders are 1.5:1 (3 needed), so fields are hard to see.
8. **Not announced** — the error banner isn't read out; labels aren't tied to fields; the eye icon has no name.
9. **Copy** — "Sign Up Account", button says "Google" while messages say "Continue with Google", sample email "eg. johnfrans@gmail.com" from a reference design.
10. **Wrong loading cue** — the Sign In button spins during the Google flow; the Google button doesn't.
11. **Fixed black palette** ignores the light theme (like onboarding; note only).
12. **A signed-out returning user sees "Sign Up" first.**

## Fix status
11 of 12 fixed 2026-12-09 (12, Sign Up shown first to returning users, left as is). Not committed, not device-checked.
1. Forgot password confirms ("If … has an account, we've sent a reset link"); needs a valid email first.
2. AutofillGroup + email / password / new-password hints.
3. `friendlyAuthError`: known messages, "No connection…", else a generic line (raw text only logged).
4. Toggle and legal rows wrap; no overflow at 1.5x / 2x text (tested).
5. 48 px Log in / Sign up, Forgot password and Terms / Privacy buttons (links announced).
6. Resend email in the "Check your email" dialog and under "Please confirm your email" (30 s between sends).
7. Hints 5.4:1; field outlines 3:1+. 8. Error banner announced, labels tied, eye icon named.
9. Copy: "Create your account", "Continue with Google", you@example.com.
10. Only the button you pressed spins. 11. Palette note only.
