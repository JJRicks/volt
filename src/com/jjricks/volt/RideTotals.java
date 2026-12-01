package com.jjricks.volt;

import java.util.Calendar;
import java.util.List;
import java.util.Locale;
import java.util.TimeZone;
import java.util.function.LongSupplier;

/**
 * Riding totals for the Ride page (2.0.7, N1): distance, ride count and time for today, the last three calendar days,
 * this week and this month. Plain Java with no Android.
 *
 * <p>Calendar periods in the phone's time zone: "3 days" is today and the two calendar days before it; the week starts
 * on the locale's first day of the week; the month is the calendar month. A ride counts in a period by its start time
 * (a ride over midnight counts on the day it started). Only saved rides are counted: the caller passes the stopped
 * rides from RideStore's list, which has no deleted ride and no ride held for Undo. A ride with no measured distance
 * still counts as a ride and its time, and adds no distance.
 */
final class RideTotals {
    static final int TODAY = 0, THREE_DAYS = 1, WEEK = 2, MONTH = 3, PERIODS = 4;
    /** Where now comes from; the render harness sets a fixed day. */
    static LongSupplier clock = System::currentTimeMillis;

    private RideTotals() {}

    /** One period's sums. */
    static final class Period {
        int rides;
        double km;
        long elapsedMs;
        /** Rides in the period whose distance was not measured. */
        int unmeasured;
    }

    /** Each period's start, local midnight, in TODAY, THREE_DAYS, WEEK, MONTH order; and the end of today at index PERIODS. */
    static long[] bounds(long now, TimeZone zone, Locale locale) {
        Calendar day = Calendar.getInstance(zone, locale);
        day.setTimeInMillis(now);
        day.set(Calendar.HOUR_OF_DAY, 0); day.set(Calendar.MINUTE, 0); day.set(Calendar.SECOND, 0); day.set(Calendar.MILLISECOND, 0);
        long[] result = new long[PERIODS + 1];
        result[TODAY] = day.getTimeInMillis();
        Calendar three = (Calendar) day.clone(); three.add(Calendar.DAY_OF_MONTH, -2);
        result[THREE_DAYS] = three.getTimeInMillis();
        Calendar week = (Calendar) day.clone();
        int back = (week.get(Calendar.DAY_OF_WEEK) - week.getFirstDayOfWeek() + 7) % 7;
        week.add(Calendar.DAY_OF_MONTH, -back);
        result[WEEK] = week.getTimeInMillis();
        Calendar month = (Calendar) day.clone(); month.set(Calendar.DAY_OF_MONTH, 1);
        result[MONTH] = month.getTimeInMillis();
        Calendar tomorrow = (Calendar) day.clone(); tomorrow.add(Calendar.DAY_OF_MONTH, 1);
        result[PERIODS] = tomorrow.getTimeInMillis();
        return result;
    }

    /** The four periods' sums over these stopped rides. */
    static Period[] of(List<RideStore.Summary> stopped, long now, TimeZone zone, Locale locale) {
        long[] bounds = bounds(now, zone, locale);
        Period[] periods = new Period[PERIODS];
        for (int i = 0; i < PERIODS; i++) periods[i] = new Period();
        for (RideStore.Summary s : stopped) {
            if (s.active || s.startWallMs >= bounds[PERIODS]) continue;
            for (int i = 0; i < PERIODS; i++) {
                if (s.startWallMs < bounds[i]) continue;
                Period p = periods[i];
                p.rides++;
                p.elapsedMs += Math.max(0, s.shownElapsedMs);
                if (s.distanceKm == null || !Double.isFinite(s.distanceKm)) p.unmeasured++;
                else p.km += Math.max(0, s.distanceKm);
            }
        }
        return periods;
    }
}
