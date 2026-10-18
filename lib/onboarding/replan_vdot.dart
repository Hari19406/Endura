/// Re-plan VDOT rule, pulled out of the onboarding shell so it can be unit
/// tested without pumping the wizard.
///
/// Background: a re-plan (Home → `OnboardingScreen(shortenedMode: true)`)
/// prefills the previous plan's answers. Those answers include a first-timer's
/// "how long can you run nonstop" estimate (`run_capability`) and the race time
/// typed at the last onboarding — both older than the VDOT the engine has since
/// earned from real runs. Re-applying either reset an athlete who had climbed
/// to, say, vDOT 36 back to a 30–34 estimate.
library;

/// True when the VDOT already in engine memory must be kept as-is.
///
/// Only on a re-plan ([replanning]), only when that VDOT came from real
/// evidence ([storedVdotProvisional] is false — a race time, or weeks of runs),
/// and only until the athlete types a new time on this pass
/// ([newTimeEntered]). A capability estimate, a placeholder time or a time
/// restored from the last onboarding never outranks it.
///
/// A provisional stored VDOT (the athlete never produced real evidence) is not
/// kept, so a capability answer can still seed the new plan.
bool keepsEarnedVdot({
  required bool replanning,
  required bool storedVdotProvisional,
  required bool newTimeEntered,
}) => replanning && !storedVdotProvisional && !newTimeEntered;
