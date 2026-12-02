package com.jjricks.volt;

/** Charge age: observed starts, unseen starts, inference, resets and bounded memory. */
public final class ChargeProgressTrackerTest {
    private static int checks;
    private static void check(boolean value, String message) { checks++; if (!value) throw new AssertionError(message); }
    private static final long T0 = 50_000_000L, MIN = 60_000L;

    /**
     * finish-v13's inputs: minutes at the charge's highest level (from a step seen into it) and the held peak current,
     * through every way in and out: first sight, a step, a flicker down and back, a reconnect inside the silence limit, a
     * long silence, unplugging, another scooter, a reset and a restart (a new tracker).
     */
    private static void levelAndPeak() {
        ChargeProgressTracker t = new ChargeProgressTracker();
        t.observe("a", false, null, null, T0);
        t.observe("a", true, 95d, 1.27, T0 + MIN);
        ChargeProgressTracker.Progress p = t.progress("a", T0 + 2 * MIN);
        check(Math.abs(p.levelMinutes - 1) < 1e-9, "The first level seen counts from first sight (review F02)");
        check(Double.isNaN(p.peakAmps), "One reading sets no peak");
        t.observe("a", true, 95d, 3.5, T0 + 2 * MIN);
        t.observe("a", true, 95d, 1.27, T0 + 3 * MIN);
        check(Math.abs(t.progress("a", T0 + 3 * MIN).peakAmps - 1.27) < 1e-9, "A stray reading never sets the peak");
        t.observe("a", true, 96d, 1.27, T0 + 4 * MIN);
        check(Math.abs(t.progress("a", T0 + 14 * MIN).levelMinutes - 10) < 1e-9, "A step up starts the level's clock");
        t.observe("a", true, 95d, 1.2, T0 + 15 * MIN);
        check(Double.isNaN(t.progress("a", T0 + 15 * MIN).levelMinutes), "Below the highest level there is no level clock");
        t.observe("a", true, 96d, 1.1, T0 + 16 * MIN);
        check(Math.abs(t.progress("a", T0 + 16 * MIN).levelMinutes - 12) < 1e-9, "A flicker down and back keeps the first step's time");
        check(Math.abs(t.progress("a", T0 + 16 * MIN).peakAmps - 1.27) < 1e-9, "A fading current keeps the peak");
        t.observe("a", true, 96d, .9, T0 + 40 * MIN);
        check(Math.abs(t.progress("a", T0 + 40 * MIN).levelMinutes - 36) < 1e-9, "Volt's own reconnect inside the silence limit keeps the clock");
        t.observe("a", true, 96d, .8, T0 + 40 * MIN + ChargeProgressTracker.MAX_SILENCE_MS + 1);
        p = t.progress("a", T0 + 72 * MIN);
        check(Math.abs(p.levelMinutes - 2) < 1e-3 && Double.isNaN(p.peakAmps), "A long silence is a new charge: its level from first sight, no peak");
        t.observe("a", true, 97d, .8, T0 + 73 * MIN);
        check(Math.abs(t.progress("a", T0 + 74 * MIN).levelMinutes - 1) < 1e-9, "The new charge's step starts its own clock");
        t.observe("a", false, 97d, 0d, T0 + 75 * MIN);
        check(t.progress("a", T0 + 75 * MIN) == null, "Unplugged: no charge");
        t.observe("a", true, 97d, .8, T0 + 76 * MIN);
        check(t.progress("a", T0 + 76 * MIN).levelMinutes == 0, "Plugged in again: the level counts from first sight");
        t.observe("b", true, 97d, .8, T0 + 77 * MIN);
        check(t.progress("a", T0 + 77 * MIN) == null && Double.isNaN(t.progress("b", T0 + 77 * MIN).peakAmps), "Another scooter starts afresh");
        t.reset();
        check(t.progress("b", T0 + 78 * MIN) == null, "Reset forgets the level and the peak");
        ChargeProgressTracker restarted = new ChargeProgressTracker();
        restarted.observe("a", true, 96d, .7, T0 + 80 * MIN);
        check(Math.abs(restarted.progress("a", T0 + 81 * MIN).levelMinutes - 1) < 1e-9, "After a restart the level counts from first sight");

        // Review F04: the same frame observed on every service update counts once toward the held peak.
        ChargeProgressTracker frames = new ChargeProgressTracker();
        frames.observe("a", true, 50d, 1.27, T0, T0);
        frames.observe("a", true, 50d, 1.27, T0 + 10_000, T0 + 10_000);
        for (int again = 0; again < 4; again++) frames.observe("a", true, 50d, 2.0, T0 + 20_000, T0 + 20_000 + again * 1000);
        frames.observe("a", true, 50d, 1.27, T0 + 30_000, T0 + 30_000);
        frames.observe("a", true, 50d, 1.27, T0 + 40_000, T0 + 40_000);
        check(Math.abs(frames.progress("a", T0 + 40_000).peakAmps - 1.27) < 1e-9, "A stray frame seen four times set the peak");
        check(frames.progress("a", T0 + 40_000).lowMinutes == 0, "Full current now");
        frames.observe("a", true, 50d, 1.0, T0 + 50_000, T0 + 50_000);
        frames.observe("a", true, 50d, 1.0, T0 + 60_000, T0 + 60_000);
        check(Math.abs(frames.progress("a", T0 + 110_000).lowMinutes - 20 / 60d) < 1e-9, "The low current's time counts its frames, not the clock");
        frames.observe("a", true, 50d, 1.0, T0 + 60_000, T0 + 200_000);
        check(Math.abs(frames.progress("a", T0 + 200_000).peakAmps - 1.27) < 1e-9, "A repeat changes nothing");
        // Round 2 F04: a gap over FRAME_GAP_MS pauses the hold: the gap's time never counts, the time before it is kept.
        frames.observe("a", true, 50d, 1.0, T0 + 240_000, T0 + 240_000);
        check(Math.abs(frames.progress("a", T0 + 240_000).lowMinutes - 20 / 60d) < 1e-9, "A 3-minute gap adds nothing to the hold");
        frames.observe("a", true, 50d, 1.0, T0 + 250_000, T0 + 250_000);
        check(Math.abs(frames.progress("a", T0 + 250_000).lowMinutes - 30 / 60d) < 1e-9, "Frames after the gap count again");
        frames.observe("a", true, 50d, 1.27, T0 + 260_000, T0 + 260_000);
        check(frames.progress("a", T0 + 260_000).lowMinutes == 0, "Full current again: no hold");

        // Round 2 F01 (the rule table): a lost link keeps the session, the peak and the level clock; on the first frame
        // after it, a current up to RECONNECT_STRONGER times the peak keeps the peak, a stronger one starts it again.
        ChargeProgressTracker drop = new ChargeProgressTracker();
        drop.observe("a", false, null, null, T0 - 1000, T0 - 1000);
        for (int i = 0; i <= 12; i++) drop.observe("a", true, 96d, i < 6 ? 1.27 : 1.0, T0 + i * 10_000L, T0 + i * 10_000L);
        ChargeProgressTracker.Progress before = drop.progress("a", T0 + 120_000);
        drop.linkLost();
        drop.linkLost();
        ChargeProgressTracker.Progress lost = drop.progress("a", T0 + 130_000);
        check(Math.abs(lost.peakAmps - 1.27) < 1e-9 && lost.lowMinutes == before.lowMinutes && lost.startObserved && Math.abs(lost.levelMinutes - 130 / 60d) < 1e-9,
                "A lost link keeps the session, the peak, the hold and the level");
        drop.observe("a", true, 96d, .95, T0 + 300_000, T0 + 300_000);
        check(Math.abs(drop.progress("a", T0 + 300_000).peakAmps - 1.27) < 1e-9 && drop.progress("a", T0 + 300_000).lowMinutes == before.lowMinutes,
                "Back at a faded current: the peak and the hold stand (the gap adds nothing)");
        drop.linkLost();
        drop.observe("a", true, 96d, 1.27 * 1.08, T0 + 400_000, T0 + 400_000);
        check(Math.abs(drop.progress("a", T0 + 400_000).peakAmps - 1.27) < 1e-9, "Back at up to 1.1 times the peak: the same charger");
        drop.linkLost();
        drop.observe("a", true, 96d, 2.0, T0 + 500_000, T0 + 500_000);
        check(Double.isNaN(drop.progress("a", T0 + 500_000).peakAmps) && drop.progress("a", T0 + 500_000).startObserved,
                "Back above 1.1 times the peak: a stronger charger, the peak starts again; the session stays");
        drop.observe("a", true, 96d, 2.0, T0 + 510_000, T0 + 510_000);
        drop.observe("a", true, 96d, 2.0, T0 + 520_000, T0 + 520_000);
        check(Math.abs(drop.progress("a", T0 + 520_000).peakAmps - 2.0) < 1e-9, "Three new frames make its peak");

        // Round 2 F02 (the rule table): a charge end seen only on the background path ends the session as observe's
        // charging false does, and a plug-in within START_GRACE_MS is a seen start.
        drop.chargeEnded("a", T0 + 600_000);
        check(drop.progress("a", T0 + 600_000) == null, "A background charge end ends the session");
        drop.observe("a", true, 96d, .8, T0 + 700_000, T0 + 700_000);
        ChargeProgressTracker.Progress replug = drop.progress("a", T0 + 700_000);
        check(replug.startObserved && replug.ageMinutes == 0 && Double.isNaN(replug.peakAmps) && replug.levelMinutes == 0,
                "The replug is a seen start, with no old peak or level");
        drop.chargeEnded("a", T0 + 800_000);
        drop.observe("a", true, 96d, .8, T0 + 800_000 + ChargeProgressTracker.START_GRACE_MS + 1, T0 + 800_000 + ChargeProgressTracker.START_GRACE_MS + 1);
        check(!drop.progress("a", T0 + 800_000 + ChargeProgressTracker.START_GRACE_MS + 1).startObserved, "A plug-in after the grace is not a seen start");
        drop.chargeEnded("b", T0 + 900_000);
        check(drop.progress("a", T0 + 900_000) == null, "Another scooter's end is that scooter's, as observe's");
    }

