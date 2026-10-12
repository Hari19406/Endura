# Competitor Coaching-Intelligence Benchmark

Status: research input for `architecture_decisions.md` D3–D6. This document makes **no** architecture changes.
Date: 2026-10-12. All sources were accessed on that date.

**How to read the evidence labels**
- **Verified (official):** stated in the vendor's help centre, owner's manual, press release or official blog.
- **Verified (secondary):** stated in reputable press or reviews, but not confirmed by an official source.
- **Community:** user reports in forums. This is not vendor policy.
- **Not found:** no public source located. Do not assume the behaviour exists or does not exist.

We do not infer or describe internal algorithms. Where a vendor's own sources disagree, both are cited.

---

## 1. Summary matrix

| Product | Adapts to performance | Missed workouts | Target-pace changes | RPE / environment | Explains decisions | Auto vs consent |
|---|---|---|---|---|---|---|
| Runna | Yes: pace *recommendations* from speed-session trends [R1] | Plan "adapts around completed sessions"; check-in after several misses [R2] | User-accepted pace updates; manual race-time edits [R1][R3] | Heat: suggested pace changes [R4]. Illness: user-initiated "Not Feeling 100%" [R5] | Pace Status cards + "View update" [R1] | **Consent** for pace and heat changes [R1][R4] |
| Garmin Coach / Run Coach | Yes ("adjust based on your performance") [G1][G2] | Official: not documented. Community: future workouts adapt, no rescheduling [G5] | Not documented | Run Coach responds to temperature-shortened runs [G2]. Heat/altitude adjust VO2 max [G4] | Not documented | Appears automatic. No approval step documented [G1][G2] |
| Garmin Daily Suggested Workouts | Updates with training habits, recovery time, VO2 max [G3] | n/a (daily) | Not documented | Not documented for DSW | Not documented | Automatic suggestion; user can *Dismiss* [G3] |
| COROS | Zones update as fitness changes; upcoming workouts follow new zones after a fitness test [C1][C2] | Not found | Via zone changes [C1][C2] | Effort Pace (terrain-adjusted) [C2] | Zone and metric displays [C2][C3] | Zone updates appear automatic [C1][C2] |
| Nike Run Club | **In-app Coach Plans removed** [N1] | n/a | n/a | n/a | n/a | n/a |
| TrainingPeaks | Threshold-improvement detection (increases only) [T1] | Manual move/shift (Premium for future dates) [T2] | Via threshold/zones [T1] | Not found | Compliance colours [T3] | **User choice:** notify-only or auto-apply [T1] |
| Final Surge | Not found | Manual apply/shift/remove plan [F1] | Not found in official docs | Not found | Not found | Manual |
| Strava | Performance Predictions (estimates, not a plan) [S1]. Plans moved to Runna [S2] | n/a | n/a | RPE input feeds Relative Effort/Fitness [S3] | AI activity summaries [S4] | Insights only |
| McMillan | Calculator-based paces, re-calculate periodically [M1] | Not found | Manual re-calculation [M1] | Heat-adjustment calculator [M2] | Not found | Manual |
| Polar Running Program | Four-weekly level up/same/down recommendation [P1][P2] | Not documented; sessions can be moved within a week [P1] | Not applicable (HR-zone based) [P1] | Not linked to Recovery Status [P1] | Star ratings by HR-zone time [P1] | Athlete chooses, but cannot go against the recommended direction [P2][P3] |

---

## 2. Findings by product

### Runna
- **Pace adaptation (official):**
  - Only intervals, tempo runs and time trials are eligible.
  - A recommendation appears only when "a clear trend" is detected. Mixed data shows "Variable Pace Detected".
  - Recommendations are not automatic: "you don't have to accept it". Accepting changes only pace targets, never the plan structure.
  - Free runs and manual uploads are excluded.
  - Runna's article says recommendations cannot account for weather, terrain, sleep or fuelling. [R1]
- **Explanation (official):** Status cards show "Pace on Point", "Ahead of the Pack", "Let's Review Your Pace", "Variable Pace Detected" or "Monitoring Your Pace Data". "View update" shows the change. [R1]
- **Manual override (official):** The athlete can edit their estimated race time and pace targets. [R3]
- **Missed sessions (official):**
  - Skipping is distinguished from rearranging (drag-and-drop).
  - "Your plan adapts around your completed sessions."
  - After several misses in a row, Runna "will check in". The mechanism is not described. [R2]
