# Connection and recording reference

Implementation details and measurement interpretation for Volt. Start with the [user guide](user-guide.md).

## Security and the handlebar fallback

The electronic lock and configured four-digit handlebar PIN are separate ways
to retain access. Security reads PIN state, changes/configures the owner's PIN and
enables a configured fallback PIN. PIN digits are excluded from ordinary
diagnostics, event logs and ride exports. Test handlebar unlocking while parked
before relying on it away from home. The in-app guide and official UT5 MAX FAQ
explain the button sequence:
https://service.naveetech.com/ut5-max/faqs/

The 6/12/24-hour Lock duration setting controls how long the scooter stays on
while electronically locked. Powering off after that duration does not prove
it will be unlocked. Keep the PIN fallback; do not rely on automatic unlocking
after 24 hours.

Proximity unlock requires this phone's Bluetooth bond and an enabled, configured
handlebar PIN. Security shows the prerequisites and confirms the scooter setting.
Availability and physical behavior still depend on firmware.

The scooter may disconnect for a moment after proximity unlock is turned on
(a GT3 Max restarts its Bluetooth after the change). Volt does not report that
change as cancelled: it reconnects by itself and confirms it from the first
status read, or says it was not confirmed. If the reconnect does not happen
within a minute, or no reconnect follows (Bluetooth turned off, the app paused
in the background), the change is reported as not confirmed, never as
cancelled. Turning proximity unlock off never needs the pairing.

If proximity unlock reads on and this phone is not paired (for example after
pairing did not finish, or after the official app turned it on), Security says so
and offers to pair this phone or turn proximity unlock off. Volt never sends
the off command by itself; the official app does.

Follow-up, needs a hardware test: Volt pairs this phone first and then turns
proximity unlock on. The official app (2.1.9) turns it on first and pairs after
the scooter reconnects. Whether pairing first works on a GT3 Max is not yet
known; Volt keeps its order until a test on that scooter shows which one works.

## Understanding battery readings

Fields include reported charge percentage, voltage, signed current, same-report
derived power, temperature, controller-reported health, reported charge count, lifecycle
counters, rated capacity and other fields where supplied. Ride/device data
includes speed, odometer, trips/history, firmware metadata, serial information
and warning/fault responses.

This UT5 MAX previously supplied 83 of 93 catalogued fields in a stationary
session. That is an observed response, not a guarantee that every field exists,
updates continuously or has a confirmed meaning on every unit. Readings change;
use live values and their ages. Unknown units/enum meanings remain explicitly
raw, including extreme-temperature charge exposure.

Reported health and health-adjusted capacity follow the controller's report/
calculation. A 100% health value does not measure actual usable energy or
guarantee advertised range. Lifetime throughput is not current-ride consumption.
Observed voltage change alone does not establish sag, cell balance or a fault.
This decoded protocol has no confirmed cell-voltage array or motor/controller
temperature. Raw range readings come from the scooter's selected estimate mode.

New ride recordings use positive current as battery draw; older journals keep
their original direction interpretation. The obsolete direction picker is gone.
Unconfirmed old intervals remain absolute throughput, not net consumption.
Returned/input energy may include wall charging; it is not necessarily regen.

**Battery & charging → Range estimate → Scooter's estimate** enables drive-mode following,
which selects a supported firmware range estimator when fresh reports confirm
the scooter is stationary. Eco falls back to D-mode where firmware lacks an Eco
estimator. Unconfirmed attempts are bounded across reconnects.

