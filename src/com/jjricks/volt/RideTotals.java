package com.jjricks.volt;

import java.util.ArrayList;
import java.util.Calendar;
import java.util.List;
import java.util.Locale;
import java.util.TimeZone;
import java.util.function.LongSupplier;

/**
 * Riding totals for the Ride page (2.0.7): distance, ride count and riding time for today, the last three calendar days,
 * this week and this month. Plain Java with no Android, so tests/RideTotalsTest runs it.
 *
 * <p>The periods are calendar periods in the phone's time zone, each from a local midnight:
 * <ul>
 *   <li>Today: since midnight.</li>
 *   <li>3 days: today and the two calendar days before it.</li>
 *   <li>This week: from the phone's first day of the week ({@link #firstDayOfWeek}).</li>
 *   <li>This month: from the first of the calendar month.</li>
 * </ul>
 * Days are counted on the calendar, not in 24-hour steps, so a daylight-saving change day is one day like any other.
 * A ride counts in a period by its start time: a ride over midnight counts on the day it started, and a ride that started
 * after the end of today (a phone clock set back since) counts nowhere.
 *
 * <p>Only saved rides count. The caller passes RideStore's list, which has no deleted ride and no ride held for Undo (a
 * too-short ride is moved out of it); the ride being recorded is left out here. A ride with no measured distance still
 * counts as a ride and its time, and adds no distance; {@link #distance} says when a period's distance is missing or only
 * part of its rides'.
 */
final class RideTotals {
    static final int TODAY = 0, THREE_DAYS = 1, WEEK = 2, MONTH = 3, PERIODS = 4;
    /** Where now comes from: the wall clock, or a fixed day in the Ride page's validation. */
    static LongSupplier clock = System::currentTimeMillis;

    private RideTotals() {}

    /** What a total needs from one saved ride. */
    static final class Ride {
        final long startWallMs, elapsedMs;
        /** Null when the ride's distance was not measured. */
        final Double km;
        Ride(long startWallMs, Double km, long elapsedMs) { this.startWallMs = startWallMs; this.km = km; this.elapsedMs = elapsedMs; }
        @Override public boolean equals(Object other) {
            if (!(other instanceof Ride)) return false;
            Ride ride = (Ride) other;
            return ride.startWallMs == startWallMs && ride.elapsedMs == elapsedMs && java.util.Objects.equals(ride.km, km);
        }
        @Override public int hashCode() { return java.util.Objects.hash(startWallMs, elapsedMs, km); }
    }

    /** One period's sums. */
    static final class Period {
        int rides;
        double km;
        long elapsedMs;
        /** How many of its rides have a measured distance (the rest add none to km). */
        int measured;
    }

    /** How a period's distance reads: no rides; rides but no distance measured ("—"); some measured (at least km); all measured. */
    enum Distance { NO_RIDES, UNMEASURED, PARTIAL, MEASURED }
    static Distance distance(Period p) {
        if (p.rides == 0) return Distance.NO_RIDES;
        if (p.measured == 0) return Distance.UNMEASURED;
        return p.measured < p.rides ? Distance.PARTIAL : Distance.MEASURED;
    }

    /**
     * The phone's first day of the week (a Calendar day constant): Android 14's regional preference when the locale carries
     * it (the Unicode "fw" extension, as in en-US-u-fw-mon), else the locale's own convention.
     */
    static int firstDayOfWeek(Locale locale) {
        String fw = locale.getUnicodeLocaleType("fw");
        if (fw != null) switch (fw) {
            case "sun": return Calendar.SUNDAY;
            case "mon": return Calendar.MONDAY;
            case "tue": return Calendar.TUESDAY;
            case "wed": return Calendar.WEDNESDAY;
            case "thu": return Calendar.THURSDAY;
            case "fri": return Calendar.FRIDAY;
            case "sat": return Calendar.SATURDAY;
            default: break;
        }
        return Calendar.getInstance(locale).getFirstDayOfWeek();
    }

    /**
     * Each period's start, a local midnight, at TODAY, THREE_DAYS, WEEK and MONTH; and at PERIODS the end of today (the
     * next local midnight), when the totals next change on their own.
     */
    static long[] bounds(long now, TimeZone zone, int firstDayOfWeek) {
        Calendar day = Calendar.getInstance(zone, Locale.ROOT);
        day.setTimeInMillis(now);
        day.set(Calendar.HOUR_OF_DAY, 0); day.set(Calendar.MINUTE, 0); day.set(Calendar.SECOND, 0); day.set(Calendar.MILLISECOND, 0);
        long[] result = new long[PERIODS + 1];
        result[TODAY] = day.getTimeInMillis();
        result[THREE_DAYS] = shifted(day, -2);
        int back = (day.get(Calendar.DAY_OF_WEEK) - firstDayOfWeek + 7) % 7;
        result[WEEK] = shifted(day, -back);
        result[MONTH] = shifted(day, 1 - day.get(Calendar.DAY_OF_MONTH));
        result[PERIODS] = shifted(day, 1);
        return result;
    }
    /** The local midnight days from this one, on the calendar (a 23- or 25-hour day is still one day). */
    private static long shifted(Calendar midnight, int days) {
        Calendar other = (Calendar) midnight.clone();
        other.add(Calendar.DAY_OF_MONTH, days);
        // A zone whose clocks change at midnight has no 00:00 on that day; Calendar gives the first time that exists.
        other.set(Calendar.HOUR_OF_DAY, 0); other.set(Calendar.MINUTE, 0); other.set(Calendar.SECOND, 0); other.set(Calendar.MILLISECOND, 0);
        return other.getTimeInMillis();
    }

    /** The four periods' sums over these saved rides. */
    static Period[] of(List<Ride> rides, long now, TimeZone zone, int firstDayOfWeek) {
        long[] bounds = bounds(now, zone, firstDayOfWeek);
        Period[] periods = new Period[PERIODS];
        for (int i = 0; i < PERIODS; i++) periods[i] = new Period();
        for (Ride ride : rides) {
            if (ride.startWallMs >= bounds[PERIODS]) continue;
            for (int i = 0; i < PERIODS; i++) {
                if (ride.startWallMs < bounds[i]) continue;
                Period p = periods[i];
                p.rides++;
                p.elapsedMs += Math.max(0, ride.elapsedMs);
                if (ride.km != null && Double.isFinite(ride.km)) { p.km += Math.max(0, ride.km); p.measured++; }
            }
        }
        return periods;
    }

    /** The saved rides among RideStore's summaries, as the Rides list shows them (its distance and time); the ride being recorded is left out. */
    static List<Ride> saved(List<RideStore.Summary> summaries) {
        List<Ride> rides = new ArrayList<>();
        for (RideStore.Summary s : summaries) if (!s.active) rides.add(new Ride(s.startWallMs, s.distanceKm, s.shownElapsedMs));
        return rides;
    }
}