- **Heat (official):**
  - Suggestions appear when feels-like temperature is above ~20 °C, on the day of the run or the day before.
  - The athlete taps *Accept* or *Keep as planned*.
  - "Plan progression, race time estimate, and weekly mileage are completely unaffected."
  - Outdoor runs only; hill sessions excluded. [R4]
  - *Conflict:* press coverage says it "automatically adjusts pace targets" [R4b]. The help centre (consent) is treated as authoritative.
- **Illness / fatigue (official):** "Not Feeling 100%" is user-initiated:
  - lasts 3–14 days;
  - choices are reduced difficulty, easy and long runs only, short easy runs only, or no running;
  - it ends with a return phase. [R5]
- **Post-run (official):** Workout Insights give AI feedback after a thumbs up/down rating, and "will not impact your training plan". [R6]

### Garmin Coach, Run Coach and Daily Suggested Workouts
- **Garmin Coach (official blog):** "These workouts will adjust based on your performance as your fitness improves." Run Coach "adapt[s] to your performance, recovery and health metrics", using VO2 max, lactate threshold, training history, sleep, stress and recovery status. [G1]
- **Run Coach (official press release, 19 Sep 2024):** Plans adapt when a runner "crushes" a workout, "delays their run because they're feeling a little under the weather", or "cuts their run short because of extreme temperatures". The release describes no explanation UI and no approval step. [G2]
- **Daily Suggested Workouts (official manual):**
  - Requires a VO2 max estimate.
  - "Updates automatically to changes in training habits, recovery time, and VO2 max."
  - The user can *Do Workout* or *Dismiss*, and prompts can be turned off. [G3]
- **Heat / altitude (official manual):** VO2 max and training-status interpretation are adjusted above ~22 °C and above 800 m. Heat needs phone weather data. [G4]
- **Missed workouts:**
  - Official: no help-centre or manual statement found.
  - Community: Coach plans adapt rather than allow rescheduling; behaviour varies by plan type and version [G5].
  - A secondary source says multiple skips trigger a prompt to pause the plan [G6]. Not officially confirmed.

### COROS
- **Zones (official):** Pace zones come from runs or a fitness test and "update over time as your fitness changes". New zones are not applied to past workouts. [C2]
- **Fitness test (official):** After a test, "any upcoming workouts on your calendar will automatically adjust to match your new fitness." Retesting every 12–16 weeks is recommended. [C1]
- **Terrain (official):** "Effort Pace" adjusts pace for terrain to a flat-ground equivalent. [C2]
- **Training metrics (official):**
  - Training Load, Base Fitness, Load Impact, Intensity Trend and a recovery timer.
  - Recovery explicitly excludes sleep, HRV and stress. [C3]
- **Plan adaptation to missed workouts:** Not found. The marathon plan is personalised at creation from user criteria [C4].

### Nike Run Club
- **Official:** "We've removed Coach Plans in their current form to focus on new features and experiences." Plans are now downloadable PDFs. Guided Runs remain. [N1]
- Not a benchmark for adaptive coaching. Its downloadable plans advise adjusting by feel ("Sometimes the best speed run or long run will be no run.") [N2]

### TrainingPeaks
- **Threshold notifications (official):**
  - Detection from uploads. For run pace: the "Peak 45 Min Average Pace is faster than the currently set threshold".
  - "TrainingPeaks does not suggest decreases in threshold."
  - The athlete chooses notify-only or "automatically apply suggested threshold changes".
  - Off by default. [T1]
- **Missed workouts (official):** Manual drag and shift. Moving future-dated workouts requires Premium. Coach-locked workouts cannot be moved. [T2]
- **Compliance (official):** Planned vs completed colours:
  - green ±20 %;
  - yellow 50–79 % or 121–150 %;
  - orange more than 50 % off;
  - red not completed;
  - grey unplanned.
  - Basis is TSS, then duration, then distance by default. [T3]

### Final Surge
- **Official:** Plans are applied to a start or end date, then shifted or removed manually. [F1]
- No official source found for automatic adaptation, pace recalibration or explanations. Third-party guides describe manual threshold entry. Not used as evidence.

### Strava
- **Plans (official):** Running training plans moved to Runna. New plans cannot be created on the Strava website from 10 July. [S2]
- **Performance Predictions (official):**
  - Needs at least 20 runs in 24 weeks.
  - Refreshes after each upload.
  - "Relies only on real activity data", not estimated VO2 max.
  - Assumes a flat course. [S1]