The optional **Volt's estimate (learned)** uses that scooter's completed rides
for range in Scooter overview, Your scooter and Battery overview. Other reading
widgets, Data, charts and exports retain the firmware prediction. Both
sources are estimates, not measured capacity or automatic Boost detection.
See [range learned from your rides](user-guide.md#range-learned-from-your-rides)
for the evidence threshold, fallback and limitations.

## Recording integrity

1. Connect, open Ride and start a recording with a useful label.
2. Add notes for mode, route, load or conditions.
3. Recording runs in the visible connected-device service; it does not depend
   on the screen layout remaining visible. It is designed to continue while
   folded, rotated, outside the app or with the screen off. The connection
   notification provides Stop. Active ride/charge work uses immediate foreground
   notification and a renewed bounded CPU wake lock. Ride > Recording settings >
   Battery use opens Android's battery setting for Volt. Keep-screen-awake
   is optional. Real manufacturer battery policy remains a testing limit.
4. Stop to save the session. New sessions preserve previous sessions. With
   [Auto-save rides](#auto-save-rides) on, the saved ride is then copied to your
   folder; a failed copy never changes the saved ride.
5. Open details for coverage, moving/stationary throughput, voltage/temperature
   ranges, speed, power, charts and export. Choose two rides to compare.
   Deleting a saved recording asks for confirmation.

Available snapshots are recorded once per second privately. Electrical power
needs paired voltage/current from the same report, at most three seconds old.
Integration needs adjacent valid samples no more than three seconds apart.
Missing readings, disconnections and restarts do not become invented zeros or
energy. Gap exposure remains visible. Moving/stationary energy is separated
only where speed was measured.

Odometer distance is separate from speed-integrated distance. Energy per
distance requires at least 0.2 km of positive odometer change and 80% electrical
coverage. Results retain coverage; incomplete observations are not a battery
capacity test. Odometer reversal makes distance/efficiency unavailable.
Confirmed-direction and unconfirmed periods remain distinguished.

Data is appended in committed frames. On next app start an unfinished recording
can recover from process interruption or a partial final write; the interruption
is excluded from energy integration. Android Force stop prevents automatic
restart until you open the app again. A storage failure visibly needs attention:
free space and retry Stop to save the session. Recording cannot collect scooter
data while it sleeps or is outside Bluetooth range.

Basemap tiles are separate from GPS, the local route and recording. They start
off when no preference is saved; existing explicit choices remain. Use Basemap
below either map view or in Ride > Recording settings > Map settings. The first new enable
explains provider access to your IP address and viewed area, with Enable basemap/Cancel
choices. The switch and acknowledgement are remembered across views and included
in a full app backup. Recording does not enable or request map tiles.

The Speed route overlay is drawn locally from saved fixes. Per ride it uses
scooter speed matched to each fix (same GPS epoch, reading at most 3 s old) when
that covers at least half of the drawn fixes or as many as GPS speed does;
otherwise GPS speed. It never mixes sources within a ride. Points without the
chosen source are no data (dashed gray), not zero. The scale is km/h internally:
0 to the 95th percentile of moving (non-zero) points (capped at the upper
quartile plus three interquartile ranges when the quartiles differ), rounded up to 5 km/h with a 10 km/h minimum; higher values use the top
color. Units change labels only. Segments are not joined across gaps.

## Ride exports and journal format

Ride details' **Export ride data** sheet saves one file through Android's file picker,
where you choose the destination and name, or several at once into one folder you pick
through Android's folder picker (no access is kept afterwards). Auto-save
rides (below) writes to one folder you chose once through Android's folder picker.
Volt does not upload them. A cloud-backed document provider controls any subsequent
sync.
See [Privacy](../PRIVACY.md#exports-are-different) before sharing an export.

The long-form scooter sensor CSV includes schema version, UTC date,
wall/monotonic timestamps, frame ID, sensor key, numeric/text value, unit, source
command, sensor time/age, current-direction interpretation and recording events.
`BEGIN` / `SENSOR` / `COMMIT` preserve sample boundaries; only committed frames
are accepted during replay. `GAP` / `HEARTBEAT` / `RECOVER` describe missing
exposure and process recovery without inventing samples. A `START` row's details
column holds `time_zone=<id>`, the phone's time zone when the ride began, so exports
can show local clock times; rides recorded by older versions leave it empty. A `STOP` row's details
column is empty when the rider stopped, `AUTO_PARKED_DISCONNECT` when Volt
ended the ride after a parked loss, or `AUTO_QUIET_DISCONNECT;last=<monotonic ms
of the last real reading, -1 none>;code=<native disconnect code, -1
unknown>` (plus `;phone_bt=off` when the phone's Bluetooth was off) when Volt
ended it after the scooter went quiet, or `automatic_no_motion` when the
connected scooter showed no motion for 10 minutes; older readers ignore it, or
read the last two as a rider's stop. The STOP row keeps the real time it was written; the
shown end (`shownEndWallMs`, `shownElapsedMs` in analysis JSON, `stopReason`
`automatic_quiet_disconnect`) is the last real reading, or the last motion for
`automatic_no_motion`.

`FAST` rows (Volt 2.0.9) hold the faster live readings riding mode shows, on a scooter
already showing them: speed (`speed_kmh`, source command `113`) and battery voltage and
current (`voltage_v` and `current_a`, `114`, two rows with the same clocks). Each one is
written only after the scooter's next regular update agreed with it. They come right
after a frame's `COMMIT` (written just after the frame, so a write cut short by full
storage loses only `FAST` rows, never a frame), with the same 15 columns: `monotonic_ms` and
`sensor_updated_monotonic_ms` are when the answer arrived, `frame` is the frame they
follow, and `details` is `asked=<monotonic ms>`, when Volt asked. A reader counts one only
when nothing but `FAST` rows came since that frame's `COMMIT`, it arrived no later than
the frame and at most 5 seconds before it (and not before the first frame after a gap),
and its value is in range; anything else is ignored on its own and never drops a frame.
Journal repair (after a crash, or before a rename) agrees: a `FAST` row inside a frame
(never written by Volt) is dropped and the frame kept.
They raise a ride's maximum speed, peak power and maximum current; energy, distance,
averages and coverage stay on the once-a-second frames. The expanded ride graph draws
them in Wheel speed, Power and Voltage. Older Volt versions and the iPhone app skip them
as an unknown event, so they read the same ride at the once-a-second detail.

Analysis JSON contains
unit-explicit quantities, coverage and session metadata. `null` means
insufficient evidence, not zero.

| Export ride data checkbox | File | Type |
|---|---|---|
| Everything in one JSON | `ride-<yyyy-MM-dd>_<HH-mm>-<first 8 of id>-everything.json` | `application/json`: every recording below in one file ([format](ride-export-everything.md)) |
| Sensor CSV | `ride-<yyyy-MM-dd>_<HH-mm>-<first 8 of id>-sensors.csv` | `text/csv`, the scooter journal as recorded |
| Analysis JSON | `ride-<yyyy-MM-dd>_<HH-mm>-<first 8 of id>-analysis.json` | `application/json` |
| Route CSV | `ride-<yyyy-MM-dd>_<HH-mm>-<first 8 of id>-route.csv` | `text/csv` |
| GPX | `ride-<yyyy-MM-dd>_<HH-mm>-<first 8 of id>.gpx` | `application/gpx+xml` |
| Phone raw CSV | `ride-<yyyy-MM-dd>_<HH-mm>-<first 8 of id>-phone.csv` | `text/csv`, the phone journal as recorded |
| Motion raw CSV | `ride-<yyyy-MM-dd>_<HH-mm>-<first 8 of id>-motion.csv` | `text/csv`, the motion file as recorded |
| Scooter and phone JSON | `ride-<yyyy-MM-dd>_<HH-mm>-<first 8 of id>-combined.json` | `application/json`: `{"scooter":<analysis JSON>,"phone":<route JSON>}` |

The date and 24-hour time are the ride's start, from the ride's analysis, in the phone's time zone at export. They use
ASCII digits and the Gregorian calendar in every language, for example
`ride-2026-11-09_14-32-c5ba30b9-everything.json`, and every format of a ride shares that stem. With no usable start time
the file is named `ride-<first 8 of id>` plus the same ending.

Each file but Everything is byte for byte what the separate Export CSV, Export JSON and Export phone
data buttons saved before (`RideExportFiles`, `RideExportFilesTest`). The remembered
choice is `ride_export_choice`.

[Everything (JSON)](ride-export-everything.md) (`RideExportEverything`) is one file with
all of these recordings on their own clocks. It is listed first and is the default.

Phone and motion journals are separate from the scooter journal. Combined JSON
can include precise route coordinates; GPX contains time and position. Inline
charts keep a lightweight selection of real samples, while fullscreen ride
charts load the complete committed source. Viewport drawing retains peaks and
gaps efficiently. Raw journals remain available for export.


### Auto-save rides

**Ride → Recording settings → Ride auto-save** has one switch, **Auto-save rides** (off by
default; `ride_auto_export_json`), that saves each ride you end into one folder, and a
**Folder** row. Each ride gets one file:

| File | Contents |
|---|---|
| `ride-<yyyy-MM-dd>_<HH-mm>-<first 8 of id>-everything.json` | Byte for byte Export ride data → Everything in one JSON ([format](ride-export-everything.md)), made by the same code: the ride's analysis, frames, readings and events, and when the ride has them its phone journal, motion samples and route, plus the clock anchors. A ride with no phone recording gets `"phone":null` |

- **Folder.** Turning the switch on opens Android's folder picker; a cancelled pick
  leaves it off. Volt keeps a read and write grant for that folder only and asks for
  no storage permission. The **Folder** row shows where files go (`Saving to
  Download/VoltRides`, or **Saving to your chosen folder** when the provider names no
  path); tap it to choose another folder without changing the switch. A new folder is
  used for rides saved from then on; files already saved are not moved. Turning the
  switch off gives the grant back and forgets any rides still waiting; the **Folder**
  row then stays in place, greyed out, with **No folder chosen yet**.
- **Which rides.** Every ride Volt saves when it ends: Stop in Volt or in the
  notification, the automatic end for parked rides, and a ride revived after Volt
  restarted and stopped later. Older rides aren't copied. Copies start once the
  phone journal has finished saving.
- **Names and replacing.** Names come from the ride id only, never its label. The
  file is first written in Volt's cache, then copied as a hidden `.<name>.partial`
  and renamed. An identical file already there is left alone, a different one is
  replaced (the file records Volt's version, so a ride saved again by a newer Volt is
  replaced), and Volt never creates a `name (1)` copy.
- **Failures.** A copy only reads the ride, so a failure never changes it. A ride
  leaves the waiting list once its file is written. Volt tries again after the next
  ride, when it starts and when a folder is chosen again; the switch never turns
  itself off. The **Folder** row shows **Couldn't save the last ride. Choose the
  folder again.** (folder deleted or access lost) or **… Volt will try again.** (a
  write failed). While Volt is in the background, one notification is posted per kind
  of failure, until the kind changes (also while Volt is open) or a copy succeeds. A
  failure that first happens while Volt is open shows only on the row, so the same
  failure on a later ride in the background still posts one. A success is silent.
- **Running.** A copy keeps Volt's service running until it ends, separately from
  the ten-second idle timeout, and backup and restore wait for it. None starts
  during a backup or restore.
- **Backup.** The switch travels with App preferences; the folder, the waiting list
  and the last failure stay on the phone. On a restored phone the **Folder** row
  shows **Choose a folder to start saving**, and rides wait until a folder is chosen.
- **Earlier builds.** Test builds before 1.12.0 had two switches, Auto-save Route CSV
  (`ride_auto_export_route_csv`) and Auto-save ride JSON (`ride_auto_export_json`).
  Either one on, in the settings or in a restored backup, means auto-save is on, with
  the same folder; rides still waiting are saved as Everything files. When Volt
  starts, an old Route CSV switch that is on becomes the switch (`ride_auto_export_json`
  on, `ride_auto_export_route_csv` off, folder and waiting rides kept); setting the
  switch writes the old key off too, and a backup always stores it that way, so a new
  backup carries it off.
  Restored into one of those builds, a new backup turns on its ride JSON switch when
  auto-save was on (that build then saves its own ride JSON files) and leaves both off
  otherwise. Files the old switches saved (`-route.csv`, `-combined.json`,
  `-analysis.json`) are never touched.

## Background connections and foldable phones

Settings offers dark/light/system appearance, text scale and miles/km/both units;
Data > Data & history offers comfortable/dense Stats rows. Settings > Units > Time format follows the
phone by default, or uses an explicit 12-hour/24-hour clock for displayed times.
Stats omits repeated explanatory UI text while retaining interpretation details. App units affect display; Dashboard units is a
separate scooter setting. Kick-start, maximum-speed and Lab cap selectors follow
the app units, including Show both. Fractional mph choices reflect the scooter's
fixed metric speed steps. Stored trips and minimum-distance hints follow the
same preference. Automatic launch connection, idle polling, background
connection and on-screen keep-awake are configurable. Keep idle connection in
background defaults off. With it off and no recording, hiding the app or turning
the screen off starts a 10-second grace period. If the app stays hidden and
no recording is active, the deadline ends the session, cancels reconnects and
removes its connection notification. Failed connections and retries cannot
extend that deadline. Returning to the app cancels it. Only leaving the
foreground starts this grace period: changing the option while already hidden
or stopping a hidden recording creates no new grace. With no recording and no
eligible grace period, the idle session ends. No electronic lock state changes
automatically. With automatic connection enabled, reopening the app can connect
again.

Ride and charge recording are independent of this idle option. Their service
and ongoing Stop notification remain while hidden, with a renewed CPU wake lock.
Ride recording can reconnect, recording Bluetooth loss as gaps. A forgotten ride
ends itself, through the normal Stop path, with a "Ride saved automatically"
notice that names the time of the last reading (the last movement for the
no-motion rule):
- when fresh scooter reports showed it stopped for a few seconds and Bluetooth
  then stays lost for 10 seconds;
- when the scooter goes quiet (switched off or out of range) and stays
  unreachable for 1 minute after its last frame at walking pace or a stop
  (6.4 km/h or less), or 5 minutes after it otherwise (riding speed, no fresh
  speed, or after a process restart);
- when the phone's Bluetooth is switched off and stays off for 5 minutes;
- when the scooter stays connected but shows no motion for 10 minutes: no
  speed above 0, no driving, no odometer or trip going up. Missing speed
  reports count as no motion. A disconnection hands over to the rules above;
  a reconnect within a minute of the last frame keeps the count from before it.

Any authenticated reconnect inside the wait keeps the same ride. An explicit
Disconnect, revoked permissions or a profile change keep recording as before.
Ride > Recording settings > End rides automatically turns this off. Exact rules:
[ride auto-end](validation/ride-auto-stop.md).
Ride > Recording settings > Record rides automatically starts a ride when the
connected scooter moves while Volt is in front (its activity resumed); it
starts one while Volt is in the background only with Start recording in the
background, also off by default. Anything that pauses Volt counts as
background: a window over it, a locked or dark screen, Home or another app.
Known limit: on Android 8 and 9 a Volt in split screen without focus is paused,
so it counts as background too. Android doesn't let Volt turn on location from
the background, so such a ride has no GPS route.

Recording rules (AutoStartPolicy, RideChargeRule, RideStore.kept; owner, Nov 24
2026):

- **Hand stop.** A ride stopped by hand holds Record rides automatically, and
  backing out of riding mode holds Open automatically, until the riding session
  ends: the scooter is seen switched off (ScooterPowerState), the link lost for
  real for 2 minutes (AutoStartPolicy.SESSION_END_MS: down while Volt is on
  screen or Stay connected in background is on), Volt's own background pause
  lasting 30 minutes (OWN_PAUSE_END_MS), or the rider's Disconnect. The holds
  clear at the first look after that with a link up to a scooter that is on.
  Volt's own reconnects are not an end: a shorter background pause and the
  reconnect when Volt comes back, connect retries and timeouts, and any shorter
  drop. Two minutes is longer than any of those (seconds; one connect timeout
  and retry under 20 s) and matches the time after which an automatic charge
  recording counts a charge as over. Through its own pause Volt can't see the
  scooter switch off, and the scooter reports nothing that resets only at
  power-on (its trip distance and time can read 0 minutes after a ride with no
  power cycle), so half an hour stands for a scooter parked and left. After a
  reconnect that followed Volt's own pause, a fresh speed above 10 km/h held
  for 3 s of samples (RIDE_ON_KMH, RIDE_ON_MS) ends both holds too: a
  switch-off and on during the pause (a coffee stop) is otherwise unseen. A
  scooter walked in goes 3 to 6 km/h, and 3 s above 10 km/h is at least 8 m
  ridden. Each hold has its own release: a hand stop made after the reconnect
  keeps the recording hold through a ride-off, and a back-out made then keeps
  riding mode's; neither touches the other's. With no own pause at all (Volt on
  screen throughout), riding on after a hand stop stays held. The holds
  live for the process, so a service that stopped while Volt was out of sight
  keeps them; a new service's Disconnect count is a new baseline, not a
  Disconnect. A failed automatic start and riding mode's automatic open still
  hold only until the next connection.
- **A charge ends the ride.** A fresh charging reading from the selected scooter
  (ChargeAutoRecordPolicy.liveCharging, at most 5 s old) ends a recording ride
  at once, unless a fresh speed reading is above 4.8 km/h. It is saved with the
  end `automatic_charging` (older builds read it as a rider's stop) and sets no
  hold, so Record charges automatically and the live charging card follow once
  the ride's files are saved; the link is held for up to a minute meanwhile
  (out of sight with Stay connected off too). Only a reading taken after the
  ride started counts. A ride the rider started by hand while the scooter
  already charged is exempt until a fresh not-charging reading or a fresh speed
  above 4.8 km/h (with no fresh reading at its start, the first one decides);
  its journal keeps the standing as a CHARGE row, so a recovered ride keeps it
  (older builds skip the row); a fresh speed above 4.8 km/h before any fresh
  reading decides it isn't exempt. A charge-ended stop that fails (storage
  full) is tried once per ride: its toast asks the rider to free space and
  Retry save, and the rider's Stop is that retry. The 30-second wait belongs to the scooter that
  charged, and is saved (ride_charge_wait, this phone only; the boot count
  and the last charging reading's elapsed time: exact when saved as the wait
  begins, by the first reading that isn't charging; saved at once when
  charging starts again, then at most every 5 s mid-charge, and then restored as 5 s later, the latest a charging reading
  could have come before a process death), so a service restarted inside it
  still waits. Record rides automatically starts nothing while
  charging or within 30 seconds of the last charging reading (so an unplug
  and replug starts nothing), unless ridden off above 4.8 km/h. The reverse
  rule is unchanged: a ride started by hand ends an automatic charge recording. They can't loop: that
  ride is exempt, an automatic ride never starts while charging, and the charge's
  end of a ride holds nothing.
- **Short rides aren't kept** (RideStore.kept). When a ride ends, by any end,
  it is deleted with its phone GPS and motion files only on positive evidence
  that it is under 20 s or 0.01 mi (16.09 m); otherwise it is kept.
  - Covered (RideStore.covered): the speed integrator itself measured the
    whole ride, from its start to its end, with no interval it skipped. It
    integrates only between two samples that both hold a speed no older than
    3 s (MAX_SENSOR_AGE_MS), so a gap it skips is a gap in coverage; the UT5
    MAX pushes its speed about once a second, parked too. Odometer readings
    never count (a flat one proves nothing at a tenth of a km), nor do battery,
    voltage, current, temperature or charging values; a ride with no speed
    reading isn't covered. The window starts with a speed reading within 3 s
    of the start, and ends at the last speed reading (0 included) before the
    end cause's wait began: for the rider's stop and a charge that is the stop
    itself, so the reading must still be fresh then (timed when it was
    measured, not when the sample that carried it was taken); for the no-motion end and
    the switch-off it is the last one at or before the last movement (the last
    of all with none), so the verdict's wait and its battery polls are no gap.
    A link gap anywhere after the first speed reading, after the last movement
    too, leaves the ride uncovered, since a gap can hide motion. It counts from
    its GAP row (a process restart or a clock jump too), whether or not a speed
    reading came after the reconnect; the end cause's own final drop (the
    switch-off the verdict judges) isn't one, and any other gap still open at
    the stop is. An interval the integrator skipped (a push or a tick more than
    3 s late) counts only inside the window: up to the last movement for the
    no-motion end and the switch-off, and none at all with no movement, since
    a late push in the verdict's wait hides nothing.
    A went-quiet end and the parked end (a link loss plus its grace) prove the
    link went, not that the scooter stopped: they are never covered.
  - A covered ride is deleted when its shown duration is under 20 s, whatever
    the phone's track says, or when both its measured distance and the phone's
    track are under 16 m. Measured is the larger of the odometer's (two or
    more readings; tenths of a km, whole km on older models) and the
    speed-integrated one, with the window's two end intervals (the start to
    the first speed reading, and the last to a rider's stop or a charge) held
    at those readings' speeds.
  - A ride that isn't covered is kept when the phone's track is 16 m or more,
    and otherwise deleted only when the whole recording, start to stop, is
    under 20 s.
  - The phone's track is its saved journal, read at the stop after the
    recorder flushes its last second, with the track's own rule
    (PhoneRideStore.load: moving steps, speeds no less sure than 1.5 m/s), so a
    ride recovered after a restart counts its whole track. If neither of the
    two flush waits runs in time, the track is unknown and can't delete the
    ride: it is treated as 16 m or more.
  - A discarded ride isn't deleted at once: its journal and phone files move
    to a holding folder in the app's no-backup storage (RideHold; outside
    Rides, every backup, the app data export and Android's backup), byte for
    byte, for 24 hours, purged at service start and after each stop. Android
    never clears that folder; before 2.0.7 it was in the cache, which Android
    may clear when storage runs out, and the service's first start after the
    update moves any rides held there, with their hold times (RideHold.migrate;
    a move cut short finishes at the next start). Volt says Ride not saved, too short once
    with Undo: on screen a bar (ShortRideUndoBar, about 8 s, longer where
    Android's accessibility timeout asks), out of sight a silent notice on the
    Rides and charging channel (the connection channel where that one is off)
    that times out after 10 minutes. Undo moves the files back and saves the
    ride as a kept one; a newer discard replaces the message, and every held
    ride stays restorable for its day.
  - Phone files still to delete are noted (ride_discard_pending, this phone
    only) before the journal is deleted, and finished at the next service
    start after a process death; only a ride whose journal is gone loses them.
    If the note can't be saved, the ride is kept. A deleted ride leaves no journal, no
  saved summary, no auto-save copy and no Ride saved automatically notice, and
  the last saved ride stays the one Home and riding mode show. Rides saved before
  this rule are not touched.

An explicitly
started charge capture retries a temporary loss for up to five minutes, resuming
the same journal only after the same scooter authenticates and provides fresh
charging readings. Missing intervals stay marked as gaps and are excluded from
learned curves. Stop, explicit Disconnect, profile changes, disabled Bluetooth,
revoked permissions, fatal connection failures and recording limits end recovery.
A process restart does not silently resume a charge capture. Android 14+ may allow dismissing an ongoing notification
while unlocked. Force stop, real signal loss and vendor battery policy remain
limits; no service can collect scooter readings without a connection.

### Automatic charge recordings

**Record charges automatically** (Battery & charging → Charge history
& recordings, off by default; ChargeAutoRecordPolicy) starts a charge recording
without asking whenever Volt is connected to the selected scooter, on screen or
not, and a fresh reading says it is charging, if Start charge recording would be
allowed then (never in simulation). It never connects, keeps a connection or
turns on any other setting, and it sends nothing of its own: Volt must already be
connected when charging starts, and notifications must be allowed. Out of sight,
something else must be keeping the connection then (Stay connected in background,
say), and the battery read Volt makes with every 15-second status check there
shows the charge within about 15 seconds. Once a recording runs, it keeps its
connection out of sight as any charge recording does, whatever Stay connected in
background says, and lets it go when it ends. Connecting to a scooter that is
already charging starts then; the recording is partial.

- **Live readings only.** Being connected decides nothing by itself. A start
  (or joining mid-charge) needs a "charging" reading at most 5 seconds old and
  then everything Start charge recording needs (a status at most 7 seconds old
  and fresh level, voltage and current); a hold clears only on a "not charging"
  reading at most 5 seconds old; moving off counts only on a speed reading at most
  3 seconds old; the two-minute end counts from a fresh "not charging" reading
  to a later one; and keep or discard is judged on the saved samples, which are
  fresh readings. A reading from before a gap or a phone sleep never starts,
  ends, clears or discards anything.

- **Label.** The charger chosen in Estimates & charger; otherwise Volt's
  detection for this charge; otherwise a best guess: the charger with more
  qualified recordings for this scooter, or the stock charger on a tie or with
  none. Under Automatic, detection includes the learned match: on any model,
  when the charger detection has nothing, the charger whose saved recordings'
  power at this battery level matches the live power (Auto's choice for
  estimates); it never replaces the charger setting, and a charge far off your
  only recorded charger gets no label from it (choosing that charger during the
  recording, recording it with Record this charge, or Home's Record this charger
  tip, which only acts when you tap it, teaches its curve). On a model without charger detection (every model but the UT5
  MAX), under Automatic, the first automatic recording with nothing to match
  (no recording of either charger teaches a curve yet) is the scooter's
  **stock baseline**: a stock guess, shown as a guess everywhere, that still
  teaches the stock curve, so the next charges can match it (a first charge on a
  high-speed charger is then filed as stock). A detected label follows detection when it settles on the other
  charger; a guess becomes detected as soon as detection settles, on either
  charger, so a recording stays a guess only when detection never settled; a
  chosen one never changes. Only a chosen or detected label is
  the charger in effect: a guess labels the file and nothing else, so estimates,
  Charge done by and the charging view keep waiting for your choice or for
  detection, and a recording that ends with a guessed label is kept in the list
  (marked as a guess) but teaches no charger curve, unless it is the stock
  baseline. Its gauge readings still count
  toward the battery capacity estimate, which does not depend on the charger.
- **Choosing during one.** The charger choice stays open during an automatic
  recording whose label you did not choose (a guess or a detected label): your
  choice is saved as usual and relabels the recording as chosen, so it is the
  charger in effect at once and detection no longer changes it. It is locked, as
  before, during a recording you started yourself and during an automatic one
  that already has your chosen charger. If Volt is closed between rewriting the
  file's charger and renaming it, the recording keeps its old guess or detected
  name with your charger inside; a guess then teaches nothing.
- **Waits.** It never starts during a guided setting test, while an unfinished
  one may still have a setting to write back (anything but already back to its
  original value; dismissing the test ends the wait), or during a compatibility check (a running recording
  would block or cut those short). It starts by itself once they are over, if the
  scooter is still charging.
- **End.** Every rule that ends a recording today, and also: at once when a live
  speed reading (at most 3 seconds old) is above 4.8 km/h (about 3 mph), so
  Record rides automatically can start the ride in the same moment; and two
  minutes after charging stops instead of 30, unless Volt's own charging
  schedule is holding the current off. Riding away out of sight with Stay
  connected in background off, the ride's automatic start gets its turn before
  the connection is let go. Starting a ride by hand ends an automatic
  recording instead of being refused, when the ride can start then (connected and
  ready, no ride or phone save running). Manual recordings end as before, and a
  ride by hand still waits for one.
- **Kept.** An automatic recording under 10 minutes or 5 percentage points is
  deleted when it ends, including one recovered after a process restart. Room
  (2.0.1, owner: "auto and manual recordings could be classed the same in that
  way. rotate away."): automatic and manual recordings rotate alike, so an
  automatic recording always starts. Once a recording of either kind is kept, the
  oldest go to stay within the store's count and budget (below): nothing saved is
  deleted for one that is discarded, and a process end between saving it and
  making room is finished at the next start. The recording just saved is never the
  one removed, and a file Volt cannot read goes before any readable one. A stop
  that a process end cut short after writing its end is recovered with that one
  end. Before 2.0.1 the limit was 20, a kept automatic recording replaced only the
  oldest automatic one, and with 20 manual recordings it did not start.
- **Storage (2.0.1).** Up to 1,000 saved recordings and about 150 MB on disk,
  measured on the compressed files, shared by every scooter. A running recording
  is a plain journal; once saved, the analysis worker rewrites it
  gzip-compressed under the same name (older and restored files too), keeping its
  modification time, with its summary in the gzip header so the list, rotation and
  learning read no whole journal. Over the count or the budget, unusable ones go
  first (unreadable, too short or broken to teach a curve, a guessed label), then
  the oldest of the scooter and charger with the most, so about two per scooter
  and charger stay. The learner reads the newest 20 that qualify per scooter and
  charger. Backups and exports carry the plain journal.
- **Hold.** Stopping a recording by hand (Stop on the page or in the
  notification, or a ride started by hand) holds that scooter until a fresh
  reading says it stopped charging while Volt is not holding the current off
  itself (a charging schedule, Charge done by or a schedule test pausing the
  charge is not an unplug), across reconnects and restarts: an automatic
  recording always, and one you started yourself while the switch is on, so Volt
  never starts recording the charge you just stopped recording. A recording that
  ended by itself sets no hold.

An automatic recording's file name records that Volt started it and how its label
was chosen (see the [storage inventory](app-storage-inventory.md)); older Volt
reads it as an ordinary recording. **Export charge recordings** and **Email to
Volt** add `started_automatically` (true or false) and `label_source`
(`setting`, `detected`, `chosen`, `guess`, or null for a manual recording) to each
charge, and `label_audit` from 2.0.1 (null for manual and older recordings):
`charger_setting_at_start` (`automatic`, `STOCK` or `HIGH_SPEED`),
`detected_charger` (the family charger detection last settled on, or null; it is
detection's alone, never a learned match) and, only when true, `stock_baseline`.
What the combinations mean:

- `setting`: the charger setting's label, kept because detection never settled.
- `detected` with a `detected_charger`: charger detection settled on it (it
  outranks the setting).
- `detected` with `detected_charger` null: under Automatic, its power matched
  that charger's saved recordings (the learned match).
- `guess` with `stock_baseline: true`: the scooter's stock baseline (above); it
  teaches the stock curve.
- `guess` without it: a guess; it teaches nothing.
- `chosen`: you chose the charger during the recording (on recordings from
  before 2.0.1, also the setting at its start).

`qualified_for_learning` says whether the recording teaches its charger's curve:
false for a plain guess, and for any recording too short or sparse to learn
from. An older Volt reads the baseline as a plain guess. `charger` is always
the final label, the one learning uses.

The interface adapts to compact/expanded windows. Folding a foldable halfway
(book or tabletop posture) leaves the screen exactly as it is: a crease never
reloads or re-splits a page. Only a physical hinge that hides part of the screen
keeps controls away from it. Bluetooth/recording belong to the service rather
than the layout.
