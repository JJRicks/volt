package com.jjricks.volt;

import java.util.HashMap;
import java.util.Map;

/**
 * Battery alerts for scooters without a native charge limit (a GT3 Max owner asked first). Pure and
 * Android-free: fed the fresh charging state and battery percentage with both clocks, it decides when
 * a charge alert or a low-battery alert is due, and whether this charge is worth a bounded background
 * hold. It never sends a scooter command and never alerts on a setting change.
 *
 * A charge session begins at the first fresh charging reading. It ends when charging is seen off for
 * more than STOP_MS (a charger that cuts out and resumes keeps its session), when the percentage drops
 * two points below the session's best (a ride or a new charge), or when the scooter was last seen more
 * than SESSION_GAP_MS ago. The persisted State carries the session across reconnects and restarts, so
 * one charge alerts once, and a charge first seen at or above its level never alerts.
 */
public final class ChargeAlertPolicy {
    public static final int CHARGE_MIN = 50, CHARGE_MAX = 100, CHARGE_DEFAULT = 80, LOW_MIN = 5, LOW_MAX = 50, LOW_DEFAULT = 20, STEP = 5;
    /** Full also counts when charging stops at 99%: chargers often end there. */
    public static final int FULL_FROM = 99;
    /** Low re-arms only above its level plus this, so a reading hovering at the level alerts once. */
    public static final int LOW_REARM = 5;
    /** Background reads arrive about every 15 s; two missed reads still count as fresh. */
    public static final long FRESH_MS = 45_000L, STOP_MS = 3 * 60_000L, RECONNECT_MS = 2 * 60_000L;
    public static final long HOLD_MS = 12 * 60 * 60_000L, SESSION_GAP_MS = HOLD_MS;
    private static final long SEEN_STEP_MS = 60_000L;

    public enum Event { NONE, CHARGE, FULL, LOW, PAUSED, TIME_LIMIT }
    /** CONNECTED: this scooter is authenticated and ready; RECONNECTING: a recoverable loss being retried. */
    public enum Link { CONNECTED, RECONNECTING, LOST }

    /** One scooter's choices. Everything is off by default, and each delivery is its own opt-in. */
    public static final class Settings {
        public static final Settings OFF = new Settings(false, CHARGE_DEFAULT, false, LOW_DEFAULT, false, false);
        public final boolean charge, low, notify, alarm;
        public final int chargeAt, lowBelow;
        public Settings(boolean charge, int chargeAt, boolean low, int lowBelow, boolean notify, boolean alarm) {
            this.charge = charge; this.low = low; this.notify = notify; this.alarm = alarm;
            this.chargeAt = snap(chargeAt, CHARGE_MIN, CHARGE_MAX); this.lowBelow = snap(lowBelow, LOW_MIN, LOW_MAX);
        }
        public Settings charge(boolean on, int at) { return new Settings(on, at, low, lowBelow, notify, alarm); }
        public Settings low(boolean on, int below) { return new Settings(charge, chargeAt, on, below, notify, alarm); }
        public Settings delivery(boolean notify, boolean alarm) { return new Settings(charge, chargeAt, low, lowBelow, notify, alarm); }
        /** An alert needs a way to reach the owner: the alarm, or a notification Android will show. */
        public boolean delivers(boolean canNotify) { return alarm || notify && canNotify; }
        public boolean any() { return charge || low; }
        public String encode() {
            return "charge=" + bit(charge) + ";at=" + chargeAt + ";low=" + bit(low) + ";below=" + lowBelow + ";notify=" + bit(notify) + ";alarm=" + bit(alarm);
        }
        /** Unreadable text is everything off: an alert never turns itself on. */
        public static Settings decode(String text) {
            Map<String, String> f = fields(text);
            return new Settings("1".equals(f.get("charge")), number(f.get("at"), CHARGE_DEFAULT), "1".equals(f.get("low")),
                    number(f.get("below"), LOW_DEFAULT), "1".equals(f.get("notify")), "1".equals(f.get("alarm")));
        }
        @Override public boolean equals(Object o) { return o instanceof Settings && encode().equals(((Settings) o).encode()); }
        @Override public int hashCode() { return encode().hashCode(); }
    }

