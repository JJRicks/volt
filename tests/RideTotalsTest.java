package com.jjricks.volt;

import java.io.File;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Calendar;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.TimeZone;

/** The Ride page's riding totals (RideTotals): which saved rides each period counts, and what it sums. */
public final class RideTotalsTest {
    private static int checks;
    private static final long MIN = 60_000L, HOUR = 60 * MIN;
    private static final TimeZone BOISE = TimeZone.getTimeZone("America/Boise"), UTC = TimeZone.getTimeZone("UTC"),
            TOKYO = TimeZone.getTimeZone("Asia/Tokyo");
    private static void check(boolean value, String message) { checks++; if (!value) throw new AssertionError(message); }
    private static void near(double expected, double actual, String message) { check(Math.abs(expected - actual) < 1e-9, message + ": " + actual); }

    /** A wall time from local fields in a zone. */
    private static long at(TimeZone zone, int year, int month, int day, int hour, int minute) {
        Calendar c = Calendar.getInstance(zone, Locale.ROOT); c.clear(); c.set(year, month - 1, day, hour, minute, 0); return c.getTimeInMillis();
    }
    private static RideTotals.Ride ride(long start, Double km, long elapsed) { return new RideTotals.Ride(start, km, elapsed); }
    private static RideTotals.Period[] totals(TimeZone zone, int firstDay, long now, RideTotals.Ride... rides) {
        return RideTotals.of(Arrays.asList(rides), now, zone, firstDay);
    }
    private static void counts(RideTotals.Period[] p, int today, int three, int week, int month, String message) {
        check(p[RideTotals.TODAY].rides == today && p[RideTotals.THREE_DAYS].rides == three && p[RideTotals.WEEK].rides == week
                && p[RideTotals.MONTH].rides == month, message + ": " + p[0].rides + "/" + p[1].rides + "/" + p[2].rides + "/" + p[3].rides);
    }

    /** The renders' fixed day (Thursday, November 19 2026, 6:40 PM in Boise): each period's rides, distance and time. */
    private static void periodsOnAnOrdinaryDay() {
        long now = at(BOISE, 2026, 11, 19, 18, 40);
        double[][] rides = {{0, 17, 52, 5.0, 21}, {0, 8, 14, 2.5, 12}, {1, 17, 30, 7.0, 24}, {2, 7, 58, 6.0, 19},
                {3, 18, 5, 8.5, 31}, {4, 11, 20, 14.0, 52}, {7, 16, 45, 6.5, 26}, {18, 10, 0, 12.0, 44}, {20, 15, 0, 8.0, 30}};
        List<RideTotals.Ride> list = new ArrayList<>();
        for (double[] r : rides) list.add(ride(at(BOISE, 2026, 11, 19 - (int) r[0], (int) r[1], (int) r[2]), r[3], (long) (r[4] * MIN)));
        RideTotals.Period[] p = RideTotals.of(list, now, BOISE, Calendar.SUNDAY);
        counts(p, 2, 4, 6, 8, "Two today, four in 3 days, six since Sunday the 15th, eight since November 1 (October 30 out)");
        near(7.5, p[RideTotals.TODAY].km, "Today's distance"); check(p[RideTotals.TODAY].elapsedMs == 33 * MIN, "Today's time");
        near(20.5, p[RideTotals.THREE_DAYS].km, "3 days' distance");
        near(43.0, p[RideTotals.WEEK].km, "The week's distance"); check(p[RideTotals.WEEK].elapsedMs == 159 * MIN, "The week's time, 2h 39m");
        near(61.5, p[RideTotals.MONTH].km, "The month's distance");
        // A Monday week leaves out Sunday the 15th.
        counts(RideTotals.of(list, now, BOISE, Calendar.MONDAY), 2, 4, 5, 8, "A week from Monday starts on the 16th");
    }

    /** No saved rides: every period is empty, with nothing summed. */
    private static void emptyHistory() {
        RideTotals.Period[] p = RideTotals.of(Collections.<RideTotals.Ride>emptyList(), at(BOISE, 2026, 11, 19, 12, 0), BOISE, Calendar.SUNDAY);
        for (RideTotals.Period period : p) check(period.rides == 0 && period.km == 0 && period.elapsedMs == 0, "Nothing counted with no rides");
    }

