package com.jjricks.volt;

/**
 * The iPhone parity kit's golden cases for when the scooter's connection is kept out of sight
 * (ios/Parity/connection-v1.json; ios/README.md, "Parity kit"): WorkReasons over every combination of its six reasons,
 * with every answer it gives ScooterService (keepsWorking, ongoing, both keepsServiceUp and skipsTenSecondStop), the
 * background deadline ScooterService arms on leaving Volt, and the Background connection switch's key, default and
 * wording (MoreScreen) with the paused status BleController.suspend shows.
 */
final class ParityExportConnection {
    private ParityExportConnection() {}

    /** ScooterService.applyVisibility, stopAfterChargeLive and the simulation's applyWorkPolicy arm this many ms. */
    static final long BACKGROUND_STOP_MS = 10000;
    /** ScooterService.BACKGROUND_CONNECTION and BleController.workAllowed's key (ScooterService needs Android to compile). */
    static final String BACKGROUND_CONNECTION = "background_connection";

    static String connection() {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportConnection.java")
                .key("covers").str("WorkReasons (every reason combination and every answer), ScooterService's background deadline, "
                        + "and MoreScreen's Background connection switch (key, default, wording) with BleController.suspend's status");
        out.key("backgroundStopMs").num(BACKGROUND_STOP_MS);
        out.key("setting").open('{')
                .key("key").str(BACKGROUND_CONNECTION).key("default").bool(false)
                .key("autoConnectKey").str("auto_connect").key("autoConnectDefault").bool(true)
                .close('}');
        out.key("words").open('{')
                .key("section").str(T.morePrefsConnection())
                .key("autoConnect").str(T.morePrefsAutoConnect())
                .key("background").str(T.morePrefsBackground())
                .key("backgroundSub").str(T.morePrefsBackgroundSub())
                .key("paused").str(T.bleStatusPaused())
                .key("disconnected").str(T.bleStatusDisconnected())
                .close('}');
        out.key("cases").open('[');
        boolean[] tf = {false, true};
        for (int mask = 0; mask < 64; mask++) {
            boolean recording = (mask & 1) != 0, chargeRecording = (mask & 2) != 0, holding = (mask & 4) != 0,
                    chargeAlertHold = (mask & 8) != 0, chargeLiveHold = (mask & 16) != 0, phoneSaving = (mask & 32) != 0;
            WorkReasons r = new WorkReasons(recording, chargeRecording, holding, chargeAlertHold, chargeLiveHold, phoneSaving);
            out.open('{')
                    .key("recording").bool(recording).key("chargeRecording").bool(chargeRecording).key("holding").bool(holding)
                    .key("chargeAlertHold").bool(chargeAlertHold).key("chargeLiveHold").bool(chargeLiveHold).key("phoneSaving").bool(phoneSaving)
                    .key("keepsWorking").bool(r.keepsWorking());
            out.key("ongoing").open('[');
            for (boolean connected : tf) out.bool(r.ongoing(connected));
            out.close(']');
            // [visible][backgroundConnection], then the same with simulating in front: [simulating][visible][backgroundConnection].
            out.key("keepsServiceUp").open('[');
            for (boolean visible : tf) for (boolean background : tf) out.bool(r.keepsServiceUp(visible, background));
            out.close(']');
            out.key("keepsServiceUpSimulating").open('[');
            for (boolean simulating : tf) for (boolean visible : tf) for (boolean background : tf)
                out.bool(r.keepsServiceUp(visible, background, simulating));
            out.close(']');
            out.key("skipsTenSecondStop").open('[');
            for (boolean leaving : tf) for (boolean background : tf) out.bool(r.skipsTenSecondStop(leaving, background));
            out.close(']');
            out.close('}');
        }
        out.close(']');
        out.close('}');
        return out.toString();
    }
}