    /**
     * The alert choices made while simulating (the sheet's and Home's bar, #861 round 1): kept in memory per scooter,
     * never written over the scooter's saved alerts. A scooter with no choice of its own here shows its saved alerts.
     * They end with the simulation (clear) and when the simulated model changes, so another model starts from the
     * scooter's own alerts again (the iPhone's ChargeAlertHub.simulatedSettings).
     */
    public static final class Simulated {
        private final Map<String, Settings> chosen = new HashMap<>();
        private String model;
        /** What the alerts read as while simulating model for this scooter: its simulated choice, else saved. */
        public Settings shown(String profile, String model, Settings saved) {
            follow(model);
            Settings mine = profile == null ? null : chosen.get(profile);
            return mine == null ? saved : mine;
        }
        /** Holds a choice for this scooter and simulated model; false (nothing kept) without a scooter or settings. */
        public boolean set(String profile, String model, Settings next) {
            if (profile == null || profile.isEmpty() || next == null) return false;
            follow(model);
            chosen.put(profile, next);
            return true;
        }
        /** The simulation started or ended: every simulated choice goes. */
        public void clear() { chosen.clear(); model = null; }
        public boolean empty() { return chosen.isEmpty(); }
        /**
         * The simulated model as it is now, told on each change (ScooterService.changed): a different model clears the
         * choices at once, so switching the model away and back between reads never brings the old choice back.
         */
        public void model(String next) { follow(next); }
        private void follow(String next) {
            String m = next == null ? "" : next;
            if (!m.equals(model)) { chosen.clear(); model = m; }
        }
    }

    /** What persists between connections: the current charge session and the low-battery latch. */
    public static final class State {
        boolean session, lowLatched;
        /** firedAt: the highest level alerted this session (100 after Stop watching); 0 for none. */
        int startPct, bestPct, firedAt;
        long seenWall;
        public String encode() {
            return "session=" + bit(session) + ";start=" + startPct + ";best=" + bestPct + ";fired=" + firedAt + ";seen=" + seenWall + ";low=" + bit(lowLatched);
        }
        public static State decode(String text) {
            Map<String, String> f = fields(text);State s = new State();
            s.session = "1".equals(f.get("session"));s.lowLatched = "1".equals(f.get("low"));
            s.startPct = clamp(number(f.get("start"), 0));s.bestPct = clamp(number(f.get("best"), 0));s.firedAt = clamp(number(f.get("fired"), 0));
            try { s.seenWall = Long.parseLong(f.get("seen")); } catch (RuntimeException unreadable) { s.session = false; }
            if (s.session && s.startPct > s.bestPct) s.session = false;
            return s;
        }
    }

    private Settings settings;
    private final State state;
    private boolean dirty, watching, capped, paused;
    private long stoppedSince, watchSince, lostSince;
    private Integer lastPct;
    private boolean lastFresh;
    /**
     * A settings change, or an alert becoming deliverable, is measured against the next fresh reading first: what that
     * reading has already reached counts as handled, so choosing a level (or turning delivery on) never fires by itself.
     */
    private boolean chargeBaseline, lowBaseline;
    /** The previous step's effective on-states; null before the first step, which baselines nothing (a reconnect still alerts). */
    private Boolean wasChargeOn, wasLowOn;
    /** The previous step's fresh reading and when it ran: a change made between close steps is measured against it. */
    private Integer stepPct, stepState;
    private long stepMono;

    public ChargeAlertPolicy(Settings settings, State state) {
        this.settings = settings == null ? Settings.OFF : settings;this.state = state == null ? new State() : state;
    }

    public Settings settings() { return settings; }
    public State state() { return state; }
    /** True once after the persisted State changed; the caller saves it then. */
    public boolean takeDirty() { boolean was = dirty; dirty = false; return was; }
    /** A charge alert is armed for this charge: the caller may hold the connection (bounded by HOLD_MS). */
    public boolean watching() { return watching; }
    /** When the current watch must end at the latest, on the monotonic clock; 0 when not watching. */
    public long watchDeadline() { return watching ? watchSince + HOLD_MS : 0; }
    /** The last battery percentage seen (fresh or not) and whether the latest step had it fresh. */
    public Integer percent() { return lastPct; }
    public boolean percentFresh() { return lastFresh; }

