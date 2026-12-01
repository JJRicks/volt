# The slow finish on models without a finish model (finish-v13)

Volt's charging time to 100% on a model it has no reference for (every model but
the UT5 MAX) was the current rate: the charge still missing, over the live
current. That assumes the charger's full current to the end. A
constant-current, constant-voltage charger holds its current only up to its
voltage limit and then lets it fade, and the battery gauge doesn't follow that.

## What one full charge showed

A tester's GT3 Max on its standard charger, 42% to 100% with no gaps
(Nov 2026), the first complete charge we have from a model other than the
UT5 MAX:

- below 90%: about 5.6 minutes a percent at a steady 1.27 A;
- 90% to 96%: about 3 minutes a percent at the same current (the percent runs
  ahead);
- at 96%: the percent held for an hour. The charger stayed at full current
  for about half an hour more, then the current faded to under half of it;
- 97% to 100%: half a minute each.

90% to 100% took 79 minutes; the current rate showed 60. At 96% it showed 24
minutes for a one-hour wait, and the time grew as the current faded.

## The allowance

`FinishAllowance`, applied last (`ChargingEstimate.withFinishAllowance`), only
where the time to 100% is still the current rate's:

- **Below 90%:** the current rate to 90% (with the learned usable capacity
  where it applies), then the whole finish.
- **The rest of the constant-current part:** the charge still taken at full
  current, at the charge's own full current. While the percent holds, the
  minutes it has held count this down.
- **The fade:** from when the current falls to 90% of its full current, the
  time left comes from how far it has fallen, so a fading current always counts
  down and never reads as more charge to go.

**GT3 Max seed (standard charger):** from 90%, 1.09 Ah at full current, 0.063
Ah less a percent above it, then a 28-minute fade to 45% of the full current.
It applies on the standard charger, or with no charger chosen, at a full
current up to 1.25 times the seed's 1.27 A. A charge watched from below 90% at a
lower current (a cold battery, a weaker charger) uses its own full current.

**Generic, every other model and charger** (including a GT3 Max on a fast
charger, which no recording has shown): no run-ahead (the rest of the rated
capacity at full current, as the current rate assumes), then a 40-minute fade
to 30% of the full current. That's about 1.4 times the seed's fade and it ends
lower, so it errs long. On the GT3 Max charge it shows 100 minutes from 90%
for 79. It scales with the live current, but it doesn't know a fast charger's
fade, which is likely longer.

**The scooter's own charges come first.** Once a complete charge is recorded,
the learned curve sets the time to 100% (its finish matches the live power and
voltage), and the allowance changes nothing. A charge that ended short of 100%
(such as the GT3 Max's charge that lost its link at 96%) teaches no finish.

Charge done by plans with the same finish after the rated-capacity time to 90%.
A limit of 100% is the time to 100%. A lower limit keeps its own time, up to
the time to 100%.

## Plug-in catch-up (plug-v1)

Just after plug-in, a gauge can race through a percent or two. The GT3 Max went
from 37% to 40% in under two minutes, then took about five minutes a percent.
Two such recordings read as "Recordings disagree" on What Volt has learned, and
the fast percents look like fast charging. A percent left within the
first five minutes of a recording now teaches nothing when it took at most a
third of the time of the percent right after it.

## Accuracy on the full charge

Minutes left, estimated against actual. "Before" is v12; "after" is
finish-v13. Each charge learns only from the charges before it, and none of
them was complete.

| Level | Before | After | Actual |
|---|---|---|---|
| 80% | 121 | 138 | 136 |
| 90% | 60 | 78 | 80 |
| 95% | 30 | 64 | 65 |
| 96%, entering the hold | 24 | 61 | 62 |
| 96%, 30 min later | 25 | 31 | 32 |
| 96%, 55 min later | 45 | 6 | 7 |

The seed was fitted to this charge, so it isn't an independent test. The one
other GT3 Max charge to reach 96% (link lost 45 minutes into the hold) started
its fade about 3 minutes before the seed puts it. A second complete charge
would confirm it.

UT5 MAX: every owner recording (21 charges, both chargers, with and without
history, limits 100%, 80% and unknown) and six more recordings from another tester (replayed as a UT5 MAX)
replay byte for byte the same through v12 and finish-v13, and the learned card
for them is unchanged.

Tests: `tests/FinishAllowanceTest.java`, `tests/PlugInCatchUpTest.java` and the
level and peak tests in `tests/ChargeProgressTrackerTest.java`.