    /** The day is the phone's: the same rides and moment give different days in different time zones. */
    private static void phoneTimeZone() {
        // 11:30 PM on the 18th in Boise is 6:30 AM on the 19th in UTC and 3:30 PM on the 19th in Tokyo.
        long rideStart = at(BOISE, 2026, 11, 18, 23, 30), now = at(BOISE, 2026, 11, 19, 0, 30);
        RideTotals.Ride late = ride(rideStart, 4.0, 20 * MIN);
        counts(totals(BOISE, Calendar.SUNDAY, now, late), 0, 1, 1, 1, "Boise: yesterday's ride is not today's");
        counts(totals(UTC, Calendar.SUNDAY, now, late), 1, 1, 1, 1, "UTC: the same ride and moment are both on the 19th");
        counts(totals(TOKYO, Calendar.SUNDAY, now, late), 1, 1, 1, 1, "Tokyo: both on the 19th too");
        // Midnight in the zone, exactly: a ride starting at 00:00 is today's, one a minute before is not.
        long midnight = at(BOISE, 2026, 11, 19, 0, 0);
        counts(totals(BOISE, Calendar.SUNDAY, now, ride(midnight, 1.0, MIN)), 1, 1, 1, 1, "A ride from midnight exactly is today's");
        counts(totals(BOISE, Calendar.SUNDAY, now, ride(midnight - MIN, 1.0, MIN)), 0, 1, 1, 1, "A minute before midnight is yesterday's");
    }

    /** Days on the calendar, not 24-hour steps: the spring-forward and fall-back days. */
    private static void daylightSavingDays() {
        // Spring forward in Boise: Sunday, March 8 2026 has 23 hours. On Monday the 9th, 3 days starts Saturday the 7th at midnight.
        long monday = at(BOISE, 2026, 3, 9, 10, 0);
        check(RideTotals.bounds(monday, BOISE, Calendar.SUNDAY)[RideTotals.THREE_DAYS] == at(BOISE, 2026, 3, 7, 0, 0), "3 days from Saturday's midnight");
        counts(totals(BOISE, Calendar.SUNDAY, monday, ride(at(BOISE, 2026, 3, 7, 0, 30), 1.0, MIN)), 0, 1, 0, 1,
                "Saturday 12:30 AM is in 3 days (and not this week, which began Sunday)");
        // 48 hours before Monday's midnight is Friday 11 PM: a ride at 11:30 PM Friday must not count.
        counts(totals(BOISE, Calendar.SUNDAY, monday, ride(at(BOISE, 2026, 3, 6, 23, 30), 1.0, MIN)), 0, 0, 0, 1, "Friday 11:30 PM is not in 3 days");
        // On the short day itself: today starts at its midnight, and the next change is 23 hours later.
        long sunday = at(BOISE, 2026, 3, 8, 12, 0);
        long[] b = RideTotals.bounds(sunday, BOISE, Calendar.SUNDAY);
        check(b[RideTotals.TODAY] == at(BOISE, 2026, 3, 8, 0, 0) && b[RideTotals.PERIODS] - b[RideTotals.TODAY] == 23 * HOUR, "The spring day is 23 hours");
        counts(totals(BOISE, Calendar.SUNDAY, sunday, ride(at(BOISE, 2026, 3, 8, 0, 30), 1.0, MIN)), 1, 1, 1, 1, "Its first ride is today's");
        // Fall back: Sunday, November 1 2026 has 25 hours. On Tuesday the 3rd, 3 days starts Sunday the 1st at midnight.
        long tuesday = at(BOISE, 2026, 11, 3, 9, 0);
        check(RideTotals.bounds(tuesday, BOISE, Calendar.SUNDAY)[RideTotals.THREE_DAYS] == at(BOISE, 2026, 11, 1, 0, 0), "3 days from Sunday's midnight");
        counts(totals(BOISE, Calendar.SUNDAY, tuesday, ride(at(BOISE, 2026, 10, 31, 23, 30), 1.0, MIN)), 0, 0, 0, 0,
                "Saturday October 31, 11:30 PM is in none (48 hours back would have counted it)");
        long fallDay = at(BOISE, 2026, 11, 1, 12, 0);
        long[] f = RideTotals.bounds(fallDay, BOISE, Calendar.SUNDAY);
        check(f[RideTotals.PERIODS] - f[RideTotals.TODAY] == 25 * HOUR, "The fall day is 25 hours");
        // A zone whose clocks jump at midnight (Havana, March 8 2026, 00:00 to 01:00): that day starts at its first time.
        TimeZone havana = TimeZone.getTimeZone("America/Havana");
        long jumpDay = at(havana, 2026, 3, 8, 12, 0);
        long start = RideTotals.bounds(jumpDay, havana, Calendar.SUNDAY)[RideTotals.TODAY];
        check(start <= at(havana, 2026, 3, 8, 1, 0) && start > jumpDay - 12 * HOUR, "A day with no midnight starts at its first time");
    }