    /**
     * Alerts fire on reaching a level, never on choosing one: a charge level this session already passed,
     * or a low level the battery is already under, counts as reached.
     */
    public void settings(Settings next) {
        if (next == null || next.equals(settings)) return;
        if (next.charge && (!settings.charge || next.chargeAt != settings.chargeAt) && state.session && state.bestPct >= next.chargeAt && state.firedAt < next.chargeAt) {
            state.firedAt = next.chargeAt;dirty = true;
        }
        // Measured at the next step: against the reading just before this change when steps were running, else (the
        // service doesn't step while alerts are off) against the next fresh reading.
        chargeBaseline |= next.charge;lowBaseline |= next.low;
        settings = next;
        if (!next.charge || !next.notify && !next.alarm) idle();
    }
    /** Stop watching: no charge alert for the rest of this charge; the next charge alerts as usual. */
    public void skip() { if (state.session && state.firedAt < 100) { state.firedAt = 100;dirty = true; } watching = false;watchSince = 0; }
    /** The owner opened Volt: a paused or timed-out watch may hold again. */
    public void resume() { capped = paused = false; }
    /** Not evaluated (alerts off, a model with a charge limit, sample data): nothing is watched meanwhile. */
    public void idle() { watching = false;watchSince = 0; }

    /**
     * One evaluation. offered: the model has no native charge limit (offered(DeviceDescriptor)). canNotify:
     * an alert notification would show (or Volt is open). Readings count only while connected and fresh.
     */
    public Event step(long nowMono, long nowWall, boolean offered, boolean canNotify, Link link,
            Double charging, long chargingMono, Double percent, long percentMono) {
        Event event = Event.NONE;
        boolean connected = link == Link.CONNECTED;
        boolean chargeOn = offered && settings.charge && settings.delivers(canNotify), lowOn = offered && settings.low && settings.delivers(canNotify);
        Integer pct = connected && fresh(percent, percentMono, nowMono) && percent >= 0 && percent <= 100 ? (int) Math.round(percent) : null;
        Integer state01 = connected && fresh(charging, chargingMono, nowMono) && (charging == 0 || charging == 1) ? charging.intValue() : null;
        if (pct != null) lastPct = pct;
        lastFresh = pct != null;
        if (wasChargeOn != null && chargeOn && !wasChargeOn) chargeBaseline = true;
        if (wasLowOn != null && lowOn && !wasLowOn) lowBaseline = true;
        wasChargeOn = chargeOn;wasLowOn = lowOn;
        boolean continuous = stepPct != null && stepState != null && stepMono > 0 && nowMono >= stepMono && nowMono - stepMono <= FRESH_MS;
        Integer basePct = continuous ? stepPct : pct, baseState = continuous ? stepState : state01;
        if ((lowBaseline || chargeBaseline) && basePct != null && baseState != null) {
            if (lowBaseline) {
                boolean under = basePct < settings.lowBelow;
                if (under != state.lowLatched) { state.lowLatched = under;dirty = true; }
                lowBaseline = false;
            }
            // Same completion rule as firing: charging at or past the level, or stopped at 99%+ for Full. Still charging at 99%
            // stays due, so a genuine finish later alerts.
            if (chargeBaseline) {
                boolean reached = baseState == 1 ? basePct >= settings.chargeAt : settings.chargeAt == 100 && basePct >= FULL_FROM;
                if (state.session && reached && state.firedAt < settings.chargeAt) { state.firedAt = settings.chargeAt;dirty = true; }
                chargeBaseline = false;
            }
        }
        stepPct = pct != null && state01 != null ? pct : null;stepState = stepPct != null ? state01 : null;stepMono = nowMono;
        if (connected) { lostSince = 0;paused = false; } else if (lostSince == 0) lostSince = nowMono;
        if (pct != null && state01 != null) {
            // Unseen for longer than a charge lasts, or the phone clock jumped back: that charge can't be told from a new one.
            if (state.session && (nowWall - state.seenWall > SESSION_GAP_MS || nowWall < state.seenWall - SEEN_STEP_MS)) end();
            // One point of reading noise allowed; a larger drop is a ride or a new charge.
            if (state.session && pct < state.bestPct - 1) end();
            if (state01 == 1) {
                stoppedSince = 0;
                if (!state.session) begin(pct, nowWall);
                seen(pct, nowWall);
                if (chargeOn && pct >= settings.chargeAt && due(settings.chargeAt)) event = fire(settings.chargeAt);
            } else if (state.session) {
                seen(pct, nowWall);
                if (chargeOn && settings.chargeAt == 100 && pct >= FULL_FROM && due(100)) event = fire(100);
                if (stoppedSince == 0 || nowMono < stoppedSince) stoppedSince = nowMono;
                else if (nowMono - stoppedSince > STOP_MS) end();
            }
            if (state01 == 0 && lowOn && !state.lowLatched && pct < settings.lowBelow) {
                state.lowLatched = true;dirty = true;if (event == Event.NONE) event = Event.LOW;
            }
        }
        if (pct != null && state.lowLatched && pct > settings.lowBelow + LOW_REARM) { state.lowLatched = false;dirty = true; }
        boolean want = chargeOn && state.session && due(settings.chargeAt) && !capped && !paused
                && (stoppedSince == 0 || nowMono - stoppedSince <= STOP_MS);
        if (want && !connected && (link == Link.LOST || nowMono - lostSince > RECONNECT_MS)) {
            want = false;
            if (watching) { paused = true;if (event == Event.NONE) event = Event.PAUSED; }
        }
        if (want && watchSince == 0) watchSince = nowMono;
        if (want && (nowMono - watchSince >= HOLD_MS || nowMono < watchSince)) {
            want = false;capped = true;if (event == Event.NONE) event = Event.TIME_LIMIT;
        }
        if (!want) watchSince = 0;
        watching = want;
        return event;
    }