- **Perceived Exertion (official):** A manual 1–10 entry. It can drive Relative Effort and Fitness when heart rate is missing or wrong. [S3]
- **Athlete Intelligence (official):** Generative-AI activity summaries with "Say More". Covers pace, GAP, HR and zones. Subscriber-only. [S4]

### McMillan Running
- **Official site:** Recommends re-calculating paces "usually every 4-8 weeks". Calculator results "will need to move to faster speeds as the program progresses". [M1]
- **Official site:** Publishes a heat-adjustment calculator for training paces. [M2]
- App-level automatic adaptation: Not found.

### Polar Running Program
- **Official support:**
  - "After four weeks of base building, it's time to update the program."
  - The options are "proceed to the next level, continue at the same level or go down a level".
  - The athlete responds to the suggestion, but cannot go against its direction. If the suggestion is to go back, they "cannot choose to go up a level". If it is to advance, they cannot go back. [P2]
  - Short plans have no base-building update. [P2]
  - Polar's blog says the user ultimately makes the decision [P3]. Treat it as a constrained choice.
- **Official FAQ:**
  - Only sessions with heart rate count; manual entries are excluded.
  - Sessions can be moved within the same week.
  - "The Polar Running program and Recovery Status are not directly linked."
  - Star ratings reflect time in each HR zone.
  - The program cannot be edited after creation. [P1]

---

## 3. Patterns worth noting (observable, cited)

1. **Pace changes need a trend and the athlete's consent:**
   - Runna recommends only after "a clear trend", over speed sessions only, excluding free runs [R1].
   - TrainingPeaks lets the athlete choose notify-only or auto-apply, and suggests increases only [T1].
2. **Environment adjusts the day's targets, not fitness:** Runna's heat changes leave progression and race estimates "completely unaffected" [R4]. McMillan offers heat-adjusted paces [M2].
3. **Terrain-normalised pace exists as a display metric:** COROS Effort Pace [C2] and Strava GAP [S4].
4. **Unplanned or manual data is excluded from evidence:** Runna excludes free runs and manual uploads [R1]. Polar excludes manual sessions [P1].
5. **Status labels are the main explanation surface:** Runna's Pace Status cards [R1], Polar's star ratings [P1], TrainingPeaks' compliance colours [T3].
6. **Illness handling is athlete-initiated, with a return phase:** Runna "Not Feeling 100%" [R5].
7. **Post-run AI commentary is separate from plan changes:** Runna Workout Insights "will not impact your training plan" [R6]. Strava Athlete Intelligence is commentary only [S4].
8. **Fully automatic adaptation relies on wearable physiology** (Garmin VO2 max, sleep, stress, recovery [G1][G2][G3]). This is outside Endura's V1 scope.

## 4. Gaps Endura could address (where we found no public evidence of the behaviour)

- **Explaining blocked decisions:** No source shows an app telling the athlete *why a change was not made*, e.g. a taper lock or rejected evidence.
- **A decision history:** No product documents a persistent "why my plan changed" log. Runna shows a current status; TrainingPeaks shows compliance per workout.
- **Pace evidence corrected for heat and terrain:** Runna's pace recommendations explicitly cannot account for weather or terrain [R1], while separate heat and terrain tools exist [R4][C2]. We found no documented product that combines them in pace *evaluation*.
- **Downward recalibration with safeguards:** TrainingPeaks suggests increases only [T1]. Runna's "Let's Review Your Pace" covers decreases [R1]. Guard rules (taper lock, cooling-off period) are not publicly described anywhere.
- **Missed-session handling made visible:** Garmin and Runna describe adaptation in one line [G1][R2], with no public detail of what changes or how it is shown.

---

## 5. Evidence limitations

- **Garmin:** Missed-workout behaviour is documented only in forums and secondary press. Official sources describe adaptation only in general terms.
- **COROS:** No official source confirms plans adapt to missed or completed workouts. Background zone updates are described, but data thresholds are not.
- **Final Surge and McMillan:** Official documentation covers manual plan management and calculators only. App-level adaptation is unknown.
- **Nike Run Club:** In-app plans are retired [N1]. The removal date is not stated.
- **Runna:** Two Pace Insights articles differ on label names [R1]. Press coverage and the help centre disagree on whether heat changes are automatic [R4][R4b]. Features are rolling out gradually, so the in-app experience may differ.
- **Polar:** The support page [P2] and the blog [P3] describe athlete choice differently. [P3] was seen only through search excerpts.
- **Garmin owner's manuals** vary by device generation. Quotes come from the Forerunner 945/955 manuals.
- **What these sources cannot tell us:** Help-centre wording describes the intended behaviour, not measured behaviour. Hands-on testing was **not** done. No internal algorithm can be inferred from these sources.

