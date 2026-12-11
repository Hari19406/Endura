# Workout types: Endura vs other running coaching apps

Researched 2026-12-11. Compares our `WorkoutIntent` enum and the 50 templates in
`lib/engines/config/workout_template_library.dart` (plus the walk/run program in
`lib/engines/plan/walk_run_program.dart`) with the session types other apps prescribe.

## 1. What we have today

| Our intent | Templates (ids) |
|---|---|
| `aerobicBase` | easy_steady, easy_progressive, easy_strides, easy_aerobic, easy_hilly, recovery_shakeout, recovery_walk_jog (+ walk_run for the Intro goal) |
| `endurance` | long_steady, long_progression, long_gp_finish, long_mid_block, long_cutdown, long_surges, long_strides, long_fartlek, long_hilly, medium_long_run |
| `threshold` | cruise_intervals_400/800/mile/2000, cruise_intervals_taper, tempo_continuous, threshold_progression, steady_state, tempo_intervals (broken tempo) |
| `vo2max` | vo2_400/600/800 (classic)/1000/1200, vo2_mixed, vo2_short_short, vo2_ladder, vo2_pyramid, vo2_thirty_thirty |
| `speed` | speed_hills, hill_repeats, speed_reps (200–400 m at R pace), speed_reps_intro, speed_hills_endurance, speed_flying_sprints |
| `raceSpecific` | race_gp_intervals, race_simulation, race_dress_rehearsal, race_negative_split, race_pace_progression, race_time_trial |

Display types (`WorkoutType`): easy, tempo, interval, long, quality, rest.

## 2. What other apps prescribe

| App | Session types it names | Non-running sessions |
|---|---|---|
| **Garmin daily suggested workouts** | Rest, active recovery (walks for entry-level users), endurance base (incl. run/walk), tempo (*= marathon pace*), threshold, VO2 max ("a handful of minutes" reps), anaerobic capacity (40–60 s reps; premium watches only), sprint (only when fully recovered) | None on the run side |
| **Runna** | Easy, recovery, long, tempo, intervals, hills (effort-based, no pace target, manual advance per rep), strides, time trial, race / parkrun workout. Instant Workouts on demand: easy, long, intervals, tempo, race, parkrun | Strength plan add-on (1–2/week), mobility (yoga, Pilates, stretching), cross-training and active recovery as tips |
| **Nike Run Club** | Recovery run, long run, tempo, short intervals, long intervals, hills, fartlek, treadmill versions of each | None in plans |
| **COROS** | Run/walk (beginner), threshold fartlek, hills + threshold combo, anaerobic-into-threshold, VO2 4-min reps, track pyramids. Running Fitness Test before HR-zone plans | Running-specific strength (60 min gym, 30 min bodyweight for uphill) |
| **Polar FitSpark** | HR-zone cardio sessions (warm-up / work / cool-down); follows Running Program targets | Strength circuits, core and mobility "supportive" sessions; 19 workouts in total, up to 4 suggestions a day |
| **TrainAsONE** | Assessment (6 min all-out, 3.2 km), threshold/tempo (~RPE 6), interval (~RPE 8), repetition (~RPE 9), economy, pickup, freestyle, long run, Tabata (8 × 20 s / 10 s), race (road / trail). Couch-to-5K algorithm | None (imports other activities only) |
| **Coopah** | Easy, intervals, tempo, long run as the three key sessions. "Just Run" non-race plan | Strength + yoga in every plan, with GIF exercise demos; "strength weeks" |
| **McMillan** (coaching method used by many apps) | Zones: Endurance (easy, long, medium-long), Stamina (tempo, cruise intervals, tempo intervals, steady state), Speed, Sprint. Signature: Mona fartlek (fartlek that gets faster) | Prehab videos |

## 3. Mapping their categories to our intents

| Their category | Our intent | Coverage |
|---|---|---|
| Recovery / active recovery | `aerobicBase` (recovery_shakeout, recovery_walk_jog) | ✅ Covered. Recovery was folded into easy on purpose. |
| Easy / base / endurance base | `aerobicBase` | ✅ Covered |
| Long run, medium-long, progression long | `endurance` | ✅ Strong: 10 variants, more than any app we checked |
| Tempo (Garmin meaning: marathon pace) | `raceSpecific` / `endurance` (long_gp_finish, race_gp_intervals) | ✅ Covered, but see the naming note in §5 |
| Threshold / stamina / cruise intervals | `threshold` | ✅ Strong |
| VO2 max / long intervals / pyramids | `vo2max` | ✅ Strong |
| Anaerobic capacity (40–60 s) / repetition | `speed` (speed_reps 200–400 m) | ✅ Covered |
| Sprint / strides / flying sprints | `speed` + easy_strides | ✅ Covered |
| Hills | `speed` (hill_repeats, speed_hills) + easy_hilly / long_hilly | ✅ Covered |
| Run/walk, Couch-to-5K | walk_run (Intro goal) | ✅ Covered |
| Time trial / race workout | race_time_trial, race_dress_rehearsal | ✅ Covered |
| **Standalone fartlek** (NRC, COROS, McMillan Mona, Kenyan float) | only long_fartlek | ⚠️ Partial |
| **Short fitness assessment** (TrainAsONE 6 min, COROS fitness test) | race_time_trial only | ⚠️ Partial |
| **Float / alternation threshold** (COROS threshold fartlek, Kenyan float) | none | ⚠️ Missing variant |
| **Mixed-system combos** (COROS hills + threshold, anaerobic into threshold) | vo2_mixed only | ⚠️ Partial |
| **Strength / core / mobility** (Runna, Coopah, COROS, Polar) | none | ❌ Missing |
| **Cross-training / active-recovery alternatives** (Runna, Garmin walks) | none | ❌ Missing |
| **On-demand single workouts** (Runna Instant Workouts, NRC guided runs) | none; the plan is the only source | ❌ Missing (a feature, not an intent) |
| Treadmill versions (NRC) | none | ➖ Low value |
| Tabata (TrainAsONE) | none | ➖ Niche, skip |