    /** Not yet alerted at this level this session, and the session began below it (full counts from 99%). */
    private boolean due(int level) { return state.firedAt < level && state.startPct < (level >= 100 ? FULL_FROM : level); }
    private Event fire(int level) { state.firedAt = level;dirty = true;return level >= 100 ? Event.FULL : Event.CHARGE; }
    private void begin(int pct, long wall) {
        state.session = true;state.startPct = state.bestPct = pct;state.firedAt = 0;state.seenWall = wall;dirty = true;
        capped = false;watchSince = 0;
    }
    private void end() {
        if (state.session) dirty = true;
        state.session = false;state.startPct = state.bestPct = state.firedAt = 0;stoppedSince = 0;capped = false;
    }
    private void seen(int pct, long wall) {
        if (pct > state.bestPct) { state.bestPct = pct;dirty = true; }
        if (Math.abs(wall - state.seenWall) >= SEEN_STEP_MS) { state.seenWall = wall;dirty = true; }
    }
    private static boolean fresh(Double value, long mono, long now) {
        return value != null && Double.isFinite(value) && mono > 0 && now >= mono && now - mono <= FRESH_MS;
    }

    /**
     * Charge alerts are for scooters without a native charge limit: never where Volt offers the
     * charge_limit control (BleController.controlOffered's rule). A profile that never connected has no
     * model evidence and shows UT5 MAX rows, so it doesn't qualify either.
     */
    public static boolean offered(DeviceDescriptor d) {
        if (d == null || !d.simulated && d.pidSource() == DeviceDescriptor.PidSource.NONE) return false;
        return CapabilityResolver.decide("charge_limit", d, StatusFields.NONE, null).support != CapabilityResolver.Support.KNOWN_ENCODING;
    }

    /**
     * Why offered(d) is false, in the resolver's words, or null when alerts are offered: no scooter (NOT_CONNECTED), no
     * model evidence yet (MODEL_NOT_IDENTIFIED), or a model with its own charge limit (MODEL_EXCLUDED: the only case that
     * says the model lacks them).
     */
    public static CapabilityResolver.Reason missing(DeviceDescriptor d) {
        if (d == null) return CapabilityResolver.Reason.NOT_CONNECTED;
        if (!d.simulated && d.pidSource() == DeviceDescriptor.PidSource.NONE) return CapabilityResolver.Reason.MODEL_NOT_IDENTIFIED;
        return offered(d) ? null : CapabilityResolver.Reason.MODEL_EXCLUDED;
    }