## 6. Implications for Endura (input to architecture_decisions.md, no changes made)

| ADR item | Benchmark signal | Implication |
|---|---|---|
| D3: evidence for vDOT | Runna uses speed sessions only, needs a trend, excludes free runs [R1]. TrainingPeaks uses a 45-min threshold pace [T1] | Supports option B (linked quality sessions, trend required, unplanned runs excluded). Easy-run evidence (option C) is not supported by any documented product |
| D3: heat and terrain | Heat adjusts targets, not progression [R4]. Terrain normalisation is a display metric [C2] | Support "heat/hills suppress or qualify evidence" over "heat changes vDOT". Keep WeatherScaler as a target-only overlay |
| D5: consent | Runna requires consent for pace and heat [R1][R4]. TrainingPeaks lets the user choose [T1]. Garmin appears automatic [G2][G3] | Market expectations vary. Our recommended matrix (paces automatic + notified after a guarded shift) is *more* automatic than Runna. Re-confirm, or consider an opt-in "auto-apply pace updates" setting like TrainingPeaks |
| D4: progression | Polar: four-weekly level up/same/down, a choice limited to the recommended direction [P2]. COROS: 3:1 down-week recommendations [C3] | A hold/regress-only progression rule is consistent with documented practice |
| D6: explanations | Status cards and labels are the norm [R1][P1][T3]. No decision history found | Status labels for the current state, plus a decision history for what changed or was blocked, is a differentiator |
| Missed sessions (D1/D7) | Runna checks in after several misses [R2]. Runna and Polar exclude unplanned or manual data [R1][P1] | Supports D7 (linked runs only) and a consent-based return-to-training prompt |
| Illness | Runna: athlete-initiated adjustment with a return phase [R5] | A candidate *deferred* feature. Fits V1 only as user-initiated, with no readiness score |

**Recommended next step before finalising D3–D6:** hands-on testing of Runna (pace insights, heat, missed-run check-in) and Garmin Run Coach (missed and shortened runs), with screenshots to confirm the documented behaviour.

---

## Sources