    /** The week starts on the phone's first day: the locale's convention, or Android 14's regional preference. */
    private static void weekStartByLocale() {
        check(RideTotals.firstDayOfWeek(Locale.forLanguageTag("en-US")) == Calendar.SUNDAY, "US weeks start Sunday");
        check(RideTotals.firstDayOfWeek(Locale.forLanguageTag("en-GB")) == Calendar.MONDAY, "UK weeks start Monday");
        check(RideTotals.firstDayOfWeek(Locale.forLanguageTag("de-DE")) == Calendar.MONDAY, "German weeks start Monday");
        check(RideTotals.firstDayOfWeek(Locale.forLanguageTag("en-US-u-fw-mon")) == Calendar.MONDAY, "A Monday regional preference wins in the US");
        check(RideTotals.firstDayOfWeek(Locale.forLanguageTag("de-DE-u-fw-sun")) == Calendar.SUNDAY, "A Sunday regional preference wins in Germany");
        check(RideTotals.firstDayOfWeek(Locale.forLanguageTag("en-GB-u-fw-sat")) == Calendar.SATURDAY, "And Saturday");
        check(RideTotals.firstDayOfWeek(Locale.forLanguageTag("en-GB-u-fw-xyz")) == Calendar.MONDAY, "An unknown value keeps the locale's own");
        // On a Sunday: with Sunday weeks, the week is today; with Monday weeks, it began six days ago.
        long sunday = at(BOISE, 2026, 11, 15, 9, 0);
        check(RideTotals.bounds(sunday, BOISE, Calendar.SUNDAY)[RideTotals.WEEK] == at(BOISE, 2026, 11, 15, 0, 0), "Sunday weeks: Sunday");
        check(RideTotals.bounds(sunday, BOISE, Calendar.MONDAY)[RideTotals.WEEK] == at(BOISE, 2026, 11, 9, 0, 0), "Monday weeks: the Monday before");
        long monday = at(BOISE, 2026, 11, 16, 9, 0);
        check(RideTotals.bounds(monday, BOISE, Calendar.MONDAY)[RideTotals.WEEK] == at(BOISE, 2026, 11, 16, 0, 0), "Monday weeks on a Monday: today");
        check(RideTotals.bounds(monday, BOISE, Calendar.SATURDAY)[RideTotals.WEEK] == at(BOISE, 2026, 11, 14, 0, 0), "Saturday weeks: the Saturday before");
    }

    /** The month is the calendar month: on the 1st it holds only today, while the week and 3 days reach back into the last. */
    private static void monthBoundary() {
        long now = at(BOISE, 2026, 12, 1, 8, 0);
        RideTotals.Ride lastNight = ride(at(BOISE, 2026, 11, 30, 23, 59), 3.0, 10 * MIN), thisMorning = ride(at(BOISE, 2026, 12, 1, 7, 0), 2.0, 9 * MIN);
        RideTotals.Period[] p = totals(BOISE, Calendar.SUNDAY, now, lastNight, thisMorning);
        counts(p, 1, 2, 2, 1, "December 1: the month has only today's ride; the week and 3 days have both");
        near(2.0, p[RideTotals.MONTH].km, "The month's distance is today's");
        // New Year: January 1 2027 is a Friday; Sunday weeks began December 27.
        long newYear = at(BOISE, 2027, 1, 1, 12, 0);
        long[] b = RideTotals.bounds(newYear, BOISE, Calendar.SUNDAY);
        check(b[RideTotals.MONTH] == at(BOISE, 2027, 1, 1, 0, 0) && b[RideTotals.WEEK] == at(BOISE, 2026, 12, 27, 0, 0)
                && b[RideTotals.THREE_DAYS] == at(BOISE, 2026, 12, 30, 0, 0), "Across the year's end");
        // March 1 in a leap year reaches back to February 28 and 29 for 3 days.
        check(RideTotals.bounds(at(UTC, 2028, 3, 1, 12, 0), UTC, Calendar.SUNDAY)[RideTotals.THREE_DAYS] == at(UTC, 2028, 2, 28, 0, 0), "Leap day counted");
    }