    /**
     * The level the dashboard counts down to while charging: the charge alert's, on a model that offers alerts, until
     * the battery reaches it (rounded as step() rounds). Null when alerts aren't offered, the alert is off or set to
     * Full (the time to full already shows that), it's been reached, or the battery reading isn't usable.
     */
    public static Integer countdownLevel(boolean offered, Settings settings, Double percent) {
        if (!offered || settings == null || !settings.charge || settings.chargeAt >= 100) return null;
        if (percent == null || !Double.isFinite(percent) || percent < 0 || percent > 100) return null;
        return Math.round(percent) >= settings.chargeAt ? null : Integer.valueOf(settings.chargeAt);
    }

    /**
     * What Home's Charge alerts shortcut shows: null when this scooter has no charge alerts (a model with a built-in
     * charge limit, or none selected), 0 when the charge alert is off, else its level (100 is Full; levelText words it).
     */
    public static Integer shortcutLevel(boolean offered, Settings settings) {
        if (!offered) return null;
        return settings == null || !settings.charge ? Integer.valueOf(0) : Integer.valueOf(settings.chargeAt);
    }

    /**
     * The low-battery alert's level for Home's Battery alerts shortcut while it is the only alert on, so the tile reads
     * "Low 20%" rather than Off; null when alerts aren't offered, no settings were read, the charge alert is on (its level
     * shows, shortcutLevel) or the low alert is off.
     */
    public static Integer shortcutLow(boolean offered, Settings settings) {
        if (!offered || settings == null || settings.charge || !settings.low) return null;
        return Integer.valueOf(settings.lowBelow);
    }

    // Notification wording, kept here so the formatting is unit-tested.
    public static String levelText(int level) { return level >= 100 ? T.chargingAlertLevelFull() : T.fmtPercent(Fmt.integer(level)); }
    public static String watchTitle(int target) { return target >= 100 ? T.chargingAlertWatchFull() : T.chargingAlertWatchTitle(Fmt.integer(target)); }
    /** "42% now · alert at 80%"; a stale reading says "Last seen" instead of passing for live. */
    public static String watchText(Integer percent, boolean fresh, int target) {
        String goal = target >= 100 ? "alert when full" : "alert at " + target + "%";
        if (percent == null) return Character.toUpperCase(goal.charAt(0)) + goal.substring(1);
        return (fresh ? percent + "% now · " : "Last seen " + percent + "% · ") + goal;
    }
    /** Determinate progress on a 0–target bar (stable across reconnects); -1 hides the bar when nothing was seen. */
    public static int watchProgress(Integer percent, int target) { return percent == null ? -1 : Math.max(0, Math.min(target, percent)); }
    public static String alertTitle(Event event, int level) {
        return event == Event.FULL ? T.chargingAlertTitleFull() : event == Event.LOW ? T.chargingAlertTitleLow() : event == Event.CHARGE ? T.chargingAlertTitleCharged(Fmt.integer(level)) : T.chargingAlertTitlePaused();
    }
    public static String alertText(Event event, String scooter, int percent) {
        if (event == Event.PAUSED) return T.chargingAlertTextPaused(scooter);
        if (event == Event.TIME_LIMIT) return T.chargingAlertTextTimeLimit(HOLD_MS / 3_600_000L, HOLD_MS / 3_600_000L);
        return T.chargingAlertTextLevel(scooter, Fmt.integer(percent));
    }

    private static int snap(int value, int min, int max) {
        int v = Math.max(min, Math.min(max, value));return min + Math.round((v - min) / (float) STEP) * STEP;
    }
    private static int clamp(int value) { return Math.max(0, Math.min(100, value)); }
    private static String bit(boolean value) { return value ? "1" : "0"; }
    private static int number(String text, int fallback) { try { return Integer.parseInt(text); } catch (RuntimeException unreadable) { return fallback; } }
    private static Map<String, String> fields(String text) {
        Map<String, String> out = new HashMap<>();if (text == null) return out;
        for (String part : text.split(";")) { int at = part.indexOf('=');if (at > 0) out.put(part.substring(0, at).trim(), part.substring(at + 1).trim()); }
        return out;
    }
}
