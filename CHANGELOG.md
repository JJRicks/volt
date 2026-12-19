# Changelog

## 2.0.10 — 2026-12-19

Volt 2.0.10 adds a link to Volt's privacy policy in Settings and stops a stray tap from keeping a ride too short to save. It's also the first version of Volt on Google Play, starting with a closed test. The Play version leaves out a few things Play's rules don't allow.

- **Privacy policy in Settings.** **Settings › About & permissions** now has a **Privacy policy** row under **Your data**, after **Online map**. It opens Volt's privacy policy, volt.jjricks.com/privacy, in your browser. Searching Settings for it finds it too.
- **A stray tap doesn't keep a short ride.** When a ride ends too short to keep, the **Ride not saved, too short** bar can slide in where your finger is still tapping. Its **Undo** now ignores taps for the first half second, so a tap meant for something else, such as **Lock**, doesn't bring the ride back. After that, **Undo** works as before, and **Ride kept** confirms it. With TalkBack or Switch Access, **Undo** works at once.
- **Volt on Google Play.** Volt is coming to Google Play, with a closed test first before it's open to everyone. The Play version is built from the same code as the APK on GitHub and has the same version number, with the differences below.
- **Drawings instead of product photos (Play).** The Play version pictures scooters with Volt's own drawings instead of NAVEE's product photos.
- **No Shizuku capture or computer helper (Play).** Setup on the Play version doesn't offer **Use Shizuku on this phone** or **Capture it from the NAVEE app**. Every other way in stays: a key or backup you already have, typing a 12-character owner key, an owner setup file, **Use Chrome and a USB cable**, **Use your NAVEE account number**, and a new owner key for a scooter with no owner.
- **Updates through Play (Play).** On the Play version, **Check for updates** opens Volt's page in the Play Store, and there's no automatic update check.
- **The APK on GitHub keeps what Play leaves out:** the product photos, every way in during setup, and its own update check, by hand or once a day.
- **Languages:** all new text in this release is translated in all ten beta languages, with no English fallback, and two French and one Italian label read better. The What's new notes themselves stay in English.

### Upgrading

- Nothing needs doing to update, and scooters you've already set up keep working as before.

## 2.0.9 — 2026-12-10

Volt 2.0.9 puts the faster live readings into your ride recordings, so a ride's speed and power graphs are more accurate. Riding mode can ignore the phone's volume buttons when a phone mount presses one, with an on-screen volume slider instead. A lock switch now says **Updating…** until the scooter confirms a change, and restoring a backup shows a progress bar that says what it's doing, and finishes sooner.

- **Faster readings in ride recordings.** Ride recordings now keep the faster speed and power readings between the scooter's own once-a-second updates, so a ride's graphs and its Max speed and peak power are more accurate. Pre-verified models (the UT5 Ultra X family) record them from the start; other models record each reading, speed or power, once Volt's check in riding mode has confirmed it. Volt records only answers that agree with the scooter's own updates. They keep coming while a ride records with riding mode closed or the screen off. A ride's expanded graph draws them in Power, Wheel speed and Voltage. Rides recorded before the update are unchanged.
- **Ignore the volume buttons in riding mode.** Some phone mounts press a volume button by accident, which can turn music up very loud. Riding mode's settings now offer **Volume buttons: Normal / Ignored**. With **Ignored**, the buttons don't change the volume while riding mode is open, and riding mode shows a volume slider instead. If riding mode sees a volume button held down, it asks once, while you're stopped: **Is your phone mount pressing a volume button?** **Ignore volume buttons** turns the setting on and puts the volume back where it was.
- **The lock says Updating… until the scooter confirms.** While a lock or unlock waits, for a full stop or for the scooter's answer, the lock switch shows **Updating…** in the current state's colours instead of the state you asked for. It shows **Locked** or **Unlocked** only once the scooter confirms. If the change is refused or times out, the switch goes straight back to the scooter's state. This covers riding mode's lock, the lock bars on Home and Clean Home, and the Widgets lock card.
- **Restore progress, and faster restores.** Opening a backup, comparing it with this phone and restoring it each show a progress bar, the step in words and how far it has got, for example **Rides** with **42 of 156** under it, or **Unpacking** with **120 MB of 650 MB**. Restoring a large backup is also faster, most of all when it's a merge.
- **Languages:** all new and changed text in this release is translated in all ten beta languages, with no English fallback. The What's new notes themselves stay in English.

### Rides and recording

- **Which readings are kept.** A faster reading is written only after the scooter's next own update agrees with it, at most five a second of each kind. If the faster readings stop or stop matching on a connection, the recording stops keeping them until the next connection; what's already recorded stays. Pre-verified models (the UT5 Ultra X family) record them from the start; on other models, speed and power are checked separately in riding mode, and each is recorded once its own check has confirmed it.
- **Experimental controls.** The note under **Faster live readings** now reads: **Riding mode asks the scooter for live readings between its own updates. Ride recordings use them too, once Volt has confirmed them on your scooter. Uses a little more Bluetooth.**
- **Ride exports** keep their format: a ride's faster readings appear among its scooter events.

### Riding mode

- **The volume slider.** It sits above the brightness slider, or beside it when the screen is wide enough, such as the unfolded Fold or a phone held sideways. Its label shortens to **Vol.**, then a speaker icon, on narrow screens. The brightness slider now starts with a sun icon. A phone whose volume is fixed gets no slider.
- **What Ignored covers.** Only volume up and volume down, only while riding mode is open with the screen on, including riding mode's own sheets and the tune menu's dialogs. Any volume up or down key is ignored, a wired headset's included; mute and media buttons work as usual, and the setting is kept in backups.
- **The question.** It opens only while you're stopped or barely moving (under about 4 mph, 6 km/h), and closes once you ride off past that. Until you answer, the buttons keep working as usual. **Not now** doesn't ask again until riding mode next opens.

### Controls and Home

- **The lock while it waits.** The knob moves to the side you asked for, and the spinner shows after a second, as before. What's sent to the scooter, and when, is unchanged. Where **Updating…** doesn't fit a narrow lock bar, the current state's padlock shows instead.
- **TalkBack and the lock.** While a lock change waits, TalkBack says **Updating…** as the switch's state on Android 11 and later. On every version, before the change goes out, its hint offers to take it back, for example **Electronic lock, locked. Double-tap to cancel unlocking**; once it has gone out, it says **Electronic lock, locked. Waiting for the scooter to unlock**.
- **Energy recovery tries.** When the scooter takes an energy recovery try in **Experimental controls**, **Worked here** now has a note under it: **Your scooter accepted the setting, but some models may not change how they ride.**

### Back up & restore

- **Less free space for a merge.** Reviewing a merge no longer needs the backup's rides' space twice, and reopening a backup whose rides are already on this phone adds nothing to your rides.
- **A ride whose start comes late in its file** is no longer called unreadable by the review after opening the file had accepted it.
- **The bar keeps moving** while an older backup or a rides-only file unpacks, and **Saving** stays short of full until the restore has finished.

### Upgrading

- Nothing needs doing to update, and scooters you've already set up keep working as before.

## 2.0.8 — 2026-12-09

Volt 2.0.8 makes setup ask what you have before it shows the ways in, keeps every saved scooter when part of that list can't be read, checks a backup after saving it, and lists the scooter's warning codes in a ride's details. Riding mode's speed and power keep up better with faster live readings, on by default where Volt has checked the readings and turned on by each other scooter's own check. It adds energy recovery **Off** as an Experimental try where NAVEE's app offers only Low to High, and a note on EU models that you can dismiss. It also keeps Range at this pace in riding mode while Volt is still learning your scooter, makes the PIN switches one tap, and can show your NAVEE account number. Plus fixes to backups and restores, recordings, controls and Maintenance.

- **Setup asks first.** Setup now asks one question a page: whether you already have a key or a backup, whether you'll keep using the NAVEE app with this scooter, and what you have to hand (a computer with Chrome or Edge, a USB cable). Then it lists the best ways in for you, with the first one chosen, and every other way below them. **Make a new owner key** comes first only when this is your first time and you'll use Volt only.
- **Set up with your NAVEE account number.** If you have a key, setup now offers **Use your NAVEE account number**: type the number shown in My scooters in Volt on another phone, and Volt makes the same key the NAVEE app uses.
- **Saved scooters Volt can't read.** If part of the phone's saved scooter list can't be read, Volt no longer drops the scooters after it, owner keys included. It shows and connects to every scooter it can read and keeps the rest unchanged. **My scooters** explains, and **Set it aside** moves the unreadable part out of the way, still on the phone and in your next backup that includes your scooters. Until then, changes to your scooters last only until Volt closes, and adding, forgetting or releasing a scooter waits.
- **Backups are checked after saving.** Volt now reads a backup file back after saving it, wherever you saved it. Only a file that matches what Volt wrote counts as backed up. If not, Volt says **Volt couldn't check the saved backup. Save it again or somewhere else.**
- **Scooter warning codes after the ride.** Ride details get a **Scooter warning codes** section when the scooter showed a code during the ride, such as code 36: each code, when it showed and for how long (up to 100 times a ride; any more are counted). Rides recorded before the update show theirs too.
- **Energy recovery Off (Experimental).** On models where NAVEE's app offers only Low, Medium and High, **Experimental controls** now offers Off as a try. With it off, your brakes do more of the stopping.
- **Faster live readings.** Riding mode now asks the scooter for its speed and power between its own once-a-second updates, so the big number, Halo's ring and the power bar keep up better. It's on by default on models where Volt has checked the readings (today, the UT5 Ultra X). Other scooters turn it on by themselves once their own read-only check passes: while you ride, Volt compares the faster answers with the scooter's own updates and shows none of them until they agree. It only reads and uses a little more Bluetooth, and recordings and the range estimate are unchanged. You can turn it off with **Faster live readings** in **Experimental controls**.
- **"Limited features on EU models".** On a scooter whose region keeps a control from it (today, Top speed outside the US, China and Russia), the scooter pages now say so, with an **×** to dismiss it. Once dismissed, it stays away for that scooter.
- **Range at this pace while Volt learns.** On a scooter Volt hasn't learned yet, riding mode's Range at this pace no longer quietly turns into the scooter's own range under the same name. It stays, greyed, with a blue **?** beside it. While you're stopped, tap it to see what Volt still needs, for example **Record 2 more rides, using about 13% more battery.**
- **Battery temperature on a ride.** Ride details' **Ride readings** graph can show the battery's temperature during the ride, in °C or °F as your units say. It's off until you choose it.
- **Reading rides… 42 of 135.** When Rides takes more than a moment to load, a line under the placeholder rows counts the rides read so far.
- **Your NAVEE account number.** In **My scooters**, a scooter whose owner key came from NAVEE's app shows its NAVEE account number. It stays hidden until you tap **Show**, then offers **Copy**, and hides again when you leave Volt.
- **One tap for the PIN and proximity unlock.** Turning the handlebar PIN on or off, or turning proximity unlock on, needs a recent reading of the PIN state. Volt now reads it when Security opens, and if a change still needs one, it reads it and finishes the change instead of asking you to tap again.
- **Control names in your language.** **Applying …**, **Reading …** and the confirmation after a change now name the control in Volt's language. They used its English name in every language.
- **No "Limited controls" banner on known models.** **Limited controls on this model** now shows only while Volt can't yet tell which model your scooter is, or when what the scooter says about its model disagrees, still with **Identify**.
- **Languages:** all new and changed text in this release is translated in all ten beta languages, with no English fallback. The What's new notes themselves stay in English.

### Setup