    /** A ride over midnight counts, whole, on the day it started; a ride with no distance counts as a ride and its time. */
    private static void ridesByStartTime() {
        long now = at(BOISE, 2026, 11, 19, 9, 0);
        RideTotals.Ride overMidnight = ride(at(BOISE, 2026, 11, 18, 23, 40), 6.0, 50 * MIN);
        RideTotals.Period[] p = totals(BOISE, Calendar.SUNDAY, now, overMidnight);
        counts(p, 0, 1, 1, 1, "A ride from 11:40 PM to 12:30 AM is yesterday's, not today's");
        check(p[RideTotals.THREE_DAYS].elapsedMs == 50 * MIN, "Its whole time counts on its start day");
        // The last of the month into the 1st: counted in the old month only.
        long first = at(BOISE, 2026, 12, 1, 9, 0);
        counts(totals(BOISE, Calendar.SUNDAY, first, ride(at(BOISE, 2026, 11, 30, 23, 50), 2.0, 30 * MIN)), 0, 1, 1, 0, "A ride into December 1 is November's");
        RideTotals.Period[] unmeasured = totals(BOISE, Calendar.SUNDAY, now, ride(at(BOISE, 2026, 11, 19, 8, 0), null, 15 * MIN),
                ride(at(BOISE, 2026, 11, 19, 7, 0), Double.NaN, 5 * MIN), ride(at(BOISE, 2026, 11, 19, 6, 0), 2.0, 10 * MIN));
        check(unmeasured[RideTotals.TODAY].rides == 3 && unmeasured[RideTotals.TODAY].elapsedMs == 30 * MIN, "Unmeasured rides count as rides and time");
        near(2.0, unmeasured[RideTotals.TODAY].km, "And add no distance");
        // A ride dated after today (the phone's clock set back since) counts nowhere; one from tomorrow's midnight neither.
        long tomorrow = at(BOISE, 2026, 11, 20, 0, 0);
        counts(totals(BOISE, Calendar.SUNDAY, now, ride(tomorrow, 1.0, MIN), ride(tomorrow + 5 * HOUR, 1.0, MIN)), 0, 0, 0, 0, "Rides after today count nowhere");
        // Rides from before this month, or a negative time, add nothing.
        RideTotals.Period[] odd = totals(BOISE, Calendar.SUNDAY, now, ride(at(BOISE, 2026, 10, 31, 12, 0), 9.0, HOUR), ride(at(BOISE, 2026, 11, 19, 8, 30), -1.0, -MIN));
        check(odd[RideTotals.MONTH].rides == 1 && odd[RideTotals.MONTH].elapsedMs == 0 && odd[RideTotals.MONTH].km == 0, "Negative values count as none");
    }

    /** Only saved rides: the ride being recorded is not counted (RideStore's own list). */
    private static void savedRidesOnly() throws Exception {
        File dir = Files.createTempDirectory("ride-totals-test-").toFile();
        RideStore store = new RideStore(dir);
        long wall = at(BOISE, 2026, 11, 19, 8, 0);
        ride(store, wall, 0, false);
        ride(store, wall + HOUR, 1_000_000L, true);
        List<RideStore.Summary> listed = store.list();
        check(listed.size() == 2, "The store lists both rides: " + listed.size());
        List<RideTotals.Ride> saved = RideTotals.saved(listed);
        check(saved.size() == 1 && saved.get(0).startWallMs == wall, "Only the saved ride counts, not the one recording");
        check(saved.get(0).km != null && saved.get(0).elapsedMs == 120_000L, "With the distance and time the Rides list shows: " + saved.get(0).km + ", " + saved.get(0).elapsedMs);
        check(saved.equals(RideTotals.saved(store.list())), "The same rides read twice are equal, so the page draws them once");
    }
    private static void ride(RideStore store, long wall, long mono, boolean keepRecording) throws Exception {
        store.start("scooter", "", wall, mono);
        for (int i = 0; i <= 2; i++) {
            Map<String, RideStore.Sample> m = new LinkedHashMap<>();
            m.put("speed_kmh", new RideStore.Sample(20, mono + i * 60_000L));
            m.put("odometer_km", new RideStore.Sample(100 + i * 0.5, mono + i * 60_000L));
            store.sample(wall + i * 60_000L, mono + i * 60_000L, m);
        }
        if (!keepRecording) store.stop(wall + 120_000L, mono + 120_000L);
    }