    public static void main(String[] args) {
        ChargeProgressTracker t = new ChargeProgressTracker();
        check(t.progress("a", T0) == null, "No charge, no progress");
        t.observe("a", false, 40d, 0d, T0);
        t.observe("a", true, 40d, 2.3, T0 + MIN);
        ChargeProgressTracker.Progress p = t.progress("a", T0 + 21 * MIN);
        check(p.startObserved && Math.abs(p.ageMinutes - 20) < 1e-9 && p.startSoc == 40, "A seen start gives exact age and start percentage");
        check(t.progress("b", T0 + 21 * MIN) == null, "Progress belongs to one profile");
        t.observe("a", null, 41d, 2.2, T0 + 22 * MIN);
        check(t.progress("a", T0 + 22 * MIN).startObserved, "A stale charging state changes nothing");
        t.observe("a", true, 38d, 2.2, T0 + 23 * MIN);
        check(!t.progress("a", T0 + 23 * MIN).startObserved, "A falling percentage is a different charge");

        ChargeProgressTracker late = new ChargeProgressTracker();
        late.observe("a", false, 40d, 0d, T0);
        late.observe("a", true, 40d, 2.3, T0 + 6 * MIN);
        check(!late.progress("a", T0 + 6 * MIN).startObserved, "A start after the grace period is not claimed as seen");

        ChargeProgressTracker unseen = new ChargeProgressTracker();
        for (int i = 0; i <= 40; i++) {
            double amps = 1.94 * (1 + Ut5MaxStockPackModel.DECAY_DISPLAY * Math.exp(-(i * .5) / 25));
            unseen.observe("a", true, 30d + i / 20d, amps, T0 + i * 30_000L);
            ChargeProgressTracker.Progress q = unseen.progress("a", T0 + i * 30_000L);
            if (i * .5 < Ut5MaxStockPackModel.AGE_INFERENCE_MINUTES)
                check(!q.ageInferred && Math.abs(q.ageMinutes - i * .5) < 1e-9, "Until inference, an unseen start is assumed at first sight");
        }
        ChargeProgressTracker.Progress fresh = unseen.progress("a", T0 + 20 * MIN);
        check(fresh.ageInferred && Math.abs(fresh.ageMinutes - 20) < 1e-9 && fresh.startSoc == 30, "A decaying current confirms a fresh charge");

        ChargeProgressTracker settled = new ChargeProgressTracker();
        for (int i = 0; i <= 40; i++) settled.observe("a", true, 60d, 2.17, T0 + i * 30_000L);
        ChargeProgressTracker.Progress flat = settled.progress("a", T0 + 20 * MIN);
        check(flat.ageInferred && flat.ageMinutes >= 600, "A flat current is recognized as a settled charge");

        settled.observe("a", true, 60d, 2.17, T0 + 20 * MIN + ChargeProgressTracker.MAX_SILENCE_MS + 1);
        check(!settled.progress("a", T0 + 51 * MIN).ageInferred, "A long silence starts a new charge");
        settled.observe("b", true, 60d, 2.17, T0 + 52 * MIN);
        check(settled.progress("a", T0 + 52 * MIN) == null && settled.progress("b", T0 + 52 * MIN) != null, "Switching scooters restarts tracking");
        settled.reset();
        check(settled.progress("b", T0 + 53 * MIN) == null, "Reset forgets the charge");

        ChargeProgressTracker longer = new ChargeProgressTracker();
        for (int i = 0; i <= 2000; i++) longer.observe("a", true, 20d + i / 100d, 2.0, T0 + i * 30_000L);
        ChargeProgressTracker.Progress kept = longer.progress("a", T0 + 2000 * 30_000L);
        check(kept != null && kept.ageInferred && kept.startSoc == 20, "A long watched charge stays bounded and keeps its start");
        levelAndPeak();
        System.out.println("ChargeProgressTracker: " + checks + " checks passed");
    }
}