- [R1] Runna — What Are Pace Insight Recommendations and How Do They Work? https://support.runna.com/en/articles/10854865-what-are-pace-insight-recommendations-and-how-do-they-work ; What are Pace Insights and How do They Work? https://support.runna.com/en/articles/14656203-what-are-pace-insights-and-how-do-they-work
- [R2] Runna — How and when to skip a run. https://support.runna.com/en/articles/15012850-how-and-when-to-skip-a-run-managing-missed-sessions-in-your-training-plan
- [R3] Runna — Adjusting Your Estimated Race Time and Pace Targets. https://support.runna.com/en/articles/6205998-adjusting-your-estimated-race-time-and-pace-targets
- [R4] Runna — How Does Runna Adapt My Workouts for Heat and Humidity? https://support.runna.com/en/articles/15647483-how-does-runna-adapt-my-workouts-for-heat-and-humidity ; press release https://www.runna.com/press/runna-announces-new-updates
- [R4b] 9to5Mac — Runna now automatically adapts training paces based on heat and humidity (29 Jul 2026). https://9to5mac.com/2026/07/29/runna-now-automatically-adapts-training-paces-based-on-heat-and-humidity/
- [R5] Runna — How to use Not Feeling 100%. https://support.runna.com/en/articles/13531498-how-to-use-not-feeling-100 ; Feeling unwell. https://support.runna.com/en/articles/12809806-feeling-unwell-how-to-adapt-your-training-plan
- [R6] Runna — What Are Workout Insights? https://support.runna.com/en/articles/10494265-what-is-the-workout-insights-feature
- [G1] Garmin blog — How to use Garmin Coach training plans for runners. https://www.garmin.com/en-US/blog/fitness/garmin-training-plans-for-runners/
- [G2] Garmin press release — Train smarter with personalized Garmin Coach training plans (19 Sep 2024). https://www.garmin.com/en-US/newsroom/press-release/wearables-health/train-smarter-with-personalized-garmin-coach-training-plans-that-can-adapt-to-help-you-reach-your-goals/
- [G3] Garmin Forerunner 955 manual — Following a Daily Suggested Workout. https://www8.garmin.com/manuals/webhelp/GUID-9D99A9D4-467A-4F1A-A0EA-023184FEA3DD/EN-US/GUID-1F857C7A-31A2-46AF-A639-2C3F5ECC3AF1.html
- [G4] Garmin Forerunner 945 manual — Heat and Altitude Performance Acclimation. https://www8.garmin.com/manuals/webhelp/forerunner945/EN-US/GUID-70386BCC-5682-4C5C-9A87-C32AF9B6473B.html
- [G5] Garmin Forums (community) — Reschedule a missed workout in Garmin Coach plan. https://forums.garmin.com/apps-software/mobile-apps-web/f/garmin-connect-web/400635/reschedule-a-missed-workout-in-garmin-coach-plan
- [G6] Tom's Guide (secondary) — How to download a free 5K training plan to your Garmin watch. https://www.tomsguide.com/how-to/download-training-plan-garmin-watch
- [C1] COROS — How to Use the COROS Running Fitness Test. https://coros.com/us/stories/coros-metrics/c/running-fitness-test
- [C2] COROS — EvoLab: Personalized Pace Zones. https://coros.com/stories/coros-metrics/c/evolab-updated-pace-zones
- [C3] COROS Support — EvoLab / Fitness Metrics; Understanding the Recovery Widget. https://support.coros.com/hc/en-us/articles/4412789816724-EvoLab ; https://support.coros.com/hc/en-us/articles/15406707571732-Understanding-the-Recovery-Widget
- [C4] COROS — November 2023 update (Personalized Marathon Plans). https://coros.com/stories/press-release/c/coros-november-2023-update-brings-host-of-new-features-including-all-new-personalized-marathon-plans
- [N1] Nike Help — Does the NRC App have training plans? https://www.nike.com/ca/help/a/nrc-plan
- [N2] Nike — NRC Half-Marathon Training Plan (PDF). https://www.nike.com/pdf/Nike-Run-Club-Half-Marathon-Training-Plan-Audio-Guided-Runs.pdf
- [T1] TrainingPeaks Help — How do I change my Threshold Notification Settings? https://help.trainingpeaks.com/hc/en-us/articles/204072304-How-do-I-change-my-Threshold-Notification-Settings ; How does TrainingPeaks calculate my threshold? https://help.trainingpeaks.com/hc/en-us/articles/204071774-How-does-TrainingPeaks-calculate-my-threshold
- [T2] TrainingPeaks Help — How do I move a workout? https://help.trainingpeaks.com/hc/en-us/articles/204072164-How-do-I-move-a-workout
- [T3] TrainingPeaks Help — Workout Card Overview. https://help.trainingpeaks.com/hc/en-us/articles/204861204-Workout-Card-Overview
- [F1] Final Surge Support — Applying Training Plan to Calendar; Apply, Shift & Remove Training Plans. https://support.finalsurge.com/hc/en-us/articles/360040822554-Applying-Training-Plan-to-Calendar ; https://support.finalsurge.com/hc/en-us/articles/4409330580759-Apply-Shift-Remove-Training-Plans
- [S1] Strava Support — Performance Predictions. https://support.strava.com/en-us/articles/15401591-performance-predictions
- [S2] Strava Support — Training Plans for Runners. https://support.strava.com/en-us/articles/15401942-training-plans-for-runners
- [S3] Strava Support — Perceived Exertion. https://support.strava.com/en-us/articles/15401767-perceived-exertion
- [S4] Strava Support — Athlete Intelligence on Strava. https://support.strava.com/en-us/articles/15401629-athlete-intelligence-on-strava
- [M1] McMillan Running — Calculate Your Optimal Training Paces; Training Plan Guide. https://www.mcmillanrunning.com/calculate-your-optimal-training-paces/ ; https://www.mcmillanrunning.com/training-plan-guide/
- [M2] McMillan Running — Heat Adjustment Calculator. https://www.mcmillanrunning.com/mcmillan-heat-adjustment-calculator/
- [P1] Polar Support — Polar Running Program FAQs. https://support.polar.com/en/support/polar_running_program_faqs
- [P2] Polar Support — Get started with the Polar Running Program. https://support.polar.com/ie-en/get-started-with-the-polar-running-program
- [P3] Polar blog — Running Program (base-building recommendations). https://www.polar.com/blog/?p=3280