- **The questions.** Answers you've given are outlined when you come back, and a line above the ways sums them up, with **Change** to go back to the first question. Not sure about the NAVEE app counts as keeping it, so Volt suggests the ways that copy its key. On the unfolded Fold, the question pages show the steps beside them. A way your phone can't take, such as Shizuku before Android 11, stays listed, dimmed, and says why.
- **The account number.** Spaces between digit groups are fine. Volt refuses a number with 13 digits or more (that's the NAVEE ID, not the account number) and anything that isn't a whole number. If the scooter refuses the key, nothing changes on it, and **Set up another way** takes you back to the ways. The number becomes the scooter's owner key: Volt keeps it like any owner key and sends it only to your scooter.
- **Correcting a mistyped key.** If you type an owner key in setup, then correct it, Volt now keeps the first key while a scooter may have taken it, instead of deleting the only copy. A typed key also goes to no other scooter until the one it went to first refuses it, and **Set up another way** shows when it's stuck there. A backup now carries which scooter a typed key went to.
- **The connection report** you can send now says which way the scooter was set up, never the key or the account number.

### Rides and recording

- **Warning codes.** A code that flickers off for under a second stays one row. A code still showing when the recording stopped says **to the end**, and a Bluetooth gap ends it at what Volt last saw. Volt doesn't know what each number means, and the section says so. Rides without a code look as before.
- **The live chart on long rides.** On a ride longer than about 20 minutes, the Ride page's live chart broke into separate dots. It now stays a line, breaking only where the recording has a gap, as the saved ride's chart does.
- **Battery temperature.** Past rides get the line too. A missing reading or a gap breaks the line, and a ride without temperatures shows no data. On long rides, the shortened preview no longer loses the line's breaks or its few temperature readings.
- **Retry save finishes the ride.** After a storage-full pause, **Retry save** could leave the ride unfinished, to be recovered at the next launch. It now saves as it should, even when the failed write left half a row behind.
- **A charge recording cut short stays readable.** If Android closed Volt, or storage filled, in the middle of writing a charge recording, the recording could become unreadable. It's now closed off cleanly and kept.
- **Night vision's schedule after a restore.** Sunset and sunrise come from the area of your latest ride again; after a restore they could come from an older one. A broken GPS reading can no longer place them at latitude 0.

### Riding mode

- **The ?.** It shows wherever Range at this pace does, in Focus, Halo and Trace, on chips too. Two rings pulse out of it until your first tap, only while you're stopped or barely rolling, and never with animations turned off. Tapping it while you ride does nothing, and riding off closes the sheet. The sheet counts rides, battery used and distance from your own recordings; only rides from the last 90 days count, and it says so when older ones no longer do. A scooter that never reports its power use keeps Volt's approximate range, and the **?** explains why.
- **Faster live readings.** Only riding mode uses them, and only while it's in front: the big number, Halo's ring and its glide, the power readout and the power bar. Max keeps the highest speed shown and never ticks down between the scooter's updates; if the next update disagrees, Max goes back to it. If the scooter's answers stop or don't match its own updates, riding mode goes back to those until the next connection.
- **The check on other scooters.** It runs only while riding mode is in front with the switch on, and only reads. It judges speed during steady riding at 10 km/h (6 mph) or more, and power under load, and needs answers across a spread of speeds, so it can take a few rides. Its result is kept for each scooter on this phone, not in backups. If a scooter's answers don't match, faster readings stay off for it until the next Volt update, and a checked scooter whose answers stop matching on two connections in a row goes back off. **Connection activity** shows how far the check has got.
- **Slow scooters can pass the check.** A scooter that never reaches 20 km/h (12 mph), such as a model limited to 20 km/h or one ridden in Eco, can now pass it at lower speeds, once Volt has seen its readings follow the speed up and down across at least 4 km/h (2.5 mph) on one ride.
- **The check is stricter about stops.** To pass, a scooter's faster answers have to follow the speed down between two stops, and an answer Volt asked for before the speed climbed higher no longer counts as the speed coming down. So a scooter whose answer is the highest speed since its last stop no longer passes on stop-and-go rides. A scooter ridden stop-and-go with low top speeds may pass on a later ride instead of the first; this never turns faster readings off for one.
- **A waiting Lock sees the faster speed.** A Lock tapped while the wheels still turn waits up to 5 seconds for a full stop; if the scooter is still moving then, the tap is cancelled and the scooter stays unlocked. A faster reading that shows the scooter moving now keeps it waiting, even when the scooter's last update said it had stopped. The tune menu, and the sheet behind Range at this pace's **?**, close on the speed shown, faster readings included, once it passes 4 mph (6.4 km/h).
- **Late answers.** A faster speed answer that arrives late is never shown, and it can no longer hide that the scooter is moving from a Lock waiting for a full stop. If the scooter refuses a faster power reading Volt asked for on its own, only faster power stops; the regular battery readings keep coming.
- **Riding mode polish.** Max keeps its held top speed through a rotation or a fold, Halo's ring and Trace's speed scale grow with the faster speed shown, Avg stays 0 until the scooter's own updates show you moving, and a brief pass over 4 mph between screen updates still closes the tune menu.

### Controls and Home

- **Energy recovery Off.** It's offered only on identified models whose official app has no Off, with the usual Experimental checks: parked, owner, unlocked, not recording. If the scooter keeps its level, the try ends as **No change seen**. A scooter left at Off now reads Off on the ordinary row, which still offers Low, Medium and High.
- **The EU models note.** It shows only once the model and its region are known, and never on US, Chinese or Russian scooters. The dismissal is kept in backups with its scooter.
- **XT5 Max.** **Experimental controls** no longer offers the speed cap, hill descent control, hill start assist or parking assist: its firmware ignored every try. A try of one of them left unfinished by 2.0.7 no longer holds automatic charge recording. Its drive modes are named Walk, Drive and Sport, and Volt stops asking its owners for a compatibility report.
- **Power without a direction.** On a scooter that doesn't say whether current is flowing in or out, such as the GT3 Max, the Battery card's Power is plain instead of tinted as draw or regen.
- **Unset values on Home.** A Home tile or Clean Home circle showing a setting that's at its default, such as an unset charge limit, now shows it the way the Controls page names it, shortened to fit a narrow tile, instead of **—** read out as an unreadable value.
- **The handlebar PIN.** Turning the PIN off when it's already off now says **Handlebar PIN is already off.** A second tap on a switch that's waiting for its reading cancels the change with nothing sent, and a reading that times out says so. A late answer to an earlier reading no longer counts as the answer to a newer one.
- **Unlocked is easier to read** on the lock bar, in both themes.

### Back up & restore

- **Checking the saved file.** The check reads the whole file back from where you saved it, Drive or an SD card included. A read-back that makes no progress for 20 seconds counts as unchecked. Before the save, Volt also checks that the backup restores, and says **Not enough free storage** if there isn't room to check it. Your owner keys count as backed up only after both checks pass.
- **Unreadable saved scooters.** While part of the list can't be read, a merge restore waits, and a backup that includes your scooters saves what Set it aside would. Owner keys in the set-aside part are protected like any other: **Replace everything** asks for a backup holding them first.
- **Replace everything after an Add preview.** Previewing **Add** with a scooter matched, then going back and choosing **Replace everything**, installed the backup's rides and charges under the scooter you'd matched. It now installs them as the backup holds them.
- **A ride saved after the review.** If a ride or charge is saved between the review and your tap, **Replace everything** now stops before changing anything and asks you to review again, so it can't remove a recording it didn't list.
- **Layout files keep riding mode's layout.** Restoring a Widgets layout file no longer clears that scooter's riding-mode layout and power scale.
- **A damaged Widgets layout is kept.** If the stored Widgets Home layout can't be read, for example after a damaged restore, Home shows the default widgets but keeps the stored layout until you change something, instead of overwriting it and carrying the defaults into every later backup.
- **Owner keys in a damaged scooter list.** **Replace everything** now protects an owner key even when this phone's list of saved scooters can't be fully read, and asks you to back up this phone first.
- **Screenshots work** on the Back up & restore screen. It was the only screen in Volt that blocked them.

### Charging and Maintenance

- **Alerts while simulating.** With the developer simulator on, the Battery alerts sheet no longer saves over your real scooter's alert settings, and it and the charging bar's mark agree.
- **Maintenance numbers in comma regions.** With a region that writes decimals with a comma, editing a reminder could save 310.7 mi as 3107 mi. The fields now fill and read numbers the same way. An unchanged distance keeps its exact value, and **Now** resets the date button after you picked an earlier date.

### Upgrading and going back

- Nothing needs doing to update, and scooters you've already set up keep working as before. Ride and charge exports and charge recordings keep 2.0.7's format.
- A backup made by 2.0.8 restores only in 2.0.8 or later: Volt 2.0.7 refuses it and says the backup needs a newer app version.

## 2.0.7 — 2026-12-02

Volt 2.0.7 adds riding totals to the Ride page, puts the manual's numbers and a short how-to on the Maintenance page, keeps the map tiles you've viewed on the phone up to a limit you choose, allows for the slow finish at the top of a charge on scooters other than the UT5 MAX, and can keep a locked scooter on while it charges. Plus fixes to recording, the odometer and riding mode.

- **Riding totals.** The Ride page shows how far you've ridden **Today**, over **3 days**, **This week** and **This month**, above Recent rides, each with its number of rides and riding time.
- **Maintenance numbers.** Rows from your model's manual on the Maintenance page now show the number the manual prints for that job, where it prints one, such as the tire pressure in psi (with bar) or a screw's torque in N·m, and one short line on how to do it, above the page it cites. The UT5 MAX and the S65C don't have them yet.
- **Map storage.** The map tiles you've viewed now stay on the phone, up to a limit you choose in **Map settings** (100 MB, 250 MB or 1 GB), so the maps still show those places offline. The tiles viewed longest ago go first, and **Clear** empties the store.
- **A truer time to full near the top (all but the UT5 MAX).** The time to 100% now allows for the charger's slow finish instead of counting down as if full power lasted to 100%. Before, a GT3 Max at 96% could show 24 minutes for an hour's wait, and the time grew as the current faded.
- **Keep the scooter on while charging.** A locked scooter turns itself off when its lock duration runs out, even on its charger, and Volt's connection and charge recording end with it. A new switch in **Battery & charging**, off to start, sets the lock duration to 24 h while a locked scooter charges and puts yours back when the charge ends.
- **Recording errors in your language.** When storage fills during a ride, the message on the Ride page, in the recording notification and in the pop-up now follows Volt's language, as Clean Home already did. It was always in English.
- **Update notes say when they were cut.** When a release's notes are too long for the update dialog, it now says **Only the first notes fit here.**, and notes cut right after a full stop no longer end in a stray "…".
- **Languages:** all new and changed text in this release is translated in all ten beta languages, with no English fallback. The What's new notes themselves stay in English.

### Rides and recording

- **Riding totals.** Only saved rides count, with the same distance and time the Rides list shows, in your units; the ride being recorded counts once it's saved. A ride counts, whole, on the day it started. **3 days** is today and the two days before, and the week starts on your phone's first day of the week. The tiles turn over at midnight while the page is open. A period whose rides have no measured distance shows **—**, and one where only some do shows the sum as a minimum (**≥**). On a narrow screen or with large text, the labels shorten (**Week**, **Month**) and the tiles go two to a row, then one, instead of being cut.
- **A held short ride stays put.** A short ride held for **Undo** is now kept where Android doesn't clear it when the phone runs low on storage, so **Undo** still brings it back while its bar or notification is up. Rides held before the update move over and keep their time.
- **No "Ride saved" beside a pause.** A ride that ended after a storage-full pause no longer shows **Ride saved** next to **Paused: storage full** on Clean Home.
- **Storage full, in your language.** **Storage full: free space, then Retry save** and **Paused: storage full** now come in Volt's language everywhere they show, and switch with it if you change the language while they're up.

### Charging

- **Estimating after a charger swap (UT5 MAX).** A charger swapped while Volt is in the background no longer ends **Estimating time left** a minute early with a time for the wrong charger. A charger you chose yourself still stands until you change it.
- **The slow finish.** On scooters without their own finish model (all but the UT5 MAX), the last 10% now includes the time the charger spends at full current while the percent holds, and then its fade, so the time keeps counting down while the percent stands still. The GT3 Max on its standard charger uses a finish measured on a real charge; other models and chargers use a cautious general one, which errs long. **Charge done by** plans with the same finish. Once Volt has recorded one of your own complete charges, what it learned from that sets the time, as before.
- **Better learning.** A percent the battery gauge races through just after you plug in no longer teaches Volt a wrong time, so **What Volt has learned** stops saying recordings disagree over it. On models without charger detection, a first automatic charge that was really on the high-speed charger stops shaping the standard charger's times once your own standard charges disagree with it.
- **Keep the scooter on while charging.** It acts only on a locked scooter whose lock duration is under 24 h, once per charge, and only on models whose lock duration Volt has confirmed; it never changes any other setting. A complete charge puts your value back at once. Below that, charging has to stay off for 3 minutes, so a charger's short pause keeps the 24 h. If the connection drops first, the same rule runs once Volt is connected again: your value goes back at once after a complete charge, otherwise once the scooter has read not charging for 3 minutes. If you change the lock duration yourself, in Volt or in NAVEE's app, Volt leaves yours alone, and turning the switch off mid-charge puts it back at once. Home's charging view says so in one line, for example **Lock duration 24 h while charging · back to 6 h after**. The first time a locked charge would outlast your lock duration, Home suggests the switch once. The switch is kept in backups.

### Maintenance

- **The manual's numbers.** Tire pressure is shown as the manual prints it in psi, with Volt's conversion to bar marked ≈; screw torque in N·m. Each how-to line is shortened from the manual's own words. Models whose manual Volt cites show them; the UT5 MAX and the S65C don't have them yet and look as before.

### Maps

- **Map storage.** Tiles live in Volt's own storage, which Android doesn't clear by itself, and never go into backups; the limit does. Lowering the limit trims the store at once. **Clear** asks first, removes only map tiles (your rides and routes stay), and also empties any tiles left in the old cache. Tiles saved before the update move into the store the first time a map opens. If the phone is full, the map still shows the tile and the store frees a little room. Volt still downloads a tile only when a map shows it: there's no "download this area", which the map providers' terms don't allow.
- **Search finds Map storage.** It opens Map settings with the storage rows in view.
- **Map settings** now closes when a notification's tap opens another page, and still stays open through a rotation or a fold.

### Riding mode

- **Chips come back.** In Focus, a chip too wide for its row in any form, such as the GPS chip after one very wide fix in a narrow window, now steps aside instead of being cut off, and comes back once its value fits again.
- **Chips fit better.** On Trace, a chip that widened for a long value no longer shrinks when another chip's value grows. In a short row, chips take their shorter names before one hides, so the Clock stays and only the last chip gives way, and a GPS state keeps its words while a shorter name fits.

### Home and the odometer

- **The locked lock switch in the light theme.** Its thumb is now dark with a white padlock; it was white on the white bar.
- **The Ride clock at the largest text.** At the largest text and display size, Trip, Battery and Range give way so **Open riding mode** stays whole.
- **Odometer fixes.** When the scooter sends a short status report now and then, Home and riding mode no longer show a much smaller lifetime odometer for it, live or after a disconnect, and the reading shown offline carries its own time. A reset of the scooter's odometer around the switch from whole kilometres to tenths is now caught and carried over like any other reset. A backup or restore started while connected keeps the odometer's latest state.

### Upgrading and going back

- Nothing needs doing to update, and scooters you've already set up keep working as before. Ride and charge exports and charge recordings keep 2.0.6's format.
- If you go back to 2.0.6 while **Keep the scooter on while charging** holds a charge at 24 h, set your lock duration back by hand. 2.0.6 doesn't see the stored map tiles and downloads tiles again as its maps show them.
- A backup made by 2.0.7 restores only in 2.0.7 or later: Volt 2.0.6 refuses it and says the backup needs a newer app version.

## 2.0.6 — 2026-11-25

Volt 2.0.6 ends a ride when you plug the scooter in, so the charge recording and the live charging card can take over, stops keeping accidental short rides (with an Undo), shows **Charging slowed** sooner, makes a recording ride a Live Update on Android 16, and adds a Ride clock to Clean Home while a ride records. Plus fixes to the recording rules.

- **A charge ends the ride.** Plugging in the scooter while a ride is recording now ends the ride at once and saves it as usual. **Record charges automatically** and the live charging card then start as they would after any ride. Before, a ride left recording blocked both for the whole charge, with nothing on screen saying why.
- **Short rides aren't kept.** A recording shorter than 20 seconds or 0.01 mi (16 m), however it ended, isn't added to Rides. Volt says **Ride not saved, too short** with **Undo**: in a bar at the foot of the screen for a few seconds while Volt is open, otherwise in a silent notification for 10 minutes. **Undo** there brings the ride back, GPS route and all. The ride itself is kept for a day before it's deleted.
- **Charging slowed, sooner (UT5 MAX).** When the battery holds the charge back, for example right after a ride, the pill says **Charging slowed** about 70 seconds after you plug in when the battery is hot, and after 90 seconds otherwise (it was 2 minutes), on either charger. It goes as soon as full power arrives.
- **No Estimating flash.** Opening Settings or Search during a charge no longer flashes a cut-off **Estimating time** on the time tile while the page slides in.
- **Live Updates for rides (Android 16).** A recording ride's notification is now a Live Update too, like the live charging card: the ride's time counts in the status bar, and the card sits at the top of your notifications and on the lock screen. The charging card's status-bar chip can show the **Finish time** instead of the level.
- **The Ride clock on Clean Home.** While a ride records, unless the charging view is showing (the scooter charges and **Show charging automatically** is on), Clean Home shows the recording's time in large figures, this ride's speed so far, Trip, Battery and Range, and **Open riding mode**.
- **A hand stop stays stopped.** After you stop a ride by hand, **Record rides automatically** no longer starts a new one just because Volt reconnected by itself, for example when it went to the background for a moment.
- **Languages:** all new and changed text in this release is translated in all ten beta languages, with no English fallback. The What's new notes themselves stay in English.

### Riding and recording

- **A charge ends the ride.** The ride ends on the scooter's first fresh charging reading taken after the ride started, whether you started it by hand or it started by itself, and it sets no hold. A charging reading while the scooter reports more than about 3 mph (5 km/h) never ends a ride. With Volt out of sight, Volt keeps the connection for up to a minute after such an end, even with **Stay connected in background** off, so the charge recording can start. If the phone's storage is full at that moment, the ride can't be saved: Volt says so once and the ride keeps recording until you free space and stop it.
- **No automatic rides while charging.** **Record rides automatically** doesn't start a ride while the scooter charges, or within 30 seconds of its last charging reading, unless you ride off faster than about 3 mph. Unplugging and replugging, or a jostle on the charger, no longer starts a stray ride. A ride you start by hand while the scooter is already charging is your choice: it keeps recording until you unplug or ride off, and the next plug-in then ends it.
- **Short rides.** Volt deletes a ride only when it knows it was that short: when the scooter sent its speed from the start to the end, the ride goes if its time is under 20 seconds, or if both the scooter's distance and the phone's GPS route are under 16 m. Otherwise, such as when the connection dropped, it is kept with 16 m of GPS route, and goes only if the whole recording was under 20 seconds. A short ride isn't auto-saved and gets no **Ride saved automatically** notice. Rides you already have are untouched.
- **Undo.** The bar shows for about 8 seconds, above the dock (at the top in riding mode, clear of the controls). The notification is silent and goes away after 10 minutes; opening Volt while it's there shows the bar instead. Undo is offered only for the latest short ride, and only while its bar or notification is there: a newer short ride's message replaces the older one. Held rides are kept in Volt's own storage, not in Rides, backups or exports, and are deleted after 24 hours.
- **The hand-stop hold.** A stop by hand holds **Record rides automatically**, and backing out of riding mode holds **Open automatically**, until the riding session really ends: the scooter is switched off, the connection is lost for 2 minutes while Volt is trying, Volt's own background pause lasts 30 minutes, or you tap **Disconnect** or switch scooters. Volt's own quick reconnects no longer end it. After such a pause, riding off above about 6 mph (10 km/h) for 3 seconds does, so the next real ride still records.

### Notifications and Live Updates

- **A recording ride's Live Update (Android 16 and later).** Where Android allows it, the ride's notification (**Ride recording is active**, with **Stop recording**) is promoted: its chip in the status bar is the ride's running time, counting by itself. Android's **Live updates** setting for Volt turns it off. If you swipe it away, Volt doesn't put it back for the rest of that ride; opening Volt brings it back, and a recording problem always shows.
- **A swiped charging card stays gone (Android 16 and later).** If you swipe the card's Live Update away, it stays gone for the rest of that charge. Volt stays connected and keeps reading the battery; the card comes back once you have opened Volt and left it again, as any charge's card starts when you leave Volt (a charge that starts after you've left doesn't start one, unless **Record charges automatically** starts a recording for it: the card shows during any charge recording). A battery alert, the alarm and the notice after you unplug always show.
- **In the status bar.** The **Live charging** sheet has a new choice under **On the lock screen** (Android 16 and later): **Level** (the default) or **Finish time**, the time the card shows. While the card has no time, such as during **Estimating time left**, the chip shows the level. It's kept in backups.
- **Rides and charging.** The live charging card, a recording ride's notification and the short-ride **Undo** notification now go on a new **Rides and charging** notification channel: Android's normal importance, so they show on the lock screen and above silent notifications, but with no sound, no vibration and no pop-up. Everything else stays on **Scooter connection & recording**. Volt creates the new channel once, turned on; after that it's yours in Android's settings, and turning only it off puts the cards back on **Scooter connection & recording** (with that channel's lock-screen setting), so **Stop recording** and **Disconnect** stay. A short-ride **Undo** notification already showing isn't moved over. With both channels off, there is no card.

### Charging

- **Charging slowed on any charger (UT5 MAX).** Below 1.6 A the battery is holding the charge back whichever charger is plugged in (the stock charger itself gives about 2 A), so the pill now shows even when Volt doesn't know the charger yet. The stock charger's own finish never counts. The current must stay low for 20 seconds without rising, so the high-speed charger's soft start shows nothing. The battery is now called hot from 95 °F (35 °C), not 100 °F (38 °C).
- **Full power clears it at once.** The pill goes on the reading that reaches the charger's normal level; a slow drift back still takes a minute, so it doesn't flicker.
- **No Estimating flash.** The time tile keeps the words it shows while a page opens or slides; a real change of width, such as a fold or a rotation, still picks the words that fit.

### Clean Home

- **The Ride clock.** While a ride records, Clean's top area shows it, unless the scooter is charging with **Show charging automatically** on (the charging view comes first; with it off, the Ride clock shows during a charge too). It shows a red dot and **Recording** with **Started** and the time, the recording's time in large figures (the same time as riding mode's REC pill), **Speed, this ride** drawn from the ride's own readings with the speed now at its end, then **Trip**, **Battery** and **Range (est.)**, and an **Open riding mode** button. A tap elsewhere opens the Ride page. When the connection is lost, the scooter is off or the ride is paused because storage is full (**Paused: storage full**), the top row says so. On a small screen or with large text, the parts give way in order and the words shorten instead of being cut.
- **Show the ride while recording** in **Settings › Home style** turns it off; it's on by default, like Clean's other two moments, and kept in backups.
- **The Ride row's time** on Clean Home now matches riding mode's REC pill to the second.

### Upgrading and going back

- Nothing needs doing to update, and scooters you've already set up keep working as before. Ride and charge exports and charge recordings keep 2.0.5's format. A ride ended by a charge carries a new end code, which older versions read as a stop by hand.
- A backup made by 2.0.6 restores only in 2.0.6 or later: Volt 2.0.5 refuses it and says the backup needs a newer app version.

## 2.0.5 — 2026-11-24

Volt 2.0.5 knows when your scooter is switched off but still answering, waits for a real figure before showing Range at this pace or the time to full, adds a Dark map switch and a Distance line to the ride graph, and keeps your place when you fold or unfold the phone. Plus a good number of fixes.

- **Scooter off.** A switched-off scooter can keep answering Volt for a while without sending any live readings. Volt used to show it as **Connected**, and a tap on a control said **Bring the scooter to a stop first**. Home now says **Scooter off · Turn the scooter on to use it**, and controls say **Turn the scooter on first** without sending anything. The charging settings and **Unlock** still work. A ride being recorded when the scooter is switched off now ends on time (with **End rides automatically** on, the default) and is saved as **Scooter switched off**.
- **Range at this pace waits for your pace.** Riding mode no longer opens with a figure far above the real one. It shows a dash until about half a minute of riding has shown this ride's pace, then the number.
- **Estimating first.** On a UT5 MAX, the first minutes of a charge show **Estimating time left** instead of a guess, for up to three minutes, until the charger's real current shows. On a cold battery the time to full is better too: Volt now measures how fast the battery is warming.
- **Dark map.** A **Dark map** switch beside **Basemap** on the ride maps also sets Home's **Just back** map. Until you flip it, the maps follow the app's theme.
- **Distance on the ride graph.** The ride graph can draw how far the ride has gone, from the scooter's odometer or else the phone's GPS. On a wide screen the graph now shows every axis.
- **Fold and unfold keep your place.** An open ride, its expanded map or graph, a charge recording or a ride comparison stays open when you fold, unfold or turn the phone.
- **Languages:** all new and changed text in this release is translated in all ten beta languages, with no English fallback. The What's new notes themselves stay in English.

### Riding

- **Scooter off, while riding.** Riding mode's status pill says **Scooter off** in orange (**Off** where it doesn't fit), and a recording's red pill alternates its time with **Scooter off**. The ongoing notification and the connection details say it too.
- **A switch-off ends the ride.** If the scooter is switched off during a recording, the ride ends by the usual automatic rules, timed from the scooter's last live reading, even when Volt reconnects to the switched-off scooter in the meantime. It is saved as **Saved automatically · Scooter switched off**, and it ends at its last movement. Afterwards, while Volt is out of sight, it stops trying to reconnect to that scooter by itself; opening Volt or tapping **Connect** brings reconnecting back.
- **Waiting for speed.** Before a UT5 MAX has reported its speed, a refused control says **Waiting for the scooter to report its speed**, not **Bring the scooter to a stop first**.
- **Range at this pace** shows the dash from opening until the estimate has settled (the same moment its number used to stop being marked ≈), and from then on keeps the number for the ride, dimmed during a long stop. Without Volt's energy model it falls back as before.

### Controls

- **A spinner while the scooter confirms.** If the scooter hasn't confirmed a change after one second, the control shows a spinner until it does or the change times out: inside the lock switch's thumb, in a Controls row's switch, on the Maximum speed buttons, on Home's tiles (**Updating…**) and in the charge limit's pill. A fast scooter shows no spinner at all. TalkBack says **Confirming** once.

### Charging

- **Estimating time left at plug-in (UT5 MAX).** The fast charger starts softly for a minute or two, and under **Auto** the charger isn't known for the first seconds, so the first time shown could be hours off. Volt now waits until the charger is known and its real current has started, plus one settling minute, and never more than three minutes. The live card, the Widgets and Charge done by wait too. Charge recordings still save what the estimator computed. On a narrow tile the words shorten to **Estimating**.
- **Better estimates on a cold battery.** When a cold battery slows a UT5 MAX fast charge, the time to full now uses how fast this battery is actually warming, measured after 10 minutes, instead of a fixed rate. It is never more hopeful than before, and Charge done by stays as cautious. Warm charges are unchanged. Recordings from 2.0.5 carry the estimator version `ut5-fast-warming-v12.stitch-v1.temps-v1.ucap-v1.match-v1.iavg-v1`.
- **Time to full on models without a charge limit.** On a GT3 Max and other models with no charge limit, the time tile said **To 100% if uncapped**. It now says **Time to full (est.)**.
- **The range stays with its unit.** Battery & charging's summary no longer wraps "about 38 km left" between the number and the unit.
- **The charge invite.** Backing out of Android's email chooser no longer counts as sending the charge-data email, so the invite on the Battery page stays.

### Maps and charts

- **Dark map.** One switch for the inline ride map, the full-screen map and **Just back**, also in **Map settings**, kept in backups. On a dark map the route is outlined in white, so every colour on it stays visible, and loading tiles don't flash white. Search finds **Dark map** and **Map on Home's last ride**.
- **Distance.** The new line comes last in the graph's choices and is off by default. It is named **GPS distance** when it comes from the phone. Old rides show it too.
- **Every axis on a wide screen.** Each axis is as wide as its marks, so the unfolded Fold shows all five, and a phone three.
- **The expanded ride graph fills its page** down to **Done**.
- **The charge graph's detail line** stays inside its row, wrapping or shortening the estimator's name instead of running off the edge.

### Home and Widgets

- **Edit buttons clear of titles.** In Widgets edit mode, a card's move, options and duplicate buttons sit together at its end where there's room, instead of over the start of its title.
- **Fold and unfold keep your place.** Before, folding or unfolding could drop you back a page or two. Now a ride's details, its expanded map (with its zoom) and graph, Charge history's open recording and graph, Battery & charging's sheets and riding mode's menu stay open. A ride you picked in the wide All rides pane folds back into its details page.
- **Search finds rows by their translated names** on every page, not only on Ride recording: for example **Record charges automatically** typed in Polish or German.
- **Reading tiles** drop their labels instead of growing past their card when a value gets longer.
- **Release not confirmed** shows on every scooter whose release is held in **My scooters**, not only the current one.
- Smaller fixes: the status bar icons stay dark over the light dock sheet; Enter right after Back no longer reaches the control under a closing sheet; quick tab switches no longer leave an old fade running; tabletop Home shows no scroll bar; the two panes keep their split.

### Fixes

- **Restoring a backup** no longer crashes Volt on Android 11 and later, and a backup with an unusual scooter ID no longer crashes Charge history.
- **Write down your owner key.** If Volt took a few seconds to start after **Go to Home**, setup could finish without this popup. Home now shows it, and keeps showing it until you tap **Done**. TalkBack says **Go to Home, starting** while it waits.
- **Find it nearby** no longer lets a wrong saved model ID hide your scooter, reads a short serial reply as unreadable rather than as another scooter, and checks again before acting on a find that had to wait for Bluetooth.
- **Experimental controls** say **Tried before** (**Tried** where it's narrow) for a control whose try has been cleared, instead of **Not tried yet**.
- **Unlock without phone** on the NT3, which has a brake lever at each grip, tells TalkBack which lever: the left one.
- **Diagnostics files** shared from Volt carry their real date; some apps dated them 1969. With **Include diagnostics** ticked, a report now also says which live readings the scooter sent and whether Volt judged it switched off.

### Upgrading and going back

- Nothing needs doing to update, and scooters you've already set up keep working as before. Ride and charge exports and charge recordings keep 2.0.4's format.
- A backup made by 2.0.5 restores only in 2.0.5 or later: Volt 2.0.4 refuses it and says the backup needs a newer app version.

## 2.0.4 — 2026-11-21

Volt 2.0.4 is a small release: setup's **Make a new owner key** now says plainly that it's for a scooter that isn't in the NAVEE app, riding mode's GPS chip shows its words in every language, and a few fixes.

- **Make a new owner key is for a scooter that isn't in the NAVEE app.** A scooter that is still in the NAVEE app already has an owner, and it refuses a key Volt makes. Setup's choice now reads **Not in the NAVEE app · no computer** (it said **New or reset scooter**), and **Continue** on its page waits until you tick **Scooter isn't in the NAVEE app**. If your scooter is in the NAVEE app, the new link **Already in the NAVEE app? Copy its key instead** takes you to the recommended Chrome/USB route.
- **The GPS chip's words fit in every language.** With no reading to show, riding mode's GPS accuracy chip says **Not recording**, **Waiting** or **No fix**. In German, French and Italian some of these were too long for the chip, which showed a bare dash instead. They're shorter now, for example German **Nimmt nicht auf**, French **N'enregistre pas** and Italian **Non registra**, and two Polish ones are shorter too.
- **Languages:** all new and changed text in this release is translated in all ten beta languages, with no English fallback. The What's new notes themselves stay in English.

### Setup

- **The new owner key page.** The first tick reads **Scooter isn't in the NAVEE app**, with **Never added there, or removed from it** under it. Until it's ticked, **Continue** is greyed out and makes nothing; unticking it greys Continue out again. The **Scooter parked and powered on** tick doesn't gate it. Setup still remembers your ticks.
- **Already in the NAVEE app?** The link sits under the note about the NAVEE app and works ticked or not. On a narrow screen it reads **In the NAVEE app? Copy its key**; TalkBack reads the full line. It opens **Before you start** on the Chrome/USB route, and Back from there returns to the setup choices with Chrome/USB selected. **Settings › My scooters › Add a scooter** works the same way.

### Charging

- **Charge done by's measurement is no longer cut short by a scooter change.** While Charge done by measures the charge, which takes up to about 12 minutes, **Use** on another scooter, adding or forgetting one, **Find at a new address** and Home's **Find it nearby** could disconnect the scooter being measured, and the plan then ended without being set. They now wait and say **Wait for Charge done by to finish measuring**, and Home's **Find it nearby** offer stays hidden until the measurement ends. An owner file waiting to be imported applies once it ends.

### Issue reports

- **Diagnostics say how your scooter was set up.** With **Include diagnostics** ticked, a report now says how the selected scooter's owner key reached Volt (made by Volt, typed, captured with Shizuku, or from a helper's file or another setup file), the state of a key Volt made (for example offered and refused), whether you're its owner or a shared user, whether a key, Bluetooth address and serial number are saved, the Model ID it advertises and how many scooters are saved. It never includes the key, the address, the serial or the scooter's name. A scooter set up before 2.0.4 reports its route as unknown, unless Volt made its key.

### Upgrading and going back

- Nothing needs doing to update, and scooters you've already set up keep working as before. Charge recordings and exports keep 2.0.3's format.
- A backup made by 2.0.4 restores only in 2.0.4 or later: Volt 2.0.3 refuses it and says the backup needs a newer app version.

## 2.0.3 — 2026-11-20

Volt 2.0.3 is a small release: the live charging card now says when a charge recording is waiting for the charger, with the battery level, and What Volt has learned shows the scooter's own battery-percent jump instead of calling it missing data.

- **A paused charge recording says so.** While a charge recording waits for a stopped charger, the live charging card's title reads **Charge recording · 72%**, with the battery level, and its text says why, for example **Stock charger · charger stopped · waiting for it to resume**. In 2.0.2 the text said so, but the title still read as charging and the lock screen still said **Estimating time left**. The lock screen now shows the same words, unless it is set to **Hidden**.
- **The scooter's % jump.** Near the top of a charge, a scooter's own battery percent can jump, for example from 83% straight to 95% in a few minutes; a UT5 MAX often does. Volt can't time those percents, so **What Volt has learned** listed them as **No data**, as if the phone had lost the scooter. It now draws that stretch with small chevrons, adds **Scooter's % jump** to the legend and says, for example, **The scooter's % jumps from 83% to 95%**. Time-to-full estimates are unchanged: they already allowed for the jump.
- **Languages:** all new text in this release is translated in all ten beta languages, with no English fallback. The What's new notes themselves stay in English.

### Notifications

- **A paused charge recording's card.** While a charge recording waits for a stopped charger (or for a schedule's start the card doesn't already show), the live charging card is the plain one, and its title is now the recording with the battery level, for example **Charge recording · 72%**. While Volt reconnects to the scooter it reads **Charge recording · reconnecting**, since the level it holds is only the last one seen, and before Volt has read a level, **Charge recording is active**. The text is the recording's status, as in 2.0.2. Once charging resumes, the card goes back to its usual title, and on Android 16 it is a Live Update again.
- **On the lock screen**, **Details** and **Level** show that same title and status during the pause; before, they still read **Estimating time left**. On **Level**, the status names only the charger kind (**Stock charger** or **High-speed charger**) and why charging stopped. **Hidden** still shows nothing.

### Charge recordings

- **What Volt has learned names the scooter's % jump.** On a UT5 MAX, the battery percent often jumps from the mid 80s to about 95% in a few minutes while the charger keeps charging steadily: the scooter's battery management snaps its reading at a set pack voltage. Volt learns only from a percent the scooter stayed on for at least 30 seconds, so the percents inside the jump had no minutes, and the card read, for example, **No data 84–87%**, **No data 88–91%** and **And 1 more gap**. Now Volt finds the jump in a recording: at least three percents in a row, each passed in under 30 seconds, after a percent held for a while, with the charge steady throughout (no reconnect, no pause and no change in current). The strip draws the whole jump as one stretch with small chevrons pointing the way the battery fills, the legend names it **Scooter's % jump**, and the card says **The scooter's % jumps from 83% to 95%**. Those percents are no longer **No data** gaps and don't count in **And N more gaps**, and TalkBack reads the jump as one stretch. With several recordings, the card shows the jump most of them share; a percent another recording held normally keeps its learned look.
- **Estimates are unchanged.** Only the card's picture and words change: the time to full, **Charge done by** and the learned curves are the same as in 2.0.2.

### Upgrading and going back

- Nothing needs doing to update. Charge recordings and exports keep 2.0.2's format.
- A backup made by 2.0.3 restores only in 2.0.3 or later: Volt 2.0.2 refuses it and says the backup needs a newer app version.

## 2.0.2 — 2026-11-20

Volt 2.0.2 is a small release: a tip that helps Volt learn your second charger, a steadier time to full, the live charging card during charge recordings, clearer words in a few places and some fixes.

- **Record this charger.** When your scooter has charge recordings from only one charger, and the charge on now draws far more or far less power than they did, Home shows a **Record this charger** tip under the charging time. Tap it to record this charge as the other charger, or, while Volt is already recording it by itself with a guessed charger, to save that recording as the other charger, so Volt learns an estimate for each.
- **A steadier time to full.** The time to full no longer flips back and forth between two values a couple of minutes apart, as it could on the standard charger. Volt now uses the charging current averaged over the last minute; a real change, such as a charger plugged in, swapped or stepping down, still shows at once. **Charging power** beside it moves less too.
- **The live charging card during a recording.** On Android 16 and later, while a charge recording runs and the scooter is charging, the charging card is the Live Update too (its status-bar chip and progress bar), not a plain notification. If the charger stops, the card turns plain and says so ("charger stopped · waiting for it to resume") until charging resumes.
- **Clearer words.** The **Record a charge** dialog no longer says Volt keeps the last 20 recordings; it says the oldest are cleared when there's no more room (Volt keeps up to 1,000). In **Map settings**, the **Just back** card's map switch is **Map on Home's last ride** instead of **Home**. **What Volt has learned** says **Too cold or hot to learn** for a stretch a high-speed charge covered only at those temperatures, instead of calling it **No data**.
- **Fixes:** On a wide Clean Home, closing a ride you opened from **Just back** while **All rides** is open beside Home goes back to All rides. Clean's charge-limit bar takes a drag started just below it. The card that says a scooter "may have a new Bluetooth address" also counts the first connection attempt when Volt opens on Home. Ride maps on large tablets keep more map tiles ready.
- **Languages:** all new text in this release is translated in all ten beta languages, with no English fallback. The What's new notes themselves stay in English.

### Charge recordings

- **Record this charger.** Volt watches for a charge far off the only charger this scooter has recordings for: for a minute, below 90%, at least 1.8 times or at most half the power recorded at the same battery level, and at least 50 W apart. Far above the stock charger's recordings means the high-speed charger; far below the high-speed charger's means the stock one. It doesn't count the first minute of a charge or after a reconnect, and it stays quiet while **Charging slowed** shows and when the battery is colder than 68 °F (20 °C) or hotter than 100 °F (38 °C), where a high-speed recording wouldn't teach its curve. Then, on both Home styles, the tip under the time reads **Record this charger** (**Record charger**, or just a bolt icon, where there's less room), in the same place as **Improve this estimate**. Its sheet, **Different charger?**, has one main button that names the charger: **Record this charge as High-speed** (or Stock) starts a recording as that charger; while Volt is recording this charge by itself with a guessed charger, **Save this recording as High-speed** files that recording as that charger instead, as your choice, so it teaches that charger's curve. Neither changes **Charger for estimates**. **Not now** keeps the tip; **Hide this tip** hides this tip only, for good (backups keep that). The tip never labels a recording by itself, and it doesn't show during a recording you started or one whose charger was already set.
- **Record a charge** now reads "Saved on phone · stops at 100% · oldest cleared when full". It said "keeps the last 20", which stopped being true in 2.0.1: Volt keeps up to 1,000 recordings (about 150 MB) and clears the oldest.
- **What Volt has learned** words a stretch a high-speed charge recorded only with the battery too cold or hot to learn from (outside 68–100 °F, 20–38 °C) as **Too cold or hot to learn 30–40%**, apart from the gaps no recording covers (**No data 50–54%**).

### Home

- **Just back over All rides.** On a wide screen with Clean's two panes, a ride opened from **Just back** while **All rides** is the page beside Home now closes back to All rides, as a ride opened from that list does. Everywhere else it still closes back to Home.
- **Clean's charge-limit bar** takes a press in the strip just below it, so its whole touch band works as on Widgets; since Clean got the bar in 2.0.1, that strip had never reached it. Scrolling the page is unchanged.
- **Find it nearby** counts a failed connection attempt only while Home is on screen, as in 2.0.1, and now also the first one, which Volt starts as it opens (or reopens) on Home.

### Charging estimates

- **The time to full stops flipping.** The battery reports its charging current in small steps (about 0.02 A). When the current sat on a step's edge, every reading moved between the two steps, and the time to full flipped between two values about two minutes apart on a four-hour standard charge. Every time estimate now uses the current averaged over the last minute, weighted by time. A reading at least 0.1 A and 5% away from the average starts it again from that reading, so a charger plugged in, swapped or stepping down shows at once; slow changes such as the warm-up or the taper show about half a minute later. The average starts afresh when charging stops, on another scooter or after a gap of more than a minute. The same steadier current feeds the live card, alerts, recorded estimates and **Charge done by**, and the **Charging power** shown with the estimate. Recordings from 2.0.2 carry the estimator version `ut5-fast-cvpoint-v11.stitch-v1.temps-v1.ucap-v1.match-v1.iavg-v1`.
- The time's long-press status says "Charge done by plans with the rated capacity" only when it does. When Charge done by plans with a learned curve or a provisional time instead, the sentence is left off.

### Notifications

- **The live charging card stays a Live Update during a charge recording** (Android 16 and later, with Live updates allowed). Before, a running recording kept the card plain so it could show the recording's status line. It is still the one card, with **Stop charge recording** as its button; as a Live Update it has no status line, so the recording's status shows in Volt, and on the plain card on older Android or with Live updates off. While the recording waits for a stopped charger (or for a schedule's start the card doesn't already show), the card is the plain one, still titled as charging, and its text is the recording's status, for example **Stock charger · charger stopped · waiting for it to resume**; it is a Live Update again once charging resumes.

### Maps

- **Map settings** names the **Just back** card's own map switch **Map on Home's last ride** (it said **Home**). While only that map is on, the Map settings row reads, for example, **OSM · Last ride**.
- **Ride maps on large tablets** keep more map tiles in memory, scaled to the map's size (up to 64 MB), so panning reloads fewer tiles. Phones are unchanged.

### Upgrading and going back

- Nothing needs doing to update. Charge recordings and exports keep 2.0.1's format.

## 2.0.1 — 2026-11-20

Volt 2.0.1 is mostly about charging: time estimates that learn more from your own charges, a charging pill that says when the battery's temperature is slowing the charge, and a look at what Volt has learned. It also adds a map on the **Just back** card, a choice of Home's two small readings and fixes riders reported.

- **Charging slowed.** On a UT5 MAX on the high-speed charger, the charging pill now says when the battery is holding the charge back, and why: **Charging slowed · battery cold (53°)** in blue with a snowflake, **Charging slowed · battery hot (113°)** in red-orange with a thermometer, or just **Charging slowed** in amber. The time to full allows for the slower charging, and **Charge done by** plans on the safe side.
- **Estimates learn more from your recordings.** On every model, Volt learns how much charge your battery's gauge really takes per percent, and **Auto** picks the charger whose recordings match the charging power. On models other than the UT5 MAX, partial recordings also join up, and a single recording already counts.
- **What Volt has learned.** **Charge history & recordings** shows a chart for each charger: how fast your scooter charges at each battery level, and where Volt has no data yet.
- **Improve this estimate.** While your scooter charges, a small tip under the time explains how recording a few charges makes the estimate better. It goes away once you've saved a recording, or for good with **Hide this tip**.
- **Room for many more charge recordings:** up to 1,000, compressed on your phone, with the oldest cleared automatically. Recordings you start and ones that start by themselves are treated alike.
- **Choose Home's two small readings.** **Settings › Home style › Overview readings** picks what shows under the battery bar in place of Odometer and Drive mode, such as battery voltage or temperature.
- **A map on Just back.** A small **Basemap** button on the after-ride card puts a map behind your route. It's off until you turn it on. Ride maps show crisper streets too.
- **Clean's charging view** gets Widgets' draggable charge-limit bar and its two-time tile.
- **Riding mode's Lock and Record stay put** while you're nearly stopped.
- **Fixes:** Back from a ride you opened on the **Just back** card returns to Home, and the "may have a new Bluetooth address" card comes up only while you're waiting on Home.
- **Languages:** all new text in this release is translated in all ten beta languages, with no English fallback. The What's new notes themselves stay in English.

### Charging estimates

- **Charging slowed (UT5 MAX, high-speed charger).** The battery limits how fast it takes a charge when it's cold or hot. When the charging current stays clearly below what a healthy charge draws at that battery level for a full minute, the pill on both Home styles turns from the red **⚡ Charging** to a slowed state, and it clears again after a minute back at full speed. The battery temperature only names the reason: **battery cold** at 70 °F (21 °C) or below, **battery hot** at 100 °F (38 °C) or above, otherwise a plain **Charging slowed**. The temperature follows your unit setting. It never shows during the normal slowdown at the end of a charge, close to your charge limit or in the first minute after plugging in. On a narrow screen it steps down to **Slowed · battery cold 53°**, then **Battery cold · 53°**, never breaking a word; TalkBack reads the whole line. While slowed, the time shown counts on the slower charging (for a cold battery, warming up as it charges), and **Charge done by** plans with the longer of that and a slower warm-up, so it doesn't start late. Other models and the stock charger are unchanged.
- **Everyday top-ups on the UT5 MAX high-speed charger** are estimated better before you've recorded any. The battery steps its charging down at 80%, and the built-in estimate now allows for it, so a top-up no longer reads several minutes short.
- **Partial recordings join up** (every model but the UT5 MAX, which keeps its built-in curves). A battery level that only one recording covers counts provisionally, and pieces join: one recording from 17 to 50% and a complete one from 45 to 100% give an estimate when you plug in at 30%. Once two recordings agree on a stretch, their average takes over. **Charge done by** plans with the longer of a provisional time and the current-rate one.
- **Your battery's real gauge.** Some batteries spread less than their rated capacity over the gauge's 0–100%, which made the current-rate time read long (by about 14% on one scooter). On every model, Volt now learns from your recordings how much charge each percent takes below 80% and uses it for the time shown. **Charge done by** keeps planning with the rated capacity, so it never starts later than before.
- **Only normal battery temperatures teach.** On every model, the parts of a high-speed charge recorded with the battery below 68 °F or above 100 °F (20–38 °C) don't teach Volt's estimate, because the battery slows charging there. The recording itself is kept whole, and stock-charger charges always count.
- **Auto picks the charger by its power, on every model.** Under **Charger for estimates › Auto**, when Volt can't tell the charger from the scooter itself (every model but the UT5 MAX, and some UT5 MAX charges), it picks the charger whose saved recordings match this charge's power, so a charger you've recorded with is recognised the next time you plug it in.

### Charge recordings

- **Up to 1,000 recordings.** Volt keeps up to 1,000 charge recordings, or about 150 MB, shared by all your scooters, and compresses finished ones on your phone. When there's no more room, saving a new recording removes the oldest, whether you started it or it started by itself, keeping a couple of each scooter's and charger's so their estimates stay. A recording too short or broken to teach anything goes first. **Record charges automatically** no longer stops for lack of room. Estimates learn from the newest 20 recordings of each scooter and charger. **Charge recordings** lists 50 at a time and adds more as you scroll. Backups and exports still carry plain recordings.
- **Automatic recordings detect your charger.** On the UT5 MAX, a recording that **Record charges automatically** starts now takes the charger Volt detects from charging power, even when **Charger for estimates** is set to Stock or High-speed, so a charge on the other charger teaches that charger's estimate. Until detection is sure, the recording keeps the setting's charger. A charger you pick during the recording still wins. While a detected charger is in use, the Charger rows show it with **Detected from power**.
- **Under Auto, automatic recordings take the matched charger.** On any model, a charge whose power matches one charger's saved recordings is labelled that charger. A charger setting is never replaced by such a match.
- **Your first automatic recording teaches** on models without charger detection (every model but the UT5 MAX). Under Auto, with nothing recorded yet, it becomes the scooter's stock baseline: it's still marked **charger guessed**, but it teaches the stock curve, so later charges can be matched to it. If that first charge was really on a high-speed charger, choose **High-speed** under **Charger for estimates** while it records. To teach a second charger's curve, choose that charger during a recording, or record it with **Record this charge**.
- **What Volt has learned.** At the top of **Battery & charging › Charge history & recordings**, a card for each charger shows how many recordings it learned from and a line of minutes per 1% across the battery's 0–100%, with a strip under it for where there's no data, one recording, or two or more that agree. Below it, in words: the stretch learned, where a charge to full was recorded, gaps such as **No data below 18%**, and the time to full from the lowest level learned. With nothing learned it says so and how to start. TalkBack reads each card in full.
- **Improve this estimate.** While charging, Home shows a small **Improve this estimate** tip under the time, on both Home styles, as long as this scooter has no saved charge recording. Tap it for **Record your charges**: why recordings help, how to make a useful one, **Record this charge** right there, the **Record charges automatically** switch, **Charge history & recordings**, **Not now** and **Hide this tip**. On Clean it makes way wherever it would cost the charging view's line, percentage, photo or bar.
- Exports now say whether a recording's charger came from the setting, detection, your choice or a guess.

### Home

- **Overview readings.** **Settings › Home style**, right under Quick actions, has **Overview readings**: choose the two small readings under the battery card's bar, on Clean and on every Widgets **Scooter overview** card whose readings you haven't picked in its own sheet. Any live reading the scooter reports can go in either slot, such as battery voltage, current, power or temperature, trip distance or speed. A search field narrows the list, and the Reading tiles widget's **Readings** sheet gets the same search. Each scooter keeps its own two, and backups carry them. A reading your scooter hasn't reported shows a dash, and a long name steps down to a shorter one, then its icon. While Volt is carrying odometer distance over after a reset, the sheet also has **Odometer carried over**, so you can reach it with the odometer in neither slot.
- **Basemap on Just back.** A round **Basemap** button in the corner of the after-ride card's route panel puts an online map behind the route. It's its own switch, off to start and separate from the ride maps', so Home never shows a map you didn't ask for. Volt remembers it, also in backups, and **Map settings** has it too. The first time, Volt explains that the map provider sees your IP address and the map area. In the dark theme the map is drawn dark, and it fades in. Without a connection the panel stays plain. The card's map and the ride maps now use finer map tiles, for crisper streets and smaller labels.
- **Clean's charging view gets Widgets' bar and time tile.** The bar along the foot of Clean's charging picture has a mark at your charge limit, or, on a model without one, at the charge alert's level once **Charge alert** is on. Drag it sideways to change it; the new value is set when you let go, through the Charge limit control's usual checks and caution. TalkBack and a keyboard's arrow keys move it one step. With a limit below 100% or a charge alert ahead, the time tile holds two times, to that level and **Time to 100%**: tap it or swipe sideways to switch. Volt remembers which one you left showing for each scooter, on both Home styles.
- **Back from a ride goes back to Home.** A ride opened from Clean's **Just back** card now closes back to Home, with Back, predictive Back or Done. A ride opened from the rides list still goes back to the list.
- **Find it nearby comes up less often.** The card that says a scooter "may have a new Bluetooth address" now counts failed connection attempts only while you stay on Home with Volt on screen. Opening another page or leaving Volt starts the count again, so a scooter that is simply off or out of reach no longer brings the card up every time you come back to Home.

### Riding mode

- **Lock and Record stay put when you're nearly stopped.** Lock, Record and the tune button now show whenever the scooter is going under 1 mph, whether or not it says it has stopped, so a wheel turning slightly no longer pulls the Lock switch from under your finger. Once shown they stay for 2 seconds after you pass 1 mph. A Lock tap made while the scooter is still rolling waits up to 5 seconds for it to stop completely, then goes back with **Bring the scooter to a stop first** if it hasn't. Nothing is sent while the scooter moves. On a model that doesn't report its speed, the controls follow the scooter's own stopped signal, as before.

### Upgrading and going back

- Recordings saved before this version keep their labels, and nothing needs doing to update.
- A backup made by 2.0.1 restores only in 2.0.1 or later: Volt 2.0.0 refuses it and says the backup needs a newer app version. Backups and exports still hold charge recordings uncompressed.

## 2.0.0 — 2026-11-18

Volt 2.0.0 is the Hub release: a new Home that leads to everything, a Clean Home style beside the widget dashboard, and motion throughout. Everything 1.13.2 added is here too.

- **The Hub.** Home is now the hub. The tabs are gone: Home leads to seven subjects, each a short page: Ride, Battery & charging, Controls, Lights & sound, Security, Service and Data. A new Settings page holds the app's own settings, and Search finds pages, settings, live readings and rides.
- **Two Home styles.** **Clean** is a new fixed Home: the scooter's status, a top area that changes by itself (battery, charging, or **Just back** after a ride), the Lock bar, four quick actions and the subjects. **Widgets** is the dashboard you arrange yourself, now with a dock at the bottom. New installations start on Clean, and owners who update keep Widgets.
- **Motion.** Things that used to jump now move. When you plug in, Home's photo glides into the charging picture (**Plug in**), and unplugging plays it back. Pages, banners, cards and the dock's sheet fade, glide and spring, and with Android's animations off everything is instant.
- **Clean Home's charging view** has Widgets' red **⚡ Charging** pill and a centred percentage. The UT5 MAX and UT5 Ultra X show power pulsing down the charging cable.
- **Every NAVEE scooter is recognised by its Model ID, and pictured where a photo exists.** That covers all 62 Model IDs in NAVEE's model catalog, and every photo is now a front three-quarter view framed like the UT5 MAX's. Controls follow the official app's list for each model it lists; the two S2 Model IDs, newer than that list, get the lock and readings. Only the models listed in FEATURES.txt have been tried by owners.
- **Unlock without phone** draws your own scooter's handlebar, for each family of handlebar switches.
- **Help improve your charge time estimate.** Battery & charging invites you to record a few charges and send them to Volt, and it has its own **Charge history & recordings** row.
- **Better UT5 MAX charging estimates on the standard charger**, on every UT5 MAX, not just the one they were tuned on.
- **No more "Untested here" labels.** Controls known from the official app now look like any other control.
- **Fixed a memory leak** that kept pages you had left in memory.
- **Languages:** all of this release's text is translated in all ten beta languages, with no English fallback. The What's new notes themselves stay in English.

### Upgrading from 1.13

- **Where things moved.** The Scooter tab's settings are now on the subject pages: Controls (speed, cruise, energy recovery, traction control, Assists, Speed limits), Battery & charging, Lights & sound and Security. Stats is **Data**, and Rides is **Ride**. More's app settings, My scooters and Back up & restore are in **Settings**, which Clean opens with the gear in its header and Widgets from the dock's **All** list. Experimental controls, Compatibility test, Issue reports and Maintenance are under **Service**. **Start recording in the background** and the other recording settings are in **Ride › Recording settings**, and **Stay connected in background** is in **Settings › My scooters**.
- **The subject pages keep a fixed order.** Earlier versions let you arrange and hide the Scooter tab's settings; a setting you hid there shows again. Your Quick access shortcuts are kept: one that opened a sheet or acted straight away (the lock, say) still does, and one that opened a tab or a settings section now opens its page.
- **Your dashboards are kept.** Updating keeps Widgets and every saved layout. Home shows a one-time **What's new** sheet that introduces Clean (**Switch to Clean** or **Keep Widgets**) and lists these notes. **Settings › Home style** switches at any time, and switching never changes a layout.

### Home and navigation

- **Clean Home.** Its header has the connection line, the scooter's name, Search and the Settings gear. The top area always keeps the same height: the battery card while parked, the charging view while charging (with a picture of your scooter), and **Just back** for about an hour after a ride (the distance, the route from the phone's GPS, ride time, average speed and battery used). **Show charging automatically** and **Show the last ride after riding** in **Settings › Home style** turn those off.
- **Clean's quick actions.** There are four round buttons. Until you change them, they follow what your scooter supports, such as Ride, Record, Charge by and Cruise. A button turns red while its action is on. A long name steps down to a shorter name, then to its icon, and is never cut. Touch and hold one to edit them, or use **Settings › Home style › Quick actions**.
- **Clean on a wide screen** (unfolded, or a tablet) takes two panes. The scooter, with a **Service** card of your next maintenance checks, is on the left. Search and the subjects are on the right.
- **Widgets' dock.** The dock holds the subjects you're likely to use most, plus **All**. Swiping up or tapping All grows the dock into a sheet of every subject, with Search and Settings at the top. The sheet follows your finger, springs open or back, and swipes away. The dock runs to the bottom edge of the screen, and the page scrolls clear of it.
- **Search** finds pages, settings, scooter controls, live readings (with their current value) and rides by name. Accents don't matter and several words match one by one. A result opens its page and flashes the row it found.
- **Setup** ends with a choice of Home style, and each style is drawn with your scooter and your units.
- **Settings works before you allow Nearby devices.** Language, Text size, Appearance, Units, Home style, Back up & restore and the rest open without the permission. Rows that need the scooter ask for it.
- **Home has no page scroll bar** in either style. Other pages keep theirs at the screen's edge, ending above Widgets' dock.
- **Home starts closer to the top.** The connection line sits just under the status bar, at the same height in both styles. On Clean, the line's tap area is smaller as a result; a tap just below it opens My scooters.
- If you leave Volt for a minute or more, a sub-page you left open closes back to its subject.

### Motion

- **Plug in and unplug.** When charging starts, Home's scooter photo glides into the charging picture, the cable is drawn in, a pulse of light runs along it and the battery fills to your charge. Then **Charging** and the readings rise in. Unplugging plays it back a little quicker. It only plays when charging really starts or stops, never when Home opens, turns or unfolds. A quick unplug and replug turns it back from where it is. Home's other changes, such as **Just back**, fade instead of cutting over.
- **Fades and glides.** Connection banners, Rides, night vision, My scooters, the Find it nearby card, sheet rows and setup's connect step fade in and out, and what sits below them glides. On connecting, Home's lock card and a page's connection line move instead of jumping. Live Stats' tabs crossfade in place, and its favourites card fades and glides.

### Charging

- **Clean's charging view** has the red **⚡ Charging** pill, as on Widgets, and the percentage is centred on the charging picture, on both Homes.
- **Charging pictures.** The UT5 MAX and UT5 Ultra X show an animated picture with green power pulses running down the cable into the battery. Other models with a folded photo show it still, under the percentage; this release adds ten (G5 Pro, GT3, GT3 Pro, GT5 Pro, K100 Max, N65i II, V25 Series, V40 Series, XT5 Max and XT5 Pro). The glow around each pulse fades smoothly, without visible rings. The pulses follow Android's animation speed, and on Android 14 and later the percentage grows with your font size.
- **The time to full** is drawn at the same size as Charging power, with a narrower form before smaller text.
- **Charge recordings invite.** A card at the top of Battery & charging asks you to record a few charges and send them to Volt, for a better charge time estimate on your model. Tap it for how. Its ✕ hides it for good, and so does sending your recordings. **Charge history & recordings** now has its own row on Battery & charging, and **Record charges automatically** is there instead of in Developer options.
- **Email to Volt** for charge recordings attaches them as `volt-charge-recordings.json`, gzipped when over 25 MB, and says which recordings started by themselves. If Volt can't prepare the file, it still says so after the screen is rebuilt.
- **UT5 MAX standard charger:** the long 99% stage now goes by how fast the charging current fades, not by voltage alone. A UT5 MAX whose pack or charger reads voltage a little differently no longer shows a few minutes for a wait of half an hour. The high-speed charger's estimate is unchanged.

### Models and controls

- **Every NAVEE scooter recognised by Model ID, and pictured where a photo exists:** all 62 Model IDs in NAVEE's catalog are named, from the V25 Series to the NT3 Max and the K100 kids' scooters, with a photo on Home, Clean Home, the charging view, My scooters and setup. Every photo is a front three-quarter view framed like the UT5 MAX's (same height, baseline and position), replacing the older GT5 Max, GT3 Max, N65i, ST3 Pro and XT5 Ultra pictures; the XT5 Pro gets its first. The P50 is named only, because the catalog has no picture of it, and the UT5 Ultra shows the UT5 Ultra X's photo until there is one of its own. **Which scooter is this?** lists the newer models, and a V25, V40 or EasyRide answer shows the series photo. Compatibility screens and issue reports keep the numeric Model ID beside the name. Being recognised changes no control: controls still follow the official app's per-model list (the two S2 Model IDs, newer than that list, get the lock and readings), and every newly named model is still offered the compatibility report.
- **Unlock without phone** draws the handlebar of your scooter's family: UT5, ST5, NT5 M/S, eCross, NT3 and the standard switch. The three steps are numbered on the drawing.
- **No "Untested here".** A GT3 Max owner found controls marked **Untested here** that work, so no scooter shows the label any more. Controls known from the official app read like any other control, and change confirmations no longer say "Volt has not tested it on this model". **Release this scooter** asks the same on every model, and the compatibility check's rules line reads **OEM-mapped**. An Experimental controls row you haven't tried says **Not tried yet**. Safety checks (lock, moving, the scooter's own limits) are unchanged, and Experimental controls stay an opt-in. If a control doesn't work on your scooter, send an issue report.
- The UT5 Ultra X (Model ID 25852) names its drive modes as the UT5 MAX does (Walk, Eco, Sport). This is an assumption until an owner confirms it.

### Your scooter and its owner key

- **Set up a new or reset scooter without a computer.** Setup's **Make a new owner key** route is for a scooter that's never been set up or was removed from the NAVEE app. Volt makes an owner key, keeps it only on this phone and connects with it, so no capture helper or NAVEE account is needed. The NAVEE app can't add the scooter while it has Volt's key. A scooter that already has an owner refuses the key, and setup offers **Set up another way**. Tried on a UT5 MAX.
- **Write down your owner key.** When a scooter takes a key Volt made, setup shows it once in big letters ("88 6B 33 …") and asks you to write it down or save a backup. **Done** works after 10 seconds, or as soon as the backup is saved. Setup's typed key and owner files also accept the key written with spaces, colons or dashes.
- **Release this scooter.** **Settings › My scooters › Edit scooter** has a red **Release this scooter…** button for a scooter you own. It sends the same release the NAVEE app sends when you unbind, so the scooter forgets its owner key, and then removes it from this phone. Anyone nearby can then add it. It needs a live connection, the scooter parked and no recording. Volt removes the scooter only when the scooter confirms: by answering or, as the UT5 MAX does, by ending the connection within a second. Otherwise Volt keeps it, doesn't reconnect by itself, and asks **Remove from Volt** or **Reconnect**. Tried on a UT5 MAX.
- **No tap loses your owner key.** **Forget this scooter** for a scooter you own is offered only once this phone has saved a backup holding its key. Until then it offers **Save backup first**. A **Replace everything** restore follows the same rule.
- **Find it nearby.** A scooter whose Bluetooth address changed (after a repair, say) no longer times out forever. After two timeouts Home offers **Find it nearby**, and **Edit scooter** has **Find at a new address**. Volt saves the new address only if the scooter's serial number matches.
- **Your odometer survives a reset.** If the scooter's own odometer drops (after a reset or a release, say) and two readings in a row confirm it, Home and riding mode carry the old distance over, so the total keeps counting. A small orange dot marks it until you tap the number, which explains what happened and offers to remove the carried-over distance. The scooter's display, rides, maintenance and exports keep the scooter's own number. Backups of **Scooters & setup keys** carry the record.

### Riding mode

- **Battery alerts no longer cover riding mode.** An alert that fires while riding mode is open shows as a slim banner, so speed, the power bar, Lock and Record stay in view and keep working. It shows **Stop sound** while the alarm plays. A silent banner goes after about 10 seconds.
- **Steadier chips.** A chip's name, size and place no longer change while you ride as its value grows. Efficiency, battery temperature, Volt's range and GPS accuracy keep room for their usual values and widen once if a value goes past it.
- **More chip choices.** Any chip slot can be **None**. Trace has an optional third chip, and Focus can show up to three chips under the speed. All are off by default, so nothing changes until you pick them. An empty chip shows its dash with the reading's unit.

### Other changes and fixes

- **Fixed a memory leak:** moving between pages while the connection line came and went kept every page you had left in memory, which could run Volt out of memory in a long session.
- On the unfolded Widgets Home, three reading tiles beside the battery overview wrap two over one instead of standing as three thin columns.
- An icon button's text is centred on the whole button.
- With large text, the **Connect** pill, Data's tabs and the clock row's **Sync** fit. Sync holds still while it syncs, and the Allow rows keep long words whole.
- The last-ride switch says "a recorded ride".
- ST3 Pro drive mode names also show in Controls' summary.
- **Developer simulator:** it can act as any model Volt names, with Parked, Riding and Charging scenes and a drive mode choice in Developer options. Simulated readings never change a real scooter's saved riding power scale.
- **Languages:** all new text in this release is translated in all ten beta languages (es, pt-PT, pt-BR, sv, de, fr, it, nl, tr, pl), with no English fallback.

## 1.13.2 — 2026-11-13

- **Drag the charge limit or alert mark on the charging bar.** While the scooter charges, drag the mark on Home's charging bar to change the scooter's charge limit or, on models without one, the charge alert's level (there the mark shows once **Charge alert** is on, in **Scooter › Battery**). The bar thickens under your finger and shows its steps; the mark snaps from step to step with a light tick, shows the new value with the control's note where it has one (**90% · Untested here**), and gives one firmer tick when you let go on a new value. A mark let go where it started, or a cancelled drag, changes nothing, and the Charge limit's usual caution still shows on models that have one. With a keyboard, the left and right arrows move the mark one step, and TalkBack's increase and decrease actions do the same. The ticks follow Volt's **Haptic feedback** setting and Android's touch feedback; with animations off, the bar changes at once. The time tile keeps the old limit until the scooter reports the new one. In simulation, a dragged alert level isn't saved.
- **One time tile while charging.** The charging card above Home's widgets now has one row: **Charging power** beside a single time tile. With a charge limit below 100% or a charge alert ahead, the tile holds two times, to that level and to 100%, with two dots in its corner: tap it or swipe sideways to switch. Volt remembers which time you left showing for each scooter, and backups keep it. Beside a limit learned from past charges, the time to 100% now carries the time to the limit on at the rate those charges took over their last 5%, instead of repeating the time to the limit. If a scooter has both its own limit and a saved alert, the limit wins, since that is where charging stops. TalkBack offers a **Switch time** action and, from Android 11, also names the other time. In Turkish, the tile says *seviyesine* (level) instead of *sınırına* (limit), which was wrong for an alert and for 100%.
- **Starting a recording in the background is now its own switch, off by default.** **Record rides automatically** still starts a ride when your scooter moves while Volt is in front. While Volt is in the background, with the screen locked, or under another app, it now starts one only if you turn on **Start recording in the background**, right under it in **More › App preferences › Connection & recording**. Such a ride has no GPS route, because Android doesn't let Volt turn on location from the background, and the switch says so. The switch is off for everyone, including owners who update; if you had Record rides automatically on, Volt tells you once in a **What's new** dialog, with the switch in it. A ride held back in the background starts when you open Volt, if the scooter is still moving. A background start also needs a live connection: Volt lets go of the scooter about ten seconds after you leave it unless **Stay connected in background** is on. The switch travels in backups with your App preferences.
- **Record charges automatically.** A new switch beside **Record this charge** (More › Developer options › Charge recording), off unless you turn it on, starts a charge recording by itself whenever Volt is connected to your scooter and it starts charging, on screen or in the background. Volt labels the charger itself (the one you chose, else the one it detects, else its best guess), ends the recording as soon as the scooter moves off faster than about 3 mph or two minutes after charging stops, and deletes one under 10 minutes or 5 percentage points. A recording with the charger you chose or the one Volt detected can teach Volt's charging estimates, once it holds enough of the charge (or the charge's finish) to count, the same rule as for one you start yourself; one left with a guessed charger is kept but not learned from, and only the UT5 MAX detects its charger. It never replaces a recording you started, and Stop holds until the scooter stops charging. Once running it keeps recording in the background whether **Stay connected in background** is on or off, but it never keeps a connection open by itself, so a charge that starts while Volt isn't connected is missed. It doesn't start while Volt's notifications, or their **Scooter connection & recording** channel, are off. Exports say which recordings started by themselves. It never runs in simulation.
- **Fuller report diagnostics for overnight charging.** A report with **Include diagnostics** now also shows, for the selected scooter, the last 10 Scheduled charging and Charge done by plans (start, deadline, battery when set, how each ended, and whether the scooter was locked when it was set, at its start and at its end), the last 5 schedule tests and why one was cut short, when charging started and stopped with the battery readings at those moments, a few minutes of readings around a start Volt set, how each schedule change ended, and changes to the schedule switch, start time, lock or charge limit that Volt didn't send. The control log now keeps the start time and clock Volt sent. It is all numbers and times kept on your phone, never backed up, and removed when you forget the scooter; **Preview** still shows the exact file. Downgrading to an earlier version clears the control log.
- **Report diagnostics say more about your phone and Volt's setup.** With **Include diagnostics** ticked, the file now also shows Volt's version code and how it was installed, your phone's state as Volt sees it (language, text size, dark mode, screen size, battery optimisation and background limits, notification, Bluetooth and location permissions), a fixed list of Volt's settings, how many ride and charge recordings you have with their size and age and how the newest ended, a free-space class, the last time Volt crashed (the error's type and where in Volt, never its message), clock changes, and the drive mode codes your scooter reported with the top speed in each. It still never holds your owner key, PIN, serial, location, routes or names, and Volt withholds the whole file if anything shaped like an address, email, coordinate or storage path would be in it. The line under **Include diagnostics** now names these too. **Preview** still shows the exact file.
- **A Battery alerts shortcut** for Quick access and Setting tiles, in the shortcut picker's Battery section. On models without a charge limit it opens **Battery alerts**. As a Setting tile it shows the charge alert's level, **Low 20%** when only the low battery alert is on (**On** on a tile too narrow for that), or **Off**; where room is short it's named **Alerts**. On a scooter Volt hasn't identified yet it says **Identify model first**, and models with their own charge limit don't offer it. Volt 1.13.1 doesn't know this shortcut and refuses a dashboard transfer file that holds it, on the dashboard or in a saved slot; it can't restore a backup made by this version at all.
- **The shortcut picker is in sections.** **Choose shortcut** now groups shortcuts in sections you can open and close: Ride, Battery, Lights & sound, Line lights, Star lights, Security, Preferences, Pages, Menus and Experimental controls, with shortcuts this scooter can't use last, in closed sections named for the reason. The search field stays above the list, and a search shows its matches in one list with each one's section beside it. A section you open stays open while the picker is. TalkBack says each section's name, how many shortcuts it holds and whether it's open.
- **The update check shows the release notes formatted.** When **More › Updates** finds a newer version, its notes show their headings, lists, quotes, code, bold and italics on a card of their own, and **Close** and **Download** stay in view below however long the notes are. Notes Volt can't read show as plain text, as before. This arrives with this version, so the dialog offering 1.13.2 itself still shows plain notes.
- **GPS accuracy, where it helps.** A ride's **Ride readings** graph has a **GPS accuracy** line (off by default, like every line but Power and Speed), in feet or metres from your units, with the cursor reading **±12 ft**; a ride without GPS shows the chip as **no data**. Riding mode's chips and tiles can show a **GPS accuracy** reading: the current fix while recording, otherwise **Not recording**, **Off**, **Waiting** or **No fix**. It only reads what the recording already has, so it never starts GPS by itself.
- **Battery in Halo's ring shows its percentage** under the speed unit, where the speed ring shows its max, and riding mode's small readings now choose between names and icons together, so both show names or both show icons in every language.
- **The ride map's popup** shows grade, elevation and GPS acceleration in your language (in Portuguese (Portugal), *inclinação*), and its second line now wraps instead of being cut off, where the taller popup still fits beside the point you tapped.
- **Steadier connection when Volt is in the background or you come back to it.** Volt no longer drops and remakes a healthy connection 18 seconds after connecting while it's out of sight, and controls (and a Scheduled charging change on its way) no longer refuse or stop for a few seconds after you return to Volt: it asks the scooter for its status at the in-sight pace as soon as you're back. A phone that slept with Volt in the background no longer drops a healthy connection when it wakes: the time asleep doesn't count as the scooter going quiet, though controls still wait for a fresh reading. While connected in the background, Volt now reads the battery with each 15-second status check (a small extra request or two), so the background notification keeps showing the current level; it shows the level only while that reading is current. Just after the phone wakes, an edit to Charge done by's time is saved for the next charge instead of failing, and the Scheduled charging switch isn't shown from before the sleep. A sleep no longer makes Volt stop asking for readings the scooter does answer or upsets a compatibility check in progress.
- **The line under Stay connected in background says what stays connected anyway:** "Recordings stay connected, and so do Live charging and charge alerts during a charge" (it said only recordings). The user guide lists every case.
- **Volt does less while nothing changes.** The connection notification is posted again only when something in it changes, such as the battery level, instead of every few seconds while Volt is on screen and every 15 seconds while it's away; an unchanged one is refreshed about once every 40 seconds so its time still reads **now**. Keeping the screen awake no longer makes Android lay out Volt's window again every second. With the developer simulator on, Volt no longer keeps running in the background after you leave it: about 10 seconds after you leave, the simulation stays only while Volt's screen is still open in the background, and it ends if Android closes that screen.
- **OpenStreetMap is now the default basemap**, instead of USGS Topo, which covers only the United States and left ride maps elsewhere empty with **Map tiles unavailable (HTTP 404)**. The basemap still starts off, and the one-time explanation before the first map tiles now names the provider you'll get. If you already turned the basemap on with USGS Topo as the default, you keep USGS Topo, and a provider you chose yourself never changes, also after restoring a backup. The first time you then open a map of a ride outside the United States, Volt asks once whether to **Switch** to OpenStreetMap or **Keep USGS**; the answer counts only while you are still on USGS Topo by the old default, and the question closes by itself if the provider changes while it is open (in another window, or by a restore). In **Map settings**, OpenStreetMap now comes first.
- **Tapping a Volt notification no longer opens a second Volt** on top of the first; it brings the open one to the front, on the page you left, though an update notice opens the update check and a maintenance reminder for the selected scooter opens Maintenance.
- **No wrong drive mode for a moment after connecting.** On models where the scooter's settings report doesn't carry the drive mode, Volt no longer shows that report's value as the drive mode for about a second until the scooter first reports its mode (a named mode could read SPORT there). That value is the Eco/Turbo acceleration setting (3 or 5) on the ST3 Pro, the GT5 Max and others the official app offers it for; on the GT3 Max it stays at 3 whatever the mode. The drive mode now comes only from the scooter's own report of it, as in the official app. The UT5 MAX and other models are unchanged.
- Name ST3 Pro (Model ID 23452) drive modes WALK, DRIVE and SPORT (codes 11, 2 and 3), from an owner's answer, instead of raw numbers in Stats, on Home, in riding mode's chips and in new rides' names. The scooter's own display shows DRIVE as D. Other Model IDs in its group keep raw codes until an owner reports them.
- **TalkBack on Home's battery card** now says that its distance is the range left.
- **Portuguese (Portugal):** shorter labels a tester asked for: the max under Halo's ring reads **máx.**, and Home's range line is just its value, so it no longer overlaps the distance.
- **Languages:** this release's new text is translated in all ten beta languages, so none of it shows in English.

## 1.13.1 — 2026-11-11

- **Download straight from the update check.** When **More › Updates** finds a newer version, its **Download** button now opens that release's `volt-<version>.apk` in your browser, which downloads it; open the file to install it over this version, and your data stays. If GitHub doesn't list the file yet (a release still uploading, say), the button is **Open release page**, as before. Volt itself still downloads and installs nothing, and the automatic check's notification opens the same dialog. The button is new in this version, so Volt 1.13.0 still offers this update through the release page.
- **Maintenance reminders can be added without a connection**, by distance, by time or **Either**. Before, **Distance** and **Either** stayed greyed out until Volt had read the odometer with reminders on, even for a scooter that had connected many times. A time reminder counts from now. A distance added before any reading says **Distance counts from the next connection** and starts there; after an older reading, it counts from that last known reading, so rides since then count once Volt connects again. Editing a reminder to add a distance works the same way. Nothing is sent to the scooter.
- **Riding mode's clock can show seconds.** **Show seconds on clock** in riding mode's tune menu, off by default, adds seconds to the Clock reading wherever you put it: a chip, a tile, the strip, the highlight or the big number. It follows your 12- or 24-hour choice, and where a spot is too narrow, the AM/PM goes before the seconds do. The seconds tick only while a clock is on screen and riding mode is in front. TalkBack reads the time to the second when it reaches the clock, without announcing every tick.
- **Riding mode's chips can show almost any reading.** In the layout editor, Halo's and Trace's chips can now show power, any of the three ranges, battery, trip, ride time, recording time, average and max speed, efficiency, ride energy, voltage, current and the odometer, as well as drive mode, battery temperature and the clock. Only speed is left out, since the big number shows it. A chip shows the same value as that reading's tile, in your units, with the reading's name beside it, such as **Avg 14.2 mph**. Where room runs out, the name shortens (**Average speed**, then **Avg**), then becomes the reading's icon if no other chip on show uses that icon, and only then does a chip step aside; names are worked out among the chips that actually show. A screen reader always hears the full name and value. The default chips don't change. In Trace, chips that show a name take at most 45% of the row, so a long name can't squeeze the speed. A layout using the new chips, restored into Volt 1.13.0, shows those chips' defaults instead.
- **Portuguese (Portugal):** wording corrections from a native Portuguese speaker. Connection and lock states shown on their own are now masculine (**Conectado**, **Desconectado**, **Bloqueado**, **Desbloqueado**); the feminine stays where the scooter (*trotinete*) is named. Top speed reads **Velocidade máxima** instead of *Velocidade de ponta* (**Vel. máx.** in riding mode), *Queda de bateria* is now **Consumo de bateria**, and the odometer is **Distância total** (**Dist. total** where narrow), including in Maintenance, since it can be shown in miles.
- **Languages:** this release's new text is translated in all ten beta languages, so none of it shows in English.

## 1.13.0 — 2026-11-09

- **Dutch, Turkish and Polish**, all beta. A phone set to Nederlands, Türkçe or Polski now shows Volt in that language. On Android 13 and later you can switch Volt alone back to English in **More › App preferences › Language** or in Android Settings.
- **The electronic lock's Quick access button** now shows the lock's last known state on its padlock, open or closed, in every language, and keeps it while a change is on its way. In Turkish and Polish, the lock's Setting tile and Quick access button now say locked or unlocked in that language, instead of the shared On and Off that read the wrong way round in Turkish; where the word doesn't fit, the padlock shows the state. Every other language, English included, keeps On and Off.
- **Riding mode's settings are in its tune menu now.** Screen brightness, screen rotation, **Hide status bar** and night vision move from **More › App preferences › Riding mode** into the tune menu, under the layout editor. Every change saves as you make it, layout changes and **Reset** included, so there's no **Done** button; close the menu with its close button, Back or a tap outside. The menu stays open until the scooter reaches 4 mph (6.4 km/h), so it no longer closes the moment you roll or a reading drops out. **Record rides automatically** and **Open automatically** are in the tune menu too, and also stay in **More › App preferences**.
- **Lock, Record and the tune button show while the scooter is disconnected**, as well as while it's connected and stopped, and hide together while it moves. Disconnected, **Record** can stop a recording that's still running but never starts a new one, and **Lock** shows its last known state without taking a tap.
- **Lock and Record in riding mode** now fade and grow in and out like the tune button, and stop taking taps the moment they start to hide.
- **Riding mode closes when a recording ends by itself** (no movement for 10 minutes, or the scooter switched off or out of reach), so you come back to Home rather than to a riding screen for a ride that's over. It does this with Volt in the background too. A recording you stop yourself leaves riding mode open.
- **Back to Home after a lost connection.** If the scooter's connection was lost while Volt was out of sight and no recording is running, Volt shows Home the next time you open it, instead of riding mode. Nothing closes while Volt stays on screen. Volt's own Bluetooth pause, about 10 seconds after you leave with **Stay connected in background** off, counts only once you've been away for 2 minutes. With **Open automatically** on and the scooter moving, a new riding mode opens, starting from zero, never the old one.
- **Riding mode's Max and Average speed** start from zero each time you open riding mode, like Ride time and distance, instead of showing the scooter's trip values. Average counts only time spent moving.
- **Regen estimate for scooters that don't report current direction**, such as a GT3 Max. When the speed falls and the battery voltage rises, Volt now estimates that the scooter is braking with regen, and shows it below zero on riding mode's power bar, ring and trace and on the saved ride's power graph. It's an estimate, not a measurement: riding mode draws it in the muted colour with **power (direction unknown)**, never as confirmed regen, and saved rides keep the **Direction ?** chip, with **Battery draw** and **Battery input** still **Not measured**. A long ride's small preview graph may not show it; the expanded graph does. Range and energy estimates don't use it, and scooters that report direction, such as the UT5 MAX, are unchanged.
- **Riding mode's battery gauge** now follows Battery to whichever Focus spot shows it: segments beside the number in the range and battery rows, a strip under the big number, or a thin bar under a bottom tile. Where the gauge would squeeze the number, it's left out, and spots without Battery no longer give up room to an empty gauge. Battery in Halo's range spot gets the thin bar too, where there's room.
- **Ride export file names** now start with the ride's date and start time, in the phone's time zone, for example `ride-2026-11-09_14-32-c5ba30b9-everything.json`. This covers every export format, saving several files to a folder, and ride auto-save. A ride with no usable start time keeps the old name.

## 1.12.1 — 2026-11-09

- **Riding mode's power bar** now reads direction the same way your ride recordings do. On a UT5 MAX, which reports signed current, the bar shows draw and regen right away instead of staying muted with "direction unknown". On scooters that report only unsigned current, such as a GT3 Max, the bar stays muted with its direction unknown, except that a reading from about 1,200 W up shows as draw. That direction is inferred from the reading's strength, not measured. Saved rides on those scooters now show Draw and Input as unconfirmed instead of claiming a measured direction, including rides you've already saved.
- **Riding mode's Ride time and distance** start from zero every time you open riding mode. They survive rotating the phone, and reset when you back out and open it again.
- **Riding mode's chip row** tightens before it gives anything up, so **SPORT** or **DRIVE** no longer pushes the clock off a narrow screen.
- **Lock and Record in riding mode, while you're stopped.** When the scooter is stationary and under 1 km/h, two buttons show over the power readout. They work like Home's lock and recording controls, and they disappear the moment the scooter moves.
- **Start automatically, off by default.** **More › App preferences › Record rides automatically** starts a recording when the connected scooter moves, and **More › App preferences › Riding mode › Open automatically** opens riding mode when it moves with Volt on screen. Stop a recording by hand, or back out of riding mode, and that switch waits until the scooter reconnects. A ride that ends by itself (no movement for 10 minutes, or the scooter going away) doesn't, so moving again starts a new recording. With Volt in the background, recording needs **Stay connected in background**, and a ride started that way has no GPS route, because Android doesn't let an app start location from the background.
- **Charging hero:** on scooters with no charge limit of their own, a charge alert now shows the time to its level beside the time to full.
- **Live charging card** (Android 16 and later): the battery level moves to a dial on the right of the card, and the title says what it's charging to.
- **Live charging card:** it now clears about 15 seconds after the charger is unplugged, without opening Volt. It used to be able to say **Charging** for up to 3 minutes.
- **Charge done by** and **Scheduled charging** now tell you when the scooter has confirmed the start time, for example **6:10 AM charge start sent to scooter. Safe to disconnect.** That means Volt can disconnect from the scooter. Keep the charger plugged in so the charge can start.
- **Developer options** are now always in the **More** menu, so charge recording is easy to find; the seven taps on the version line are gone. The user guide has a new section on which charges help improve time estimates.
- **Home Setting tiles:** most now use a short label instead of ending in an ellipsis.
- **Maintenance:** the UT5 Max now lists its manual's service intervals (from its printed manual, pp. 14–15).
- **Portuguese (Portugal):** "Cruise Control" stays in English, as riders there say it.

## 1.12.0 — 2026-11-07

- **Volt now opens instantly.** It starts connecting to your scooter first and loads your rides in the background: about 0.3 s to the first screen, from about 4 s with a long ride history (emulator measurements). Opening **Rides** no longer freezes the app while it reads them; the list shows placeholder rows until they arrive.
- **Riding mode:** the red **RIDE** button on Home, left of the pencil, opens a full-screen view for riding that keeps the screen on. **Focus**, the default, shows big speed, **Range at this pace** (a range that follows how you're riding right now), a ten-segment battery, Trip, Ride time, battery temperature and a power bar for draw and regen; **Halo** puts speed in a speedometer ring, and **Trace** charts the last minute of speed and power. While stopped, the tune button beside the status pill opens the layout editor (below), and **More › App preferences › Riding mode** sets screen brightness (Phone, Volt auto, which learns your − and + taps for each light level, or Fixed), rotation lock and an optional **Hide status bar**. Riding mode only reads: it sends no scooter command and has no lock control.
- **Riding mode's power bar** now shows regen as regen. When you braked, the bar could stay red (draw) while the number turned green (regen), because it skipped the scooter's sign correction that arrives just after each battery reading; it now follows that correction, uses the same signed watts as the ride graphs, and switches side at once while only its size glides.
- **Riding mode layout editor:** the tune button opens **Layout**, where you pick Focus, Halo or Trace from drawn previews, choose what each spot shows (the ring, for example, can show speed, battery or power) and turn the power bar, chips and **Tenths** on or off for each layout. Nothing is saved until **Done**, each scooter keeps its own layouts, and **Reset** returns the layout on show to its default; with **Tenths** off, speed and range show whole numbers. The tune button now slides in and out smoothly instead of popping, and **Volt's range** in riding mode is now the range learned from your past rides.
- **Night vision in riding mode:** the moon button in the top bar turns riding mode deep red on black and, unless brightness follows the phone, much dimmer, so your eyes stay used to the dark; a tap switches it until the next scheduled change. **More › App preferences › Riding mode › Night vision** can be Off, On or Scheduled, from sunset to sunrise or at times you choose. Sunset and sunrise are worked out on the phone from the area of your last recorded ride (rounded to about 10 km, after asking once) or from your time zone, and nothing is sent anywhere. Night vision fades in and out over about half a second, and the status bar hides while it shows.
- **Riding mode's status pill** turns red while a ride records, with a recording dot and, for example, **REC 12:48**: the recording's own time, counted from when it started and separate from **Ride time**, the scooter's trip time. If the connection drops, the pill stays red, since the ride is still recording, and adds an amber edge, a hollow dot and **Not connected** or **Reconnecting…**; where both don't fit, it shows the time and the problem in turn every 3 seconds, or only the problem with Android's animations off. When a ride ends, the pill reads **Ride saved** for 4 seconds, or **Ride saved automatically** for 10, then shows the connection again. The pill takes no taps: start and stop a recording on Home's Ride recorder card or in **Rides**, as before.
- **Live charging** (**Scooter › Battery › Live charging**, on by default): when you leave Volt while the scooter is connected and charging, or a Charge done by or Scheduled charging start is set, Volt's notification becomes a live card with the level, the finish time and the charging power, also on the lock screen (**Details**, **Level** or **Hidden**). Volt stays connected until the charge reaches its limit, charging stops for 3 minutes or 12 hours pass; while it does, other apps, the official one included, can't connect. On Android 16 and later, where Android allows it, the card is a Live Update with the level as a status-bar chip, and **More › Developer options › Live Update status** says whether it was promoted. The card only reads the battery, as Volt already does; it sends no scooter command.
- **Live charging card:** its button now says **Disconnect**, since it never stops the charge. Disconnect ends the card for this scooter's charge (and, with Background connection on, the connection too), even if Android restarts Volt; open Volt and leave it again and the card comes back as usual, and the sheet's switch turns it off for good. The card is simpler, with no scooter icon or countdown, just **Done 10:42 PM · 412 W**, and its power reading stays up to date; the sheet's text is shorter.
- **Maintenance reminders** (**Scooter › Maintenance › Reminders**, off until you turn them on): add reminders after a distance, a time or whichever comes first, from suggested tasks or your own words, then **Mark done** or **Snooze** them. Distance counts from the odometer readings the scooter already reports, and nothing is sent to the scooter. A due reminder puts a red dot on the Scooter tab and, with **Notify me**, posts one quiet notification; for time reminders Android runs one short check about once a day, for which Volt declares Android's no-prompt permission to keep that check after a restart. Where a NAVEE manual states a schedule (for example the GT3 and ST3 series, but not the UT5 MAX), the page lists its intervals with the manual and page, and **Add** turns one into a reminder.
- **Arrange the Scooter tab:** tap the pencil beside the **Scooter** title to reorder its sections and settings, hide any of them (with **Undo**), add them back or **Reset**. Each scooter keeps its own arrangement, and hiding never changes a setting on the scooter. While something is hidden, the tab ends with, for example, **3 settings hidden · Edit**, and search still finds hidden settings, marked **Hidden**. On wide screens the two columns now balance by their number of rows.
- **Spanish (beta):** Volt's first translation. With the phone set to Spanish, Volt shows Spanish, and **More › App preferences › Language** (on Android 13 and later, also Android Settings) can switch Volt alone back to English. The **Language** row now sits with Units and Text size and shows the current language under its name. Its sheet lists the languages still in progress, greyed out, and has **Report a translation error** and **Request a language** buttons that open an email draft with nothing attached; reports and diagnostics stay in English.
- **Portuguese (Portugal) (beta):** Volt's second translation, from the same translation council. With the phone set to Portuguese (Portugal), Volt shows European Portuguese, and **More › App preferences › Language** can switch Volt alone back to English.
- **Portuguese (Brazil) (beta):** with the phone set to Portuguese (Brazil), Volt shows Brazilian Portuguese instead of the Portugal text, and **More › App preferences › Language** can switch Volt alone back to English.
- **Swedish, German, French and Italian (beta):** from the same translation council. With the phone set to one of them, Volt shows that language, and **More › App preferences › Language** can switch Volt alone back to English. Every shipped language has every string translated, with none left in English.
- **Ride recorder card:** tap anywhere on the card to start a ride, and it now starts right there on Home instead of switching to Rides. The card shows **Starting…** at once, and a start that can't happen says why (for example **Connect first**). It can now be one row tall at half width, where its label steps down from **Record ride** to **Record** to the disc alone.
- **More → Updates:** **Check for updates** moves out of About & permissions into its own section in the More menu, above the version line, beside a new **Automatically check for updates** switch. It is off by default. When on, Volt asks GitHub once a day in the background, with the same single request as the manual check, and posts a quiet notification once for each newer release; tapping it opens the update check. Volt declares Android's no-prompt network-state permission for this job.
- **Rides › ride details** has one **Export ride data** button instead of Export CSV, Export JSON and Export phone data. It opens a sheet with a checkbox for each of the ride's files: Sensor CSV and Analysis JSON, and for a ride with phone data Route CSV, GPX, Phone raw CSV, Motion raw CSV and Scooter and phone JSON (formerly All (JSON)). Files that can't be made now are greyed out with the reason. One checked file opens Android's Save dialog as before; several open Android's folder picker once and Volt saves each file there under its usual name, keeping no access to the folder. The sheet remembers your choice. Every file is byte for byte what the old buttons saved. Ride auto-save saves the sheet's Everything in one JSON (below).
- A ride now also ends on its own when the phone stays connected to a parked scooter. A connected phone keeps the scooter from switching itself off, so the link never dropped and the ride kept recording. Once the scooter has shown no movement for 10 minutes (no speed above 0, no driving status, no odometer or trip going up; a scooter that stops reporting speed counts as still), Volt saves the ride. Stops at traffic lights are shorter, and walking the scooter, even at 0.2 km/h in walk mode, counts as movement. The **Ride saved automatically** notice says **No movement for 10 minutes** with the time of the last movement, which the saved ride shows as its end, so the idle minutes don't count. A Bluetooth blip of up to a minute (the scooter reconnecting on its own) doesn't restart the 10 minutes. **End rides automatically** turns it off too. No scooter command is sent. See [ride auto-end](docs/validation/ride-auto-stop.md#no-motion-while-connected).
- **Rides › Phone sensors** no longer asks whether the phone is mounted or in a pocket. The choice only labelled phone recordings; nothing read it. New phone recordings leave the placement out, and their JSON export gives `"placement": null`. Rides recorded earlier keep their placement in their files and exports, and older backups still restore. Phone & route's motion caption now reads, for example, **1,200 motion samples** for every ride, without **Mounted** or **Pocket**.
- A ride now ends on its own when you switch the scooter off or walk away from it, not only after a clean stop. If the scooter goes quiet at walking pace or a stop, Volt saves the ride about 1 minute later; at riding speed, or if the phone's own Bluetooth is switched off, after 5 minutes. A reconnect inside that time keeps the same ride. The **Ride saved automatically** notice names the reason and the time of the scooter's last reading, which the saved ride shows as its end. The switch is now called **End rides automatically** (More › App preferences) and covers both cases. No scooter command or connection step changed. See [ride auto-end](docs/validation/ride-auto-stop.md#went-quiet-switched-off-or-out-of-range).
- **Kick-start speed** can now be tried lower as an experiment where the official NAVEE app offers only 3–5 km/h because of the scooter's region, such as on a European GT5 Max, on 2504–2506 models and on a UT5 MAX whose serial number is from outside the US, China or Russia. Scooter settings still offer 3–5 km/h there; **More › Experimental controls** now also lists Kick-start speed with Standing start, 1, 2 and 3 km/h, with the usual try, read-back and Set back. Choosing below 3 km/h says first that some scooters then wake up stuck in P after a lock or unlock until restarted, and that 3 km/h fixes it; the user guide's Troubleshooting says the same. Where the official app hides kick-start outside that region, the try now offers Standing start to 3 km/h instead of 3–5 km/h. Kick-start is the speed at which the motor starts helping; nothing that raises speed changed. A kick-start try kept before this version can't be set back; choose a value and try again.
- **Auto-save rides:** **More → Data & history** has a new **Ride auto-save** group: one switch, **Auto-save rides**, off by default, and a **Folder** row. Turning it on asks for a folder through Android's folder picker; the **Folder** row shows where files go (such as `Download/VoltRides`) and changes it. A new folder applies to rides saved from then on; files already saved stay where they are. After every ride you end (Stop in Volt or in the notification, the automatic end for parked rides, or a ride stopped after Volt restarted), Volt saves one file there with no prompt, `ride-<id>-everything.json`: the same **Everything in one JSON** the ride's **Export ride data** sheet saves, with the ride's scooter data and, when it has them, its phone GPS and motion recordings. Files are written under a hidden name and then renamed; a copy that is already there is left alone, a changed one is replaced, and Volt never makes a `(1)` copy. Older rides aren't copied. If the folder is gone or a write fails, the ride stays saved in Volt and waits: Volt tries again after your next ride, when it opens and when you choose the folder again (tap **Folder**). The **Folder** row shows what went wrong, and while Volt is in the background it posts one notification for that problem. The switch travels in an app backup, but the folder doesn't: on a restored phone the **Folder** row says **Choose a folder to start saving** and rides wait until you do. Turning it off releases Volt's access to the folder and forgets the rides still waiting; the **Folder** row stays in place, greyed out. A copy in progress keeps Volt running until it finishes, and backup and restore wait for it. Earlier test builds had two switches (Route CSV and ride JSON): if either was on, auto-save is on, in the same folder, and rides still waiting are saved as Everything files. A backup from those builds with either switch on restores it on. Files they already saved stay in the folder untouched. A backup from this version restored into one of those builds turns on its ride JSON switch when auto-save was on. See [Ride exports](docs/recording-reference.md#auto-save-rides).
- UT5 MAX high-speed charges: once Volt has watched about six minutes of the charger's taper, and while the current is still falling at the pace that taper sets, the time to full comes from that charge's own measured taper instead of switching between saved charges and the built-in curve as the battery percentage steps. In replays of the owner's charges this cut source switches from 9 to 5 and, on a charge whose taper was slower than usual, ended a late shortfall of up to 10 minutes; the last 15 minutes can now read up to about a minute short. The label shows **High-speed reference** instead of **From N past charges** during that time, unless a lower charge limit's time comes from saved charges. If the current levels off, only creeps down in small steps after its decay stops, or drops suddenly (as when a charger steps down), the estimate goes back to saved charges and the built-in curve: from the first reading of a drop faster than a decay with a 4-minute time constant and of at least 0.08 A between readings (for example 4.3 to 2.5 A within about 90 seconds), otherwise within about three minutes. A smaller fall between readings is treated as reading noise, so noise of about ±0.03 A mostly no longer hands the estimate back near the end of the taper. That 0.08 A includes the taper's own fall between readings, so there a single reading about 0.06 A low, or larger noise, still can, for about three minutes each time. A slower drop, one hidden in a gap of a couple of minutes in readings, or one that began just before those six minutes were up can keep the charge's own taper through the drop and for up to about 2 minutes after it. A steady drop below about 2 A that is faster than a 4-minute decay but falls less than 0.08 A between readings (for example 1.8 to 1.0 A over about 2 minutes, or 1.2 to 0.9 A over 50-60 seconds) is treated like reading noise: the charge's own taper holds through it and for up to about 3 minutes after it. In constructed test profiles, which are examples rather than limits, the time shown can then read far short: enough to put a start set from it past Charge done by's buffer, where saved charges stayed inside it, by about 26 minutes for a slower drop (about 45 when an even slower decay follows it), about 22 for a drop in small steps, about 31 for a drop taken as reading noise when a much slower decay follows it (about 25 before the drop), about 31 for the early drop, up to about 65 in the minutes before a creep is recognized, and up to about 44 in the decay just before a later stop, drop or slowdown, which no estimate can see coming. Charge done by no longer uses that shorter time where saved charges still match the charge (below). A taper slower than the model can show (one that would read more than a quarter short) never takes over before its last minute. While the current keeps its recent pace, the time shown is at most a quarter short (up to about 14 minutes, inside Charge done by's 20-minute buffer); a taper that keeps slowing down can read shorter: in constructed profiles, about half short (a start set from it about 14 minutes past Charge done by's buffer, where saved charges stayed inside it), and at the fastest slowing tried two-thirds short (about 56 minutes past, where saved charges were about 36 past). The owner's recorded tapers stayed close to the model's shape (within 1.12 times its time constant, and never falling faster than a decay with a 5.6-minute one), showed none of these cases, and the checks that hand back to saved charges change none of their replayed estimates. First estimates are unchanged. Once the charge's own taper takes over, the time shown to a lower charge limit, including one from saved charges, is never longer than the time to 100%; that can shorten a limit very close to 100% by up to about 2 minutes (at 99% in those replays), and otherwise it is unchanged. While the charge's own taper sets the time shown, **Charge done by** plans with saved charges' time instead when they match the charge, or did within the last few minutes, and take longer (at a lower limit, their time to that limit, even where the time shown is capped at the time to 100%), because the own taper can take up to about three minutes to notice that a decay has stopped and Charge done by sets its start only once. In replays of the owner's charges this starts Charge done by up to 4 minutes earlier (1 minute at the median, on 459 of 1,532 own-taper samples at a 100% limit, and up to 2 minutes on 18 samples at 99%), never later; at 95% and lower limits it is unchanged, and the smallest margin over those charges is unchanged. In the constructed profiles, of about 8,300 samples where a start set from the time shown was past the buffer while saved charges or the built-in curve stayed inside it, 15 still are (about 4 minutes past, where no saved charge matched and the built-in curve was longer; other constructed profiles reach about 8); without saved charges that match or recently matched, Charge done by uses the time shown, as before, even where the built-in curve is longer. New predictions are recorded as estimator `ut5-fast-taper-v8`. See [high-speed voltage/current estimates](docs/validation/fast-charge-taper.md#v8-the-charges-own-taper).
- **Traction control** is now an ordinary control (Scooter settings, with Off asking first) on every model whose official NAVEE app shows it, starting with the GT3 Max, instead of only on the UT5 MAX and the 2547/2585, 2619/2620/2646 and 2701/2745 models. An owner's recording showed the official app sending it from a GT3 Max's settings, and Volt's Experimental tries worked there. The official app shows it on every model with its More screen except 2314, 2417, 2422, 2573 and 2634; those, 2504–2506 and models without that screen (such as the N65i) can still try it from Experimental controls. It shows **Untested here** except on the ST3 Pro, where owners verified it. Because most models now offer it, traction control moves to the top of Experimental controls where it is still listed (for example on the N65i, ahead of kick-start speed and turn signal sound).
- A build made from the source rather than downloaded from a release now names its commit in its version, for example **Volt 1.11.1-dev+abc1234** in More › About, Android's App info and reports (with **-dirty** when built from uncommitted changes), so it's no longer mistaken for the release it's based on. Check for updates treats it as that release: it offers newer releases but never the same one. Release builds (`VOLT_RELEASE=1 bash build.sh`) keep the plain version and refuse uncommitted changes. A source ZIP is marked **-dev** without a commit, even when unpacked inside another git repository.
- Proximity unlock: some scooters, such as the GT3 Max, restart their Bluetooth right after proximity unlock is turned on. Volt used to call that change cancelled even when the scooter took it. It now says the scooter may have restarted Bluetooth (or that the connection dropped), reconnects, and from the first reading confirms the change or says it wasn't confirmed (also if the scooter doesn't come back within a minute); report diagnostics record the reading. A sent change that loses its connection with no reconnect to follow, such as when Bluetooth is turned off, now says it wasn't confirmed instead of cancelled. When proximity unlock is on but this phone isn't paired, or a pairing attempt ends without pairing, the Proximity section says so and offers to pair again or turn proximity unlock off. Turning it off no longer waits for a PIN read. Volt never turns proximity unlock off by itself.
- **Maximum speed** and **Kick-start speed** now follow the official NAVEE app's region rules on every model, instead of offering every region's choices. Maximum speed appears only when the scooter's serial number is from the US, China or Russia, and kick-start speeds below 3 km/h (Standing start, 1 and 2 km/h) only there too; elsewhere, and on 2504–2506 models, kick-start offers 3–5 km/h. A Spanish GT3 Max acknowledged those changes but kept its old values, so it now shows what its official app shows instead of **Unconfirmed here**. A scooter already set below 3 km/h shows that speed and can be moved to 3–5 km/h, and a Maximum speed tile Volt put on Home earlier is swapped for a control the scooter offers. A US UT5 MAX is unchanged, and every other control keeps its current choices (cruise control stays on the European GT5 Max).
- NAVEE debugger: on Android 11 and older, recordings now read each log line with the app that wrote it, as Android records it, and keep only NAVEE's, as owner setup already does. Following NAVEE's process could occasionally take in another app's lines when Android reused NAVEE's process number. Lines another app writes under NAVEE's name are dropped on the phone, so they're never kept or sent and can't hold back NAVEE's own; when they're all that arrives, the status line says another app is writing under NAVEE's name and its lines are ignored.
- Computer setup helper (`setup/capture-owner.py`): it now accepts only log lines Android records as written by NAVEE itself, as the setup page and the app already do, so another app logging under NAVEE's name can't hand it a fake owner identity. On Android 11 and older, which can't filter by app, it reads each line with the app that wrote it and keeps only NAVEE's. Like the other two routes, it now supports only the phone's main Android user and stops before changing anything if NAVEE is also installed in a work profile or another user. If the phone refuses the log read, it says it couldn't read NAVEE's log instead of reporting that nothing arrived.
- **Charge done by** and **Scheduled charging** keep seeing the scooter between Volt's background readings (every 15 seconds while Volt is out of sight). A schedule set on the scooter no longer seems to switch off and on, and the live charging card no longer briefly says **Estimating time left** just before a reading. Volt still sends schedule changes only right after a fresh reading.
- With **Background connection** on, the connection notice now stays **Scooter connected** while Volt is out of sight, instead of switching to the Bluetooth message for a few seconds between Volt's background readings.
- **Rides** also opens fast after Android has closed Volt. Volt now keeps a small summary of each finished ride on the phone, so the list doesn't reread every ride after a restart. The summaries stay out of backups, and Volt rebuilds them when needed.
- **Rides:** a ride that ended on its own counts its time only up to the scooter's last reading, in the list, ride details' **Duration** and the compare sheet, so the quiet wait before it ended no longer adds to it.
- **Home › Reading tiles:** when the last row isn't full, as with three readings in two columns on an unfolded phone, the last tile spans the rest of the row instead of leaving an empty square. Reorder the readings in the widget editor to choose which one.
- **Wide screens with large text** now use the phone layout, so long words no longer break in the middle of narrow columns. A 725 dp unfolded phone switches to it from about 1.12× text; a wider screen keeps two columns longer. With two columns, a **More** list row whose longest word doesn't fit now sets its icon aside, and if a word still doesn't fit, More switches to one column, so its titles never break mid-word in any language. The gap between the columns stays centred, where a folding phone's hinge is.
- **Narrow labels** on status lines, the wide-screen side rail, Quick access, dashboard captions and the lock switch now step down to a shorter word and then an icon, instead of shrinking to tiny text, breaking a word or ending in an ellipsis. Screen readers still hear the full label, and English looks the same wherever it already fit.
- **Wording:** owner-approved English fixes across the app: plainer refusals and messages, correct singulars such as **1 fix** and **1 recording stored**, one term for each idea, and the **End rides automatically** caption now names the 10-minute no-movement rule. The Scooter tab's section for the Maximum speed setting is now called **Maximum speed** instead of Top speed, which now always means a measured speed, as in Rides.

## 1.11.1 — 2026-11-02

- Owner setup now works on Android 11 and older, from both the setup page and the app's **Use Shizuku on this phone** (which needs Android 11). Their log reader can't filter by app, so capture failed there. It now reads each log line with the app that wrote it, as Android records it, and keeps only NAVEE's. If the phone refuses the read or the read fails partway, both say Volt couldn't read NAVEE's log, instead of reporting that nothing arrived.
- Battery alerts: Volt now spaces its notification updates, so the burst when an alert fires no longer loses the alarm's **Stop** button. Android limits how quickly an app may update its notifications. When an alert fired while Volt's connection notice was also changing, Android could drop the update that added Stop, and the shade could keep showing an older alert. Swiping a sounding alert away now also stays dismissed.
- NAVEE debugger: phones on Android 11 and older are now recorded. Their log reader can't filter by app, so recordings came back empty; the debugger now follows NAVEE's own process instead, after checking it really belongs to NAVEE, and keeps following it if NAVEE restarts.
- NAVEE debugger: while recording, a status line says whether NAVEE's Bluetooth lines are arriving and, if not, why and what to try: NAVEE's log setting didn't take, the phone's log reader is refusing the request, another app is using NAVEE's name, the phone isn't keeping app logs, or NAVEE isn't running or isn't writing logs the page can read. A review with no NAVEE lines repeats the last finding. A capture that can't be sent or copied now names the field to fix, or says there are no NAVEE lines, instead of a general "details are missing" message.

## 1.11.0 — 2026-10-30

- **Battery alerts** (Scooter › Battery) for scooters without a charge limit setting, such as the GT3 Max: a **Charge alert** when charging reaches a level you choose (50–100%, or Full, which also counts a charge that stops at 99%) and a **Low battery alert** below a level you choose (5–50%). Pick **Notify me**, **Alarm sound** (your alarm sound for up to a minute, with Stop), or both; everything starts off. Alerts stay on for every later charge until you turn them off, and alert once per charge. While a charge alert waits, Volt stays connected in the background with a notification showing the battery level (for example **42% now · alert at 80%**), for up to 12 hours; if the connection is lost it says the alert is paused. The low battery alert works only while Volt is already connected. Nothing leaves your phone, and the UT5 MAX, which has its own charge limit, doesn't show these rows.
- GT3 Max: Top speed and Kick-start speed now say **Unconfirmed here**. An owner's scooter accepted changes to both but kept its old value (top speed stayed 32 km/h, kick-start stayed 3). They stay available in case the scooter needs conditions Volt can't see, until a report shows a change kept.
- Drive mode no longer flickers on scooters whose settings read carries another value in the mode's place, such as the GT3 Max, where it alternated between the real mode and 3. Volt now follows the scooter's live home report for the mode, as the official app does; the settings byte stays in diagnostics as its own reading. The GT3 Max's modes are named Drive, Sport and Walk, from an owner's report.
- The lock switch moves the moment you tap or slide it, once Volt is connected, instead of waiting for the scooter. A tap made in the first moments after connecting, while the scooter is still sending its first readings or Volt is finishing an automatic setting, is now kept and sent as soon as the scooter accepts it, instead of being silently ignored. If the scooter refuses, doesn't confirm, or isn't ready within a few seconds, the switch goes back with a short message and a distinct vibration. Locking still waits for the scooter to report it is standing still.

## 1.10.0 — 2026-10-28

- If Scheduled charging or Charge done by passes its start time and the battery hasn't charged, Volt now says so, with the time and battery level, and offers to turn the schedule off so charging starts now. This includes a schedule whose On confirmation was lost but which the scooter applied. Out of sight, it posts one notification. Report diagnostics now include the schedule's times, battery levels and outcome, with no identifying details.
- UT5 MAX: **Test scheduled charging** (Scooter › Battery) checks the scooter's clock and schedule while it charges. Volt pauses charging, sets the scooter to resume about 2 minutes later, and watches for the pause and the resume (about 3–5 minutes). It then reports whether charging resumed on time, early or late, or never paused or resumed, and always ends with Scheduled charging off and your Charge start time restored. Report diagnostics include the last test's time, result, measured offset in seconds and whether charging paused.

## 1.9.0 — 2026-10-28

- UT5 MAX high-speed charges: when the charger reaches its voltage limit at a different battery percentage than Volt's saved charges, the time to full now comes from pack voltage and charging current instead of the live rate, which in the charger's taper read 2-3 times too short (10 minutes with 27 left, in an owner's charge from 91%). The taper's pace is refined from the charge itself after a few minutes, and a personal estimate no longer flickers to a fallback for a moment when the battery percentage steps. Saved finishing curves also check pack voltage before matching. New predictions are recorded as estimator `ut5-fast-taper-v7`; standard-charger estimates are unchanged. See [high-speed voltage/current estimates](docs/validation/fast-charge-taper.md).
- Charge done by now uses the displayed standard-charger estimate plus the existing 20-minute buffer, instead of adding the buffer to a second, more pessimistic estimate. Existing scooter schedules stay as programmed until explicitly changed.
- Recognize and picture the GT3 Max (Model ID 24182) from an owner's report. Its controls keep their existing compatibility rules; this report did not test settings changes.
- Include battery temperature in diagnostic exports; the degree symbol previously caused it to be omitted.
- Keep unknown current/temperature sign flags in diagnostics without letting them overwrite a known sign. Sensor timestamps and inline negative signs are preserved.
- Owner file setup helper: if browser privacy settings block site storage, the page now explains how to allow it instead of failing to start or offering a recovery that cannot run. New captures stay disabled until storage is allowed, because the helper needs its temporary recovery record.
- Fix the NAVEE debugger's Send and Download buttons becoming unresponsive if browser privacy settings block a storage-related check. Completed recordings can still be saved or sent, and blocked browser checks show guidance instead of crashing the page.

## 1.8.1 — 2026-10-26

- ST3 Pro (Model ID 23452): a second owner's report verified dashboard units, turn signal sound and range estimate, so those rows no longer say **Untested here**, and traction control, which the official app doesn't map there, worked in three tries. Traction control is now an ordinary, verified control on the ST3 Pro instead of an Experimental controls try.
- When your scooter refuses an Experimental controls try, its sheet now says so plainly: the scooter answered with an error, so it most likely doesn't support that setting, and trying again usually gets the same answer. The button reads **Try again**.

## 1.8.0 — 2026-10-25

- A charge recording no longer ends the moment the charger stops by itself below 99%, as an overheating charger can. It waits up to 30 minutes, marked as a charger stop (the notification says so), and continues the same recording when charging resumes; time spent waiting doesn't count against the recording or its learned curve. Charge recordings shows how often and how long the charger stopped, and the export lists the stops as `charger_pauses`. A charger still off after 30 minutes ends the recording as before.
- A phone ride's elevation no longer drops back to its starting height after a GPS dropout, such as under an overpass or through a short tunnel, which broke the elevation chart and painted false steep grades on the map. The route still splits at the dropout, but elevation keeps the ride's own baseline: the barometer's, or GPS height's when there is no barometer reading, as an owner reported.
- Color a ride's route power from 0 to that ride's own peak, rounded up to 500 W (at least 1,000 W), instead of a fixed 2,000 W that turned a dual-motor ride solid yellow. As with speed, a lone spike doesn't stretch the scale; the legend shows the top.
- Name the XT5 Pro (Model ID 24162), from an owner's compatibility report, and stop asking its owners for one. Its drive modes read WALK, DRIVE and SPORT (codes 11, 2 and 3, a full cycle the owner reported). Its controls are not verified; they follow the official app's map for its model group as before.
- Report emails can carry a diagnostics file. **More → Report an issue** and the compatibility checker's **Email to Volt** now end on a short **Email Volt** sheet with **Include diagnostics**, ticked unless you unticked it last time: it attaches `volt-diagnostics.json` with Volt's and Android's versions, your phone model, the finished check's report if there is one, recent connection events, recent control changes and their outcomes, and the current readings. It never holds your owner key, PIN, serial, scooter address, location or names. **Preview** shows the exact file. Untick it to send the email as before.
- Volt now keeps a control log on the phone, always on, like its connection log: each change, Try and Set back with the value sent, what the scooter answered (accepted, rejected with its code, no answer, or read back as that value, another value or unconfirmed) and how long it took, changes Volt refused before sending with the reason, and readings outside your model's choices (such as a Top speed of 0). It keeps about the last 1,000 events, is never backed up, and leaves the phone only in a report email you send with diagnostics included.
- An ST3 Pro owner's compatibility report (Model ID 23452, US) confirmed the model, so its owners are no longer asked for one.
- Experimental controls also list a control Volt hasn't mapped for your model (it can't tell whether the official app offers it there), when your scooter reports it. On the ST3 Pro, which reports traction control on, and on Group S models and the GT5 Max, traction control can now be tried.

## 1.7.0 — 2026-10-23

- The browser setup site (pairscooter.jjricks.com) now names the two common USB failures instead of one generic message: another program, usually a computer ADB server still running after `adb devices`, holding the phone (run `adb kill-server`), and a browser that may not open the phone (Linux udev rules, or a Snap or Flatpak sandbox). It also lets you choose again after picking the wrong phone during recovery.
- Offer the custom speed cap in **Experimental controls** on models whose official app hides it, such as the UT5 Ultra X and the GT5 Max: Off or 8–32 km/h, the official app's widest cap range. A cap only lowers speed below your Top speed, every try is read back, and **Set back** restores your previous setting. Top speed, the drive-mode cap and overspeed control are still never added.
- Experimental controls tries are now saved on the phone and sent with your compatibility report: each try reads the current value, saves a record, sends one change, reads it back and asks **Did you see it change?** (**Yes**, **No**, **Skip**). The record keeps the control, the value before and the value tried, the result, your answer and whether you kept it, and goes in the checker's report and **Email to Volt** draft (no serial, address, owner key, PIN, names or times of day). Records stay until a report you share, email or save includes them (a saved report once its file is written; a later **Set back** waits for the next report), or until **Clear try results**, at most 20.
- A try interrupted by a dropped connection or by Volt closing is never finished on its own: it shows as **Unfinished try** on the Scooter page and in Experimental controls, and **Review** offers **Restore**, **Keep** or **Dismiss**. **Set back** also works after Volt restarts. A try that was sent but never confirmed is never called **No change seen** or **Not sent**.
- Move the compatibility checker's **Try a setting** into Experimental controls as **Help verify**: dashboard units, tail light, turn signal sound, automatic lights and range estimate, where the official app offers them for your model but Volt hasn't tested them there. Their Scooter settings rows are unchanged. The checker still reviews unfinished tests, including ones from earlier versions.
- Mark cruise control verified on the GT5 Max (Model ID 25462): its owner reports it works, though the official app hides it there by region. The row no longer says **Untested here**; the GT5 Max's other controls still do.
- Bundle an XT5 Ultra photo, ready for its Model ID. Until a compatibility report brings that ID, it shows only when an owner answers **Which scooter is this?** with XT5 Ultra.
- Name GT5 Max drive-mode code 5 SPORT as well as 3: an owner's Sport reading alternates between them, so it no longer flickers to **5 (raw)**. The N65i, assumed to match the GT5 Max, follows.
- The computer (ADB) setup checklist now includes the extracted Volt source, which holds `setup/capture-owner.py`, and the capture step says to run the command from that folder, as an owner suggested.
- Name and picture the UT5 Ultra X (Model ID 25852), from an owner's compatibility report. Its controls are not verified; they follow the official app's map for its model group as before. Volt now has a report for it, so its owners aren't asked for one.
- Line up **Back up & restore** with the other rows in More's menu on wide and unfolded screens; its icon and title no longer sit further left.
- On models other than the UT5 MAX, a long Charge start value such as **Not scheduled** moves under its label with the **Untested here** caption, like other long values, instead of staying beside the label.

## 1.6.0 — 2026-10-23

- Name N65i drive modes WALK, DRIVE and SPORT (codes 11, 2 and 3), assuming they match the GT5 Max until an N65i owner reports otherwise.
- Try controls the official app doesn't offer for your model in **More → Experimental controls**. On an identified model it lists any of kick-start speed (including Standing start), cruise control, traction control, tail light, automatic lights, turn signal sound, the three assists and prompt sound that the official app hides for it, most likely to work first; the UT5 MAX keeps its Lab controls. Everything the official app offers stays in Scooter settings as before. Each row says **Untested on your model** until you try it, then **Worked here**, **No change seen** or **Refused by scooter** from what the scooter reads back, and **Set back** returns the earlier value in one tap. A try needs the scooter stopped, unlocked and connected as the owner, with nothing else changing or recording. Speed limits, charging, the lock, PIN, proximity unlock, the clock and firmware are never added there. When the scooter accepts a try but keeps its value, Volt says so and stays connected.
- Redesign Experimental controls (formerly Firmware lab) in Volt's style: one card per group, a Try sheet with the current value, radio choices and the result, a single note when something holds every control, and labels that shorten instead of clipping at large text sizes.
- Fit Home to the scooter's model. A new dashboard's Setting tiles swap a control the official app doesn't offer that model for one it does: the GT5 Max gets Top speed and Cruise control, since its official app has no scheduled charging. Tiles you chose yourself never change. GT5 Max drive modes read WALK, DRIVE and SPORT (codes 11, 2 and 3, from an owner's report). A Top speed or other choice the scooter reports outside its model's choices shows "—" instead of a number.
- Remember which model you said a scooter is. Your answer to **Which scooter is this?**, in a report or under **More → My scooters → Edit scooter → Which model is it?**, gives a scooter Volt can't identify yet that model's name (unless you renamed it) and its photo, when Volt has one. It never changes which controls Volt offers, and Volt's own identification always wins. **Change model** picks another; **Not sure** clears it. Backups of Scooters carry it.
- Name and picture the GT5 Max (Model ID 25462), from an owner's compatibility report. Its controls are not verified; they follow the official app's map for its model group as before. Volt now has a report for it, so its owners aren't asked for one.
- While the check runs, **Help Volt support this scooter** asks which scooter it is: search NAVEE's models or type a name. It then offers an optional, skippable step to name each drive mode. You press the scooter's own mode button, and Volt only watches the mode it reports, so it never changes a setting. **Volt couldn't connect to this scooter** asks for the model too. The answers travel in the email as owner notes, so you no longer type the model name into the message.
- Simplify USB pairing into one focused card per step, with expandable help and the same explicit access and capture approvals.
- Recommend Chrome + USB and select it by default when adding a scooter or starting setup; retain routes already chosen in an unfinished setup.
- Keep the backup password field visible above the on-screen keyboard.
- Add **Report an issue** to More, under the version line. It opens your email app with a draft to volt-reports@jjricks.com. The draft holds a prompt for you to fill in, then Volt's version, your Android version and phone model, and the selected scooter's model name. Nothing is sent until you send it.
- Put **Email to Volt** right under **Run again** in the compatibility checker, so a finished check no longer needs a scroll to the preview. It asks **Which scooter is this?** and offers the optional drive-mode step, like the offer for unreported models. Then your email app opens with the report addressed to volt-reports@jjricks.com. The preview's **Share** still opens Android's share sheet.
- Name and picture the ST3 Pro (Model ID 23452, the German-market model in the protocol reference Volt credits). Its controls are not verified, and it still gets the offer to share a compatibility report.
- After connecting to a model Volt has no compatibility report for, offer once to help: one tap runs the 30-second read-only check, and your email app opens with the redacted report addressed to volt-reports@jjricks.com, so you can read it before sending. **Not now** asks again after three days; **Don't ask again** ends the offer for that model. Volt ships the list of models it already has reports for. If a scooter that has never connected fails twice, Volt offers to email its redacted connection details the same way. Both emails ask for the model name, which scooters do not report.
- Recognize the N65i (Model ID 22131): My scooters names it, Home and My scooters show its photo, and its compatibility check accepts its ten-byte settings read. Controls a tester confirmed on a parked N65i (lock, display units, headlight, auto light sensor) no longer say **Untested here**; its other mapped controls still do.
- Replace Volt's old default name **My UT5 MAX** on a scooter identified as another model, the first time it connects. New Shizuku owner captures start with Volt's default name, so the model name replaces it.
- Add **Check for updates** to More → About & permissions. It runs only when you tap it: the first time, Volt explains that GitHub sees your IP address and Volt version, and asks before any request. It then compares the latest GitHub release with this version and offers **Open release page**. Volt never downloads or installs anything itself.
- Connect to the N65i. Its replies leave the leading 0x55 out of their checksum, so Volt discarded every one, including the owner-check success, and stayed on **Checking owner identity** until it timed out. Volt now accepts either checksum style, fixed per connection by the first valid reply, and finishes connecting with the N65i's shorter settings read. The UT5 MAX handshake is unchanged. Connection activity now notes when a reply is ignored.
- Reopen Rides instantly on wide screens with a long ride selected. A finished ride's chart preview now comes from the analysis cache instead of replaying its whole recording on the main thread every time the tab is shown; the first view of a ride after Volt starts is unchanged.

## 1.5.0 — 2026-10-22

- New Android app ID: `com.jjricks.volt` replaces `local.navee.offlinelock`. Android treats this as a different app, so it installs beside Volt 1.4.x instead of updating it. To move: in the old app, More → About & permissions → Your data → Back up & restore → Back up (everything selected). In the new app, choose **Restore Volt backup** on the welcome screen, check your scooters, rides and charges, then uninstall the old app. Grant permissions again; Bluetooth pairing belongs to the phone and carries over.
- The APK is now `volt.apk`. Legacy owner setup files and backup formats still import.
- Make uncertain UT5 MAX standard-charger estimates to full more conservative, while preserving voltage matching and the final taper.
- Prevent shorter percentage-only charge history from overriding uncertain early full-time estimates; preserve existing lower-cutoff calculations.
- Wait for automatic charger identification or manual selection before enabling Charge done by during UT5 MAX charging.
- Increase the Charge done by scheduling buffer from ten to twenty minutes for newly enabled or explicitly updated plans.
- Estimate UT5 MAX standard-charger time below 89% from pack voltage, live current and charge age, instead of the battery percentage alone. The gauge's late catch-up and the charger's first-hour current decline no longer make early estimates, especially for lower limits such as 80%, optimistic.
- Give Charge done by a separate cautious estimate (more charge still needed than the gauge's observed catch-up implies, strongest observed current decline, longest observed finish) before its twenty-minute buffer; the dashboard shows the most likely time.
- Track when charging starts, or infer it from about ten minutes of current readings, without saving anything.
- Record new predictions as estimator `ut5-stock-pack-v6`; preserve earlier recordings and saved predictions.
- Offer to measure a UT5 MAX standard charge for up to ten minutes before arming Charge done by when Volt did not see the charge begin. Volt asks first, stays connected with a notification offering **Schedule now**, then arms the existing one-shot schedule with the charge's inferred age. If measuring cannot finish, it falls back to the cautious plan or explains why nothing was set.
- Keep a charge recording open through a pause that Volt's own charging schedule creates, marking the paused interval in the journal and export (`schedule_pauses`) so a scheduled charge can be recorded end to end.
- Show the last confirmed lock state while disconnected or reconnecting, clearly marked as last known.
- Move the compatibility checker into Developer options; keep unfinished test recovery accessible.
- Put Back up & restore directly in More, replacing the separate owner-only export. New backups include all saved app data by default and clearly identify partial selections.
- Make full backup restore prominent during onboarding. Older owner setup files import through the same restore flow with an explicit scooter-access-only notice.
- Rename Capacity experiment to Usable ride energy; an untouched old default title follows the rename and custom titles are kept. It is not a battery-health test.
- Require 60 battery points across six rides before estimating, set aside rides whose gauge corrected itself mid-ride, and show a 90% range.
- Show charge per full gauge (Ah) and a charging check from completed charge recordings.
- Make Volt's learned range follow the battery gauge: energy per percentage point is learned across the gauge, so low-battery forecasts are no longer optimistic, and levels below any recorded ride are treated cautiously.
- Separate riding efficiency from battery energy; rides with a short recording gap now count toward energy per km.
- Show the learned forecast and its likely range in the Range estimate picker.

## 1.4.8 — 2026-10-21

- Refine the experimental UT5 MAX stock-charger time to full below 89% by matching pack voltage and charging current to earlier completed charges, reducing dependence on the displayed battery percentage.
- Keep the existing estimate from 89% through the final 99% taper, and retain the existing fast-charger and unknown-charger behavior. Incompatible readings fall back to the existing estimate.
- Record new predictions as estimator `ut5-stock-voltage-v4`, while preserving earlier saved predictions and recordings.
- Run public-repository CI on GitHub-hosted workers; keep disposable private workers restricted to private-repository runs.

## 1.4.7 — 2026-10-19

- Edit the Charge done by time without a connected scooter or charger; changes apply when next enabled.
- Editing the time while connected and active recalculates the scooter's start once, using a live estimate or the saved estimate during an unchanged scheduled pause.
- Preserve the manual Charge start time while done-by is active, and restore it when done-by is disabled without enabling scheduled charging.

## 1.4.6 — 2026-10-19

- Add **Charge done by** in Scooter settings and dashboard shortcuts. Use the current charge estimate plus a ten-minute buffer to save a one-time start on the scooter; no ongoing phone connection is needed.
- Remember confirmed charging schedules across reconnects and reconcile fresh completion or override evidence without automatically rearming them.
- Drag along recorded map routes to inspect readings, retaining the gesture when your finger leaves the line; keep off-route panning and two-finger zoom.
- Make the default Capacity experiment card one row shorter while preserving saved dashboard layouts.

## 1.4.5 — 2026-10-18

- Recover charge recording after a sustained, valid change in charging power instead of repeatedly rejecting readings against an old baseline. Isolated spikes remain excluded; discarded readings stay marked as a gap.
- Use one shared Y axis for estimated and observed finish times, and for estimated and actual countdowns. Keep both traces and their individual readouts without duplicate, clipped axis columns.
- Preserve existing recordings and their genuine missing intervals; this update does not invent historical samples.

## 1.4.4 — 2026-10-18

- Return default Reading tiles to Power, Temp and Health for compact screens. Existing saved dashboards keep their selected readings and layout.
- Add Capacity experiment below Record ride in folded and unfolded defaults, and refresh the unfolded website dashboard capture.
- Show Processing while the capacity estimate loads; keep a completed estimate visible during refreshes instead of briefly claiming there is not enough data.

## 1.4.3 — 2026-10-18

- Arrange the unfolded default with the scooter overview beside live readings, followed by full-width lock, settings and ride controls. Preserve the folded geometry and existing custom dashboards; add Charge limit to default readings on both screens.
- Refresh the unfolded website dashboard with the same sample readings and Charge limit; keep the phone screenshot’s three-reading example.
- Support two bounded, disposable CI workers so core and setup checks can run together.

## 1.4.2 — 2026-10-18

- Make switches clearer in both states, with solid Volt red for On and a brighter grey for Off.
- Align Quick access and Setting tiles fill, ripple and clipping corners across screen sizes.
- Inspect ride-map readings only near the route; tap elsewhere to dismiss them.
- Use a transparent lightning bolt for Android notification icons.
- Apply the selected range estimate consistently across current-value widgets and the Stats summary; identify stored scooter range separately.
- Show battery percentage consumed in each ride's overview.

## 1.4.1 — 2026-10-18

- Keep folded and unfolded dashboard positions and sizes independent, including when both use the same column count. Preserve both layouts in saved slots, exports, backups and Undo/Redo.

## 1.4.0 — 2026-10-17

- Add model-aware controls, local compatibility reports, read-only discovery, and guarded developer tests for mapped NAVEE scooters. Physical validation still covers the UT5 MAX only.
- Unify backup and restore with selectable categories, profile mapping, and recovery over damaged app data.
- Colour recorded ride routes by speed and optionally end parked rides after a lost connection.
- Start rides immediately with date, time and available drive mode; keep manual renaming afterward.
- Add automatic stock/high-speed charger selection and a provisional UT5 MAX fast-charge reference, with steadier reconnect/taper handling and matching learned curves.
- Require an explicit charger label when recording under Automatic; show which family estimates actually use.
- Fix battery-fill clipping, add lock-slider motion trails and a subtle charging glow, and improve narrow-screen map labels and enlarged-text settings.
- Simplify the homepage and alternate its lock/unlock demo, while retaining the repository link and non-affiliation notice.

- Recheck queued setting changes immediately before transmission, bound stalled guided-test preparation, and preserve outside changes during a test.
- Fix the homepage compatibility link hit area and add disposable CI workers with isolated retries and bounded cleanup.

## 1.3.1 — 2026-10-16

- Simplify **Scooter → Range estimate** to **Scooter's estimate** (default, following drive mode) and **Volt's estimate (learned)**. Remove the duplicate App preferences entry; keep existing quick-access shortcuts working offline.
- Grey out Volt's option until enough usable rides exist, with a brief explanation when tapped. Show a short introduction only on the first usable selection.
- Stream recorded rides for analysis to avoid temporary memory-limit failures. Distinguish checking, insufficient history and read failures; allow an immediate retry after a read error.
- Update an open picker when a ride finishes and guard against stale choices after history or scooter changes. Keep simulation separate from real ride learning.

Install over your existing Volt APK to preserve setup and recordings. Range learning remains local and experimental; the calculation and eligibility thresholds are unchanged. Volt is an independent community project, not affiliated with, endorsed by or sponsored by NAVEE.

## 1.3.0 — 2026-10-16

- Back up and restore complete ride recordings from Rides, including any recorded routes and phone motion, names and notes.
- Preview a safe merge: skip identical rides, retain local conflicts, and explicitly choose the destination scooter for unknown profiles. Validate archives and recover interrupted transfers before reopening the recording stores.
- Add an optional per-scooter Learned range source in App preferences. Use recent usable rides to refine Scooter overview, Your scooter and Battery overview, with the scooter's estimate as the fallback and default.
- Keep learning local to each scooter, rebuild estimates from restored rides, and preserve the original range in raw readings, generic widgets, charts and exports.

Install over your existing Volt APK to preserve setup and recordings. Ride-only backups are unencrypted and may contain private routes; the existing full app backup is password-protected. Learned range is a preliminary estimate for similar riding, not a capacity measurement or guaranteed distance. Volt is an independent community project, not affiliated with, endorsed by or sponsored by NAVEE.

## 1.2.4 — 2026-10-16

- Remove the clock/age footers from Scooter Overview and Reading tiles, including while connecting. Keep cached values muted and the disconnected header's Last seen time.

Install over your existing Volt APK to preserve setup and recordings. Volt is an independent community project, not affiliated with, endorsed by or sponsored by NAVEE.

## 1.2.3 — 2026-10-16

- Refine the UT5 MAX default charging estimate with a second observed finish and paired voltage/power matching for the long 99% stage. Keep the live-current bulk model and rated capacity.
- Let a completed charge learn from a sufficiently long, uninterrupted finishing segment after an earlier gap, without joining missing data or qualifying unreliable earlier intervals.
- Simplify charging on Home by removing estimate-source badges and the charger row; keep power, estimated time and meaningful unavailable/low-current states. Charger selection remains in Scooter settings and charge capture.
- Save the updated estimator version with future predictions; preserve existing recordings.

Install over your existing Volt APK to preserve setup and recordings. Charging estimates remain experimental; another physical charge will help validate the refinement. Volt is an independent community project, not affiliated with, endorsed by or sponsored by NAVEE.

## 1.2.2 — 2026-10-15

- Restore horizontal padding around the Lock bar's Connect and Cancel buttons, including after connection-state changes.

Install over the previous Volt APK to preserve setup and recordings. Volt is an independent community project, not affiliated with, endorsed by or sponsored by NAVEE.

## 1.2.1 — 2026-10-15

- Show charge recordings in one ride-style chart with colored category toggles, fullscreen, pinch zoom, panning and raw-sample inspection.
- Compare saved finish predictions against the observed finish on a shared scale. Show power, battery level and countdown by default, with voltage, current, temperature and saved charging limits available alongside them.
- Keep graph selections, zoom and inspected samples when opening or closing fullscreen; preserve missing-data gaps and older recordings.

Install over the previous Volt APK to preserve setup and recordings. Older charge recordings retain their saved readings; estimates are shown only when recorded. Volt is an independent community project, not affiliated with, endorsed by or sponsored by NAVEE.

## 1.2.0 — 2026-10-15

- Save charging-time predictions, estimator version and estimate sources with charge samples, including while recording in the background.
- Inspect saved charges with Time remaining and Predicted finish graphs, raw sample values and an observed-100% comparison when the finish was captured. Older recordings remain readable without invented historical estimates.
- Give direct-toggle setting tiles a power-button cue instead of a navigation arrow; keep arrows for settings that open another view.

Install over the previous Volt APK to preserve setup and recordings. Saved predictions are available for new charge samples; older recordings remain readable. Volt is an independent community project, not affiliated with, endorsed by or sponsored by NAVEE.

## 1.1.0 — 2026-10-15

- Improve UT5 MAX stock-charger time estimates by default, combining live charging current with an experimental recorded finishing curve. Personal recordings can refine estimates; other models and incompatible charging power keep the live-rate fallback.
- Simplify Home, Scooter, Rides, preferences and setup screens with concise labels, status chips, icons and tooltips. Keep stale-data ages, charging assumptions, capture consent and privacy choices visible where they matter.
- Keep charger choices unchanged when cancelling charge capture, restore Close after cancelling a backup export, and route dashboard layout imports to their own confirmation.
- Keep navigation labels and expanded ride charts usable with larger text sizes.
- Base low-speed ride-chart shading on wheel speed, and limit hatch drawing to the visible chart when zoomed.
- Keep lock-slider thumbs inside short or tall cards, preserve separate edit/resize touch targets in one-row widgets, and wrap reading tiles when their numbers need more space.
- Keep widget content stationary when entering edit mode and use the recorder’s icon-only action when a compact card cannot fit its label.

- New default Home for fresh installs, new scooter profiles and **Restore default widgets**: Scooter overview, Lock bar directly beneath it, Reading tiles, Setting tiles and Ride recorder. Existing dashboards and saved slots are unchanged.
- Add four widgets: **Lock bar** (one-row lock with Connect; connected, the slider is the card), **Scooter overview** (charge, range, photo, charge bar and readings), **Reading tiles** and **Setting tiles** (one to four small cards). Every earlier widget stays available in Add widget, and the All widgets example includes the new ones.
- The Home status line now shows the last-seen time (newer of the last connection and the newest reading); the separate "Last seen" line under the header is gone.
- While editing Home, card content dims behind solid, high-contrast editor handles. The change animates in a short staggered fade (handles first when leaving), reverses smoothly if toggled mid-way and applies instantly with system animations off. A card being moved or resized returns to full opacity until it is dropped.

Install over the previous Volt APK to preserve setup, dashboards, saved slots and recordings. Charging estimates remain experimental. Volt is an independent community project, not affiliated with, endorsed by or sponsored by NAVEE.

## 1.0.1 — 2026-10-15

- Keep an explicitly started charge recording alive through a temporary Bluetooth drop, retrying for up to five minutes while retaining its Stop notification and background protection.
- Resume the same recording only after the same scooter authenticates and supplies fresh charging readings. Mark missing intervals as gaps and exclude them from learned charging curves.
- Respect Stop, explicit Disconnect, profile changes, disabled Bluetooth, revoked permissions and the existing recording limits during recovery. Interrupted app processes do not silently resume capture.
- Retain a small private connection-event history across app restarts and include it in manually exported diagnostics, without recording owner credentials, PINs, Bluetooth addresses or packet contents in that history.

Upgrade over the previous APK to preserve setup and recordings. Recovery is tested with simulated faults; another real overnight charge is needed to validate physical Bluetooth recovery.

## 1.0.0 — 2026-10-14

- Use singular chart windows (1 minute/hour/day) and consistent Odo. abbreviation.
- Fit Trip overview, Readings and Charging values to short-card height, trimming noninteractive padding before reducing values within their existing readable limits. Keep scrolling when all readings cannot fit, and preserve saved card dimensions.
- Keep the first connection/disconnect haptics immediate while suppressing rapid repeats for five seconds after each drop. Preserve the quiet period across focus changes, and never replay suppressed events or delay Bluetooth.
- Include reproducible emulator-only Quick access and connection haptic regression checks in the repository, including dialog focus, preferences, guarded actions and lifecycle cancellation.

- Add a shared Basemap switch below ride maps and in map settings. Online tiles start off for new setups; first use explains the tile provider connection and requires consent. Preserve an existing explicit choice and keep recorded routes usable without tiles.
- Introduce the Volt project homepage and refresh the pairing site's independent-project notice.
- Simplify the README with quick installation steps and move detailed setup/build guidance into dedicated docs. Add clearer privacy, support, contribution and third-party notices.

Install over the previous project APK to preserve setup, dashboards and recordings. Volt is an independent community project, not affiliated with, endorsed by or sponsored by NAVEE. Experimental estimates, physical-device testing limits and preview setup-helper limits remain documented in VERIFICATION.txt.

## 0.13.0 — 2026-10-14

- Rename the app to Volt in the launcher, onboarding, About, notifications and user documentation. Keep the existing Android package, setup, saved data and repository identity.
- Give the dashboard equal left/right margins. Retain five-column layouts on narrow cover screens, fit compact lock text and editor controls, and preserve the saved placement instead of silently switching to two columns.
- Focus and select the ride name and show the keyboard when starting a recording.
- Expand ride maps into a full-screen view with zoom, route-color and reading controls. Keep a separate recenter button and preserve the inspected position and selection when opening or closing the expanded map.
- Make the Location permission row open Volt's Android app settings, with directions to Permissions → Location.
- Match the USB setup and recovery website to Volt's dark/red theme, rounded controls and locally bundled Saira fonts.
- Keep narrow widget captions readable with whole-word labels, abbreviations and accessible icons. Give readings space before hiding the scooter image; keep compact recorder/editor targets separate and restore right-edge grid dots.
- Add optional directional haptics to accepted Quick access on/off commands, respecting app and Android preferences.
- Give the launcher a stylized lightning-bolt icon with adaptive and monochrome variants.
- Add a two-part connection thunk and fading disconnect ticks while Volt is focused. Background events, returning to the app, and simulated connections stay silent; unsupported hardware uses a short fallback.

Install over the previous official APK to keep setup, dashboards and recordings. Physical haptic feel and Galaxy Fold hardware checks remain for owner testing. Existing experimental battery/sensor and setup-capture validation limits still apply; see VERIFICATION.txt.

## 0.12.1 — 2026-10-14

- Add subtle haptic feedback for tabs, choices, switches, favourites, dashboard editing and confirmed lock/ride actions. Haptic feedback is on by default and can be disabled in App preferences; Android’s Touch feedback setting is respected.
- Make committed switch-thumb swipes save their changes, with one callback in the requested direction. Keep canceled gestures and programmatic updates silent.
- Play favourite-star feedback before rebuilding the card, including when removing a chart from Overview.
- Keep the current layout steady when a foldable crease moves between flat and half-open; continue avoiding physical hinges and adapting to actual window-size changes.
- Stop More’s split width from shifting after its entrance animation.
- Make the Live Stats validation fixture robust to continuous live-indicator animation.

Install over the previous official APK to preserve setup, dashboards and recordings. Physical haptic feel, fold transitions and scooter-confirmed lock/ride feedback still need owner testing; see VERIFICATION.txt.

## 0.12.0 — 2026-10-14

- Add password-protected full app backup/restore in Developer options, including private scooter setup, history, rides/routes, charges, preferences, layouts and widget parameters. Offer restore on the welcome screen after clearing storage.
- Pause the connection for a consistent backup, validate imports before confirmation, and recover the previous data if replacement is interrupted.
- Synchronize restore recovery markers and directory changes to strengthen interruption recovery; reclaim temporary encrypted exports left by an interrupted save.
- Export/import shareable dashboard JSON with the active arrangement, all three slots, column choice and widget options. Add an explicit Developer action to replace slot 3 with the latest All widgets example.

- Add consistent, short motion across tabs, submenus, dialogs, settings rebuilds and ride maps. Respect disabled Android animations.
- Prevent scrollbar flashes and scroll-position jumps when restoring pages or changing settings; bring in map content and tiles smoothly.
- Drag Stats favourites by their grab handles from an icon-only Reorder control. Save on drop, restore the starting order on cancellation, and retain screen-reader Move up/Move down actions.
- Add an **All widgets** example to saved-layout slot 3 only when absent for that scooter. Include all 15 widget types with useful options and one- through six-column arrangements. Preserve the active dashboard, current column choice, existing slot 3 and other saved layouts; restoring the example remains optional.
- Keep the active dashboard safe if optional example creation fails. Give Quick access a full-width row in the narrow example so enlarged text does not strand it beside an empty space.

Install over the previous official APK to keep setup and recordings. Existing battery-estimate and physical sensor/recording limitations remain; see VERIFICATION.txt for current validation evidence.

## 0.11.0 — 2026-10-14

- Use the owner's ten-widget Home preset and saved options for new/reset dashboards, including maximum-speed and scheduled-charging Quick access. The five-column choice adapts to narrower screens, and one- through four-column defaults keep Connect near the top. Captured widget positions, sizes and options are preserved, along with existing current layouts and saved slots.
- Browse searchable, categorized charts for every recorded numerical parameter. One compact 2-minute-through-All picker controls live and expanded graphs; star and manually reorder a mix of reading/chart favourites in Overview.
- Keep the Readings count and spacing while removing its redundant favourites filter; enlarge and bring the Live Stats pulse closer to its title.
- Inspect original ride values and sample timestamps by tapping or sliding inline/fullscreen graphs. Expanded views load the complete committed recording asynchronously, preserve short peaks, support multiple sensor overlays and independent scales, and retain a usable plot with large text. Add ride renaming, retry after failed detail loads and clear fractional time ticks.
- Move basemap/provider controls into App preferences, enable USGS for new preferences, add elevation route coloring, and reject implausible altitude excursions from derived metrics while retaining raw data. New rides use positive current as draw; existing journals retain their original interpretation.
- Add breathing room between the ride map and its controls.
- Add explicit charge recording with manual Stock/High-speed labels, qualified per-scooter charging curves and versioned JSON export. Learned ETA requires matching live power at the current battery level; otherwise use the current-rate estimate.
- Protect active ride/charge recording with immediate ongoing Stop notifications, appropriate foreground-service behavior and a renewed bounded CPU wake lock. Add Background recording guidance and Android settings shortcuts; the ordinary ten-second idle timeout remains.
- Let narrow Quick access rails use three rows, with separate Move/Options targets on the thinnest cards. Keep new widgets as drafts until Save, improve shortcut reordering/removal and duplicate animation, compact empty grid rows, and allow a wide recorder to use one row.
- Refine battery/health/capacity cards, fit short reading values with their units, separate charging power/time tiles, and distinguish draw/charge power colors. Chart widgets gain Relative/Absolute scaling with bounded percentage axes and responsive time labels.
- Group distance/speed, temperature and time format under Units, add preference spacing, simplify charging labels and use confirmed-state sliding scooter selectors with wrapping light patterns.
- Follow the current riding mode's supported firmware range estimator while stationary, with fixed choices available and bounded attempts across reconnects. Range remains scooter-reported; automatic Boost detection is not included.

Upgrade over the previous official APK to retain setup and recordings. Battery capacity, charging ETA and phone-sensor results remain estimates. Real overnight Bluetooth/charger behavior, physical range/control readback and outdoor sensor accuracy still need owner testing. See VERIFICATION.txt for the tested integration scope and separate release checks.

## 0.10.0 — 2026-10-13

- Limit speed-gauge scale summaries and editor prefills to tenths while preserving exact stored bounds on unchanged saves.

- Clean up floating-point noise in gauge scale editors while preserving the exact stored limit when saving unchanged text.

- Add a Celsius/Fahrenheit selector under App preferences for temperature readings, dashboard gauges and charts, and ride summaries. Stored telemetry and gauge bounds remain in Celsius; Fahrenheit scale edits convert back before saving.
- Let My Scooter values grow larger while retaining width/height fitting, the readable minimum and long-value wrapping.

- Modernize the shared widget-readings picker with a themed searchable sheet, icons, selection counter and pinned Save button. Preserve filtered selections and enforce the 12-reading limit. My Scooter uses compact captions for all parameters while retaining full names for search, accessibility and tooltips.

- Make the battery overview's empty capacity easier to distinguish with a dim red track, faint diagonal texture and thin outline; stale and unavailable readings remain neutral grey.

- Configure two to eight ordered Quick access items, including direct scooter toggles and settings panels that open above Home. Preserve existing safety/readback checks and legacy shortcut defaults; saved layouts and duplicates retain the selection. Fit compact buttons to the available height without clipping labels.
- Enlarge editor icons, keep move/options/duplicate together at the left, remove the redundant Size row from options, and double the subtle wiggle speed. Saving a new off-screen widget scrolls it into view with a short white outline; user touch cancels the cue and reduced motion uses immediate positioning.

- Use rounded sliding selectors for appearance, distance/speed units and time format.
- Add a hidden Developer options menu, unlocked by seven taps on the About version. Its temporary simulated connection supplies sample readings, local-only controls and chart previews, visibly marked with an Exit banner. Real Bluetooth is closed, recording is blocked and samples never enter stored telemetry or battery history.
- Animate entering/leaving dashboard edit mode with a short slide and control pop, plus a barely visible widget wiggle that pauses during gestures, focus loss and disabled system animations.

- Refresh Gauge with a 270° ring, a larger centered value and unit, and padded minimum/maximum labels; existing value formatting and stale-state presentation are retained.
- Put each widget's move grip, options gear, copy and red trash icons in one row of matching squares. Keep glyphs centered as targets shrink from 52 to 36 dp on minimum-width cards; the resize corner stays 48 dp. Widget options have only a fixed ✓ Save button below the settings and retain the top-right X.
- Add grouped Undo/Redo arrows immediately left of Done, with the action row below the scooter name on compact screens. Keep up to 40 layout changes in the current editing session, preserving widget settings; new grid edits clear Redo, while no-op, cancelled and settings-only changes leave it intact. Defaults and slot restores start fresh history.
- Offer up to six dashboard columns on sufficiently wide screens, with a rounded scrolling selector and animated selection highlight. Adaptive keeps its existing one- through four-column behavior. New five/six-column arrangements derive from saved layouts; existing arrangements and slots remain intact.
- Give each widget a minimum usable width based on its contents and text size. Saved slots support all one- through six-column arrangements, and a six-column grid allows a four/two split between the scooter and lock cards.
- Show Disconnect in the connected lock widget by default, with a widget option to hide it. Connect and Cancel remain available when needed.
- Add short size/position transitions during dashboard editing, a 200 ms soft-puff removal effect, confirmed-state lock movement, page transitions and button feedback, respecting Android's disabled-animation setting. Lock commands and confirmation requirements are unchanged.

Install over the preceding official APK to retain profiles, dashboards, saved slots and recordings. The new sample-data mode never adds fake recordings or battery history. Existing battery-capacity and phone-sensor estimates remain experimental; see VERIFICATION.txt for executed checks and physical validation limits.

## 0.9.1 — 2026-10-13

- Dashboard lock controls adapt to the width of their card: narrow cards stack the lock heading and keep the action within reach. Short slider labels preserve the full-height touch target, and Connecting no longer repeats the scooter name already shown in Home's header.
- The battery graphic yields height to wrapped readings using its readable text size. Single-column readings put icons beside values, avoiding unnecessary inner scrolling in narrow and large-text charging cards.
- Dashboard row height follows Android's font-size preference as well as the app's text setting, preserving saved grid positions while allowing larger text more space.
- A fully opened fold crease no longer reserves an empty upper pane. Tabletop folds and physical hinges still split the layout; Home, setup and ride details use the same separation rule.
- Center the dashboard editor's move and options icons in their translucent squares while retaining their 48 dp touch targets.
- Add emulator-only dashboard layout regressions for different window widths, larger text, visible control bounds and OEM fold-state changes.

## 0.9.0 — 2026-10-13

### Dashboard and setup

- Home's Layout sheet has three named save slots per scooter. Each keeps the widget list and options, column choice, and folded/unfolded arrangements together. Restore defaults and current edits preserve the saved slots; replacing or restoring a slot asks for confirmation. Restoring a slot also restores the phone's shared column choice without replacing other scooters' widgets.
- **First run, unfolded:** on foldables' inner screens and other wide screens, the numbered setup steps show a step list beside the current step: the scooter, how long setup takes and each step marked done, current, to do or not needed. On a book-posture hinge the split falls on the fold. Welcome, the path choice and the finish screen stay single-column.
- Optional **Use Shizuku on this phone** owner capture on Android 11+, using shell-backed Shizuku 13+. Debugging permission, capture consent and importing the result are separate steps. The captured identity stays in memory until import.
- A **Chrome/USB testing preview** at [pairscooter.jjricks.com](https://pairscooter.jjricks.com/) guides computer users through USB authorization, a short capture, and saving their private setup. The dedicated origin keeps its USB permission and recovery state separate from the rest of the website. Capture processing stays in the browser; there is no account sign-in or capture upload service.
- Both new helpers restore logging and stop NAVEE before making a captured result available. Bounded commands, a shared session lock and interruption recovery protect cleanup. The browser forgets USB permission after safely completed sessions where the browser supports it. Existing computer capture, backup import and manual identity entry remain available.

### Upgrade and limits

Install over the preceding official APK to keep profiles, dashboards, saved slots and recordings. Initial capture still requires Android debugging access and an already signed-in, owner-bound NAVEE app. Everyday Bluetooth control remains local.

The browser helper remains a testing preview in this app release. A successful real-scooter capture through either new helper is still awaiting validation; the available phone checks were performed with the scooter out of range. Browser capture supports the main personal Android user only. See VERIFICATION.txt and the setup documentation for test scope and recovery limitations. Existing experimental battery and phone-sensor estimates retain their limitations.

## 0.8.0 — 2026-10-13

A full visual redesign of every screen. Bluetooth, commands, storage, exports and preference keys are unchanged.

### Design

- New "Volt" look: near-black screens, soft rounded cards, Saira type (bundled, SIL Open Font License) and a single scooter-red accent. Red marks things you can change or act on; grey cards are information; last-seen values stay grey with their times. A light variant follows the Appearance setting.
- Floating tab bar with Scooter as the raised centre button. Tabs are now Home, Stats, Scooter, Rides, More.
- Dialogs use rounded Volt surfaces with red buttons; pickers open as bottom sheets.

### Screens

- **First run:** a step-by-step onboarding replaces the first-time setup guide's wall of text: choose capture, backup file or 12-character identity; a checklist; USB debugging; running the capture helper (with Copy); import; Nearby devices; connecting; done. The tab bar stays hidden until it is finished. **More › My scooters › Run setup again** reopens it.
- **Home:** one header with the connection line, scooter name and edit pencil. The lock is a full-width bar: tap anywhere on it or slide it (locked: knob on the right; unlocked: red knob on the left). Ride recording is its own card. The battery overview is a tall red cell; while charging, a charging card with the scooter photo, a progress line to the charge limit, time remaining and battery-side power appears above the widgets. All widgets, sheets and edit controls are restyled.
- **Scooter:** one scrolling page grouped into Ride, Battery, Lights, Dashboard & sound, Security and Profile, with search. Top speed is a red card with the scooter's four choices shown in your units (the scooter still receives km/h). Choices open a sheet that waits for the scooter's confirmation. Line and star lights have their own page.
- **Stats:** red section tabs, battery overview with favourites, readings with tappable favourite stars, charts and diagnostics.
- **Rides:** record card, route thumbnails in history, a live recording card with Notes and End, full-page ride details, route map and comparison, and bottom-sheet sensor and map-source pickers.
- **More:** profile card and grouped menu, restyled submenus, and a two-step handlebar PIN entry (enter, then repeat).

### Layout and upgrade

- Expanded screens use two-column Scooter settings and separate menu/detail panes in Stats, Rides and More. More preserves both scroll positions during quick returns and resets them after one minute away from the tab or app.
- Chart choices wrap as whole labels, and diagnostic actions stack when needed. Narrow battery-health cards keep their percentage visible, and the raised Scooter tab has one accessible target.
- Setup correctly opens the scooter chooser after scanning has begun, and a newly typed owner identity replaces any abandoned pending import and name. Quick access commands remain disabled while editing the dashboard.
- Install over the previous official APK to retain profiles, layouts and rides. Initial owner capture still requires ADB; battery and phone-sensor estimates remain experimental. See VERIFICATION.txt for validation scope.

## 0.7.2 — 2026-10-12

- More keeps its submenu for one minute away from the tab or app, then returns to the settings index. Active use, quick returns, rebuilds and explicit Security shortcuts retain their expected behavior.
- USGS Topo is the default optional U.S. basemap. Choose USGS, OpenStreetMap or a custom provider directly in a ride preview or Phone sensors settings.
- Route maps support smooth pinch-to-zoom and two-finger panning, anchored under your fingers. Zoom buttons and Fit remain available.
- Map errors stay out of the imagery: policy-block images are rejected, denied providers pause requests, and local routes remain visible. Old unverified tile caches refresh before reuse. USGS close-ups enlarge available tiles instead of requesting unsupported levels.

## 0.7.1 — 2026-10-12

- Cached readings now say “Last seen.” Dates outside today use a compact uppercase day/month before the time, such as `05 MAR · 13:05`, retaining the selected system/12/24-hour clock.
- Compact connection status and dashboard timestamps shrink to stay on one line when space is tight.

## 0.7.0 — 2026-10-12

This release brings the phone recording and customizable dashboard work together after the 0.4.1 release.

### Added

- A customizable Home with 15 widget types, drag and resize previews, per-scooter layouts, and separate folded/unfolded defaults. Existing custom dashboards remain intact.
- Last-known readings and settings, visibly stale after disconnect, plus connected telemetry history with a 50 MiB storage budget.
- Optional GPS, barometer and experimental motion journals for explicit ride recordings. Saved rides include local routes, estimated grade, acceleration views, and CSV/JSON/GPX exports.
- Optional OpenStreetMap tiles and a replaceable HTTPS map provider. Bluetooth control and recording continue to work without map services.
- Battery and charging widgets with reported health, live power, and a rough remaining charging time. The capacity experiment compares qualified recorded energy with percentage drop and advertised capacity.
- Scooter naming, a UT5 MAX image, concise connection status, system/12/24-hour clocks, and a two-minute live chart window.

### Improved

- Grouped scooter settings with all lighting controls together, clearer icons, less repeated text, consistent units, and search fields that release keyboard focus.
- Responsive cards, accessible edit controls, smooth layout previews, and matching card dimensions inside and outside edit mode.
- Correct Tail light naming for the verified command; automatic headlight behavior remains firmware-controlled.
- Reopening a widget search no longer inherits the previous keyboard session and immediately loses focus; normal Back and outside-tap dismissal are retained.
- Diagnostic exports and map requests identify the installed application version instead of a stale hardcoded version.

### Upgrade and limits

Install the signed release APK over the existing official build. The package and signing identity are unchanged; no uninstall or data reset is needed. Builds signed with a contributor's local key require that same key for in-place updates.

This is an independent app for an already activated, owner-bound UT5 MAX. Initial owner setup still uses the documented ADB capture/import flow. No owner credentials are included in the release.

Battery capacity, charging time, hill grade and pocket motion are estimates. Reported battery health is not a measured capacity test. Outdoor sensor accuracy and the newest features on Samsung still need field validation. The observed Boost toggles did not reveal a reliable active-state flag in the captured status packets; automatic Boost detection is not included. See VERIFICATION.txt for the exact validation scope.

## 0.4.1 — 2026-10-12

Initial repository release with offline Bluetooth controls, owner setup, telemetry, ride recording, portable builds, and the confirmed Samsung startup fix.