    /** #662 review F03: a period whose rides have no measured distance reads "—", and a partial sum is marked as one. */
    private static void unmeasuredDistanceIsNotZero() {
        long now = at(BOISE, 2026, 11, 19, 20, 0);
        RideTotals.Ride reset = ride(at(BOISE, 2026, 11, 19, 9, 0), null, 25 * MIN), measured = ride(at(BOISE, 2026, 11, 18, 9, 0), 4.0, 20 * MIN),
                nan = ride(at(BOISE, 2026, 11, 17, 9, 0), Double.NaN, 10 * MIN);
        RideTotals.Period[] p = totals(BOISE, Calendar.SUNDAY, now, reset, measured, nan);
        check(RideTotals.distance(p[RideTotals.TODAY]) == RideTotals.Distance.UNMEASURED, "Today has only the reset ride: not measured, not 0.0");
        check(p[RideTotals.TODAY].measured == 0 && p[RideTotals.TODAY].rides == 1, "One ride, none measured");
        check(RideTotals.distance(p[RideTotals.THREE_DAYS]) == RideTotals.Distance.PARTIAL && p[RideTotals.THREE_DAYS].measured == 1,
                "3 days: one of three measured, a partial sum");
        near(4.0, p[RideTotals.THREE_DAYS].km, "The partial sum is the measured rides'");
        check(RideTotals.distance(totals(BOISE, Calendar.SUNDAY, now, measured)[RideTotals.THREE_DAYS]) == RideTotals.Distance.MEASURED, "All measured");
        check(RideTotals.distance(totals(BOISE, Calendar.SUNDAY, now)[RideTotals.TODAY]) == RideTotals.Distance.NO_RIDES, "No rides");
        // A ride of zero measured distance is measured: 0.0, not "—".
        check(RideTotals.distance(totals(BOISE, Calendar.SUNDAY, now, ride(at(BOISE, 2026, 11, 19, 10, 0), 0.0, MIN))[RideTotals.TODAY])
                == RideTotals.Distance.MEASURED, "A measured 0.0 is measured");
    }

    /** #662 review F06 and F05: the ladder's choice, above all when no rung fits. */
    private static void ladderWhenNothingFits() {
        // F06: one unit and nothing fits: the last rung without both units stacked, never miles over kilometres.
        RideTotalsLadder.Choice none = RideTotalsLadder.choose(false, rung -> false);
        check(none.rung()[RideTotalsLadder.STACKED] == 0, "One unit, nothing fits: not a stacked rung (got " + none.rung + ")");
        // F05: nothing fits, so the text wraps between words rather than being cut.
        check(none.wrap, "Nothing fits: the tiles wrap");
        // The fallback is the narrowest rung for one unit: one column, short of nothing else.
        int narrowest = -1;
        for (int i = 0; i < RideTotalsLadder.RUNGS.length; i++) if (RideTotalsLadder.RUNGS[i][RideTotalsLadder.STACKED] == 0) narrowest = i;
        check(none.rung == narrowest, "One unit: the last non-stacked rung (" + none.rung + " vs " + narrowest + ")");
        RideTotalsLadder.Choice dualNone = RideTotalsLadder.choose(true, rung -> false);
        check(dualNone.wrap && dualNone.rung()[RideTotalsLadder.STACKED] == 1 && dualNone.rung == RideTotalsLadder.RUNGS.length - 1,
                "Both units, nothing fits: the last rung, stacked, wrapping");
        // Whatever fits, one unit never lands on a stacked rung.
        for (int only = 0; only < RideTotalsLadder.RUNGS.length; only++) {
            int[] fitting = RideTotalsLadder.RUNGS[only];
            RideTotalsLadder.Choice c = RideTotalsLadder.choose(false, rung -> rung == fitting);
            check(c.rung()[RideTotalsLadder.STACKED] == 0, "One unit, only rung " + only + " fits: not stacked");
            if (fitting[RideTotalsLadder.STACKED] == 0) check(c.rung == only && !c.wrap, "One unit takes the rung that fits: " + only);
        }
        // Before a single column, the rungs go four, then two across; a narrow window gets a single column before wrapping.
        RideTotalsLadder.Choice single = RideTotalsLadder.choose(false, rung -> rung[RideTotalsLadder.COLUMNS] == 1);
        check(!single.wrap && single.rung()[RideTotalsLadder.COLUMNS] == 1, "A single column where only it fits");
        check(RideTotalsLadder.choose(false, rung -> true).rung == 0 && RideTotalsLadder.choose(true, rung -> true).rung == 0, "The widest rung first");
    }

    public static void main(String[] args) throws Exception {
        periodsOnAnOrdinaryDay();
        emptyHistory();
        phoneTimeZone();
        daylightSavingDays();
        weekStartByLocale();
        monthBoundary();
        ridesByStartTime();
        savedRidesOnly();
        unmeasuredDistanceIsNotZero();
        ladderWhenNothingFits();
        System.out.println("RideTotalsTest passed (" + checks + " checks)");
    }
}
