package com.jjricks.volt;

import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

/**
 * The iPhone parity kit's golden cases for control option names in the shown language (ios/Parity/option-text-v1.json,
 * replayed by ios/VoltKit/Tests/VoltKitTests/OptionTextParityTests.swift): ScooterCommands.shown's message for each
 * English option or value label, as its catalog key, plural quantity and arguments (a message argument nested), or null
 * where the text shows as it is (Msg.verbatim). The text each message renders is the text catalog's own parity
 * (text-v1.json); these cases pin which message an option becomes.
 *
 * Inputs: every catalogue and OEM-only feature's options and its valueLabel for each value from min to max (by step,
 * at most 400 per feature), then labels the variants use (sentinels, shown values) and edges of ScooterCommands.number
 * (two numbers, none, a non-ASCII digit, past Integer.MAX_VALUE).
 */
final class ParityExportOptionText {
    private ParityExportOptionText() { }

    static final String[] EXTRA = {"Default (80%)", "Default (100%)", "6 hours", "1 hour", "0 hours", "12 hours", "80 %", "80%",
            "Sound 2", "Sound 10", "25 km/h", "0 km/h", "Eco", "Turbo", "Sport", "12", "1 2", "Level ٣", "٣ km/h", "abc", "",
            "Off", "On", "99999999999 km/h", "2147483647%", "2147483648%", "Miles / mph", "Kilometers / km/h", "Ice blue", "25 mph"};

    static String build() {
        Set<String> inputs = new LinkedHashSet<>();
        List<ScooterCommands.Feature> features = new ArrayList<>(ScooterCommands.catalog());
        features.addAll(ScooterCommands.oemOnly());
        for (ScooterCommands.Feature f : features) {
            for (String option : f.options) inputs.add(option);
            int step = Math.max(1, f.step), count = 0;
            for (long v = f.min; v <= f.max && count < 400; v += step, count++) inputs.add(f.valueLabel((int) v));
        }
        for (String extra : EXTRA) inputs.add(extra);
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportOptionText.java")
                .key("covers").str("ScooterCommands.shown (Options.BY_ENGLISH, number templates, verbatim) and Options.IDS");
        out.key("optionKeys").open('[');
        for (int id : ScooterCommands.Options.ids()) out.str(T.key(id));
        out.close(']');
        out.key("cases").open('[');
        for (String english : inputs) {
            out.open('{').key("english").str(english).key("message");
            Msg msg = ScooterCommands.shown(english);
            if (msg.id() == Msg.VERBATIM) out.nul(); else message(out, msg);
            out.close('}');
        }
        out.close(']');
        out.close('}');
        return out.toString();
    }

    private static void message(ParityExport.Json out, Msg msg) {
        out.open('{').key("key").str(T.key(msg.id()));
        if (msg.isPlural()) out.key("quantity").num(msg.quantity());
        out.key("args").open('[');
        for (Object arg : msg.args()) {
            if (arg instanceof Msg) {
                Msg inner = (Msg) arg;
                if (inner.id() == Msg.VERBATIM) out.open('{').key("text").str(inner.english()).close('}');
                else { out.open('{').key("message"); message(out, inner); out.close('}'); }
            } else if (arg instanceof Number) out.open('{').key("number").num(((Number) arg).longValue()).close('}');
            else out.open('{').key("text").str(arg.toString()).close('}');
        }
        out.close(']').close('}');
    }
}