**Conclusion:** our six running intents already match or exceed every app checked. Garmin's seven types and McMillan's four zones map onto them cleanly. The gaps are (a) a few running variants and (b) everything that is not a run.

## 4. Recommendations, in priority order

1. **Strength & mobility sessions (new category, not a new `WorkoutIntent`).** This is the most common gap: Runna, Coopah, COROS and Polar all ship it, and Coopah puts it in every plan. Smallest useful version: an optional "Strength" item on 1–2 easy or rest days, with a fixed bodyweight routine (about 20 min, with exercise list and reps), marked done by tap rather than by GPS. It must stay out of volume, compliance matching and VDOT. Check this against the v1 scope rule (only coaching state = active race plan) before building.
2. **Standalone fartlek template under `threshold` or `vo2max`.** Time-based, for example 8 × (1 min on / 1 min float). Add a Mona-style option, 2 × (90 s, 60 s, 30 s, 15 s) on/off with float recoveries. It is effort-friendly for runners without good GPS pace, and NRC and COROS both lead with it.
3. **Float threshold variant.** Example: 5 × 1 km at threshold with 400 m float at marathon pace instead of a jog. This is the COROS "threshold fartlek" or Kenyan alternation. It slots into the `threshold` rotation as a later-phase progression of the cruise intervals.
4. **Short assessment run.** A 6-minute or 3.2 km effort to calibrate VDOT in week 1 for users without a PR. TrainAsONE and COROS both gate their plans on one. It would also feed the existing safe-recalibration path.
5. **Active recovery / cross-train option on rest days.** Let the user log "walk / bike / swim" as a rest-day alternative. Both Garmin (walks) and Runna do this.
6. **Later, as a feature: on-demand workouts** ("give me a tempo today" outside the plan), like Runna Instant Workouts. It reuses the existing templates, so it needs no new intent.

Not worth adding: Tabata, treadmill-specific copies, a separate "recovery" intent (deliberately removed).

## 5. Naming note

Garmin calls marathon-pace work "tempo", while we, McMillan and Runna use "tempo" for threshold. Our display type `tempo` covers `threshold` templates. That is fine, but the race-pace (`raceSpecific`) sessions should never be labelled "Tempo" in the UI, or Garmin users will read it wrongly.

## Sources

- Garmin: [Types of daily suggested workouts for runners](https://www.garmin.com/en-GB/blog/types-of-daily-suggested-workouts-for-runners/)
- Runna: [Understand your Runna workouts](https://support.runna.com/en/articles/18483623-understand-your-runna-workouts) · [Instant workouts](https://intercom.help/runna/en/articles/10116460-how-to-use-instant-workouts) · [Train your way](https://www.runna.com/training/train-your-way)
- Nike Run Club: [Speed guided runs](https://www.nike.com/au/running/guided-runs/speed) · [Short runs](https://nike.com/au/running/guided-runs/short-runs) · [Treadmill](https://www.nike.com/au/running/guided-runs/treadmill)
- COROS: [Workouts](https://au.coros.com/workouts) · [Plans](https://coros.com/plans)
- Polar: [FitSpark daily training guide](https://support.polar.com/fitspark-daily-training-guide)
- TrainAsONE: [Run types](https://taow.trainasone.com/faqs/2022/run-types) · [Glossary](https://taow.trainasone.com/glossary)
- Coopah: [App Store listing](https://apps.apple.com/app/id1587165314) · [Tom's Guide review](https://www.tomsguide.com/wellness/fitness/im-using-the-coopah-running-app-to-train-for-a-marathon-and-its-better-than-runna-for-beginners) · [TechRadar review](https://techradar.com/health-fitness/coopah-app-review-an-ideal-reasonably-priced-running-companion-app)
- McMillan: [Six Step Training System](https://www.mcmillanrunning.com/mcmillans-six-step-training-system/) · [Mona fartlek](https://www.mcmillanrunning.com/tempo-with-the-mona-fartlek/)

Caveat: no app publishes a complete catalogue. Runna, Coopah and NRC lists come from help pages and reviews, and the TrainAsONE run-types page is dated 2022.
