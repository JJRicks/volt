package com.jjricks.volt;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStreamWriter;
import java.io.Writer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Locale;

/**
 * The iPhone parity kit's golden cases for the rides list's parity lane P4 (ios/Parity/rides-list-v1.json): All rides'
 * route thumbnails (RidesScreen.readThumb's outline of a phone journal's GPS rows, and RouteThumb.onDraw's geometry in
 * its 52 x 40 square) and the count line's stored size (RidesScreen.storageSize and updateHistoryCount).
 *
 * RidesScreen is an Android view and can't run on the JVM, so readThumb (without its basemap box), RouteThumb's drawing
 * arithmetic and storageSize are copied here from it, one for one. Synthetic journals only.
 */
final class ParityExportRideList {
    private ParityExportRideList() {}

    static String build() throws Exception {
        ParityExport.Json out = new ParityExport.Json();
        File folder = java.nio.file.Files.createTempDirectory("volt-ride-list").toFile();
        try {
            out.open('{');
            out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportRideList.java")
                    .key("covers").str("RidesScreen.readThumb, RouteThumb.onDraw's geometry (52 x 40, inset 7), storageSize and updateHistoryCount");
            out.key("journals").open('[');
            String[][] journals = journals();
            for (String[] journal : journals) {
                File file = new File(folder, journal[0] + "-phone.csv");
                try (Writer w = new OutputStreamWriter(new FileOutputStream(file), StandardCharsets.UTF_8)) { w.write(journal[1]); }
                float[] route = readThumb(file);
                out.open('{').key("name").str(journal[0]).key("journal").str(journal[1]);
                out.key("outline").open('[');
                for (float v : route) out.num(Float.floatToIntBits(v));
                out.close(']');
                out.key("drawing");
                drawing(out, route, 52, 40, 7);
                out.close('}');
            }
            out.close(']');
            out.key("sizes").open('[');
            long[] sizes = {0, -5, 1, 499, 500, 501, 999, 1000, 1499, 1500, 2500, 999_499, 999_500, 999_999, 1_000_000, 1_049_999,
                    1_050_000, 1_150_000, 3_450_000, 12_345_678, 999_999_999_999L};
            for (long bytes : sizes) {
                out.open('{').key("bytes").num(bytes).key("size").str(storageSize(bytes));
                out.key("counts").open('[');
                for (int saved : new int[]{0, 1, 2, 12}) out.str(historyCount(saved, bytes));
                out.close(']').close('}');
            }
            out.close(']');
            out.close('}');
        } finally {
            File[] files = folder.listFiles();
            if (files != null) for (File f : files) f.delete();
            folder.delete();
        }
        return out.toString();
    }

    /** Synthetic phone journals: name, then the file's text. */
    private static String[][] journals() {
        String head = "VOLT_PHONE_RIDE_V1\nSTART,1700000000000,0,\n";
        StringBuilder loop = new StringBuilder(head);
        for (int i = 0; i < 200; i++) {
            double t = i / 199.0 * 2 * Math.PI;
            double lat = 45.52 + 0.010 * Math.sin(t) + 0.003 * Math.sin(3 * t), lon = -122.68 + 0.020 * (1 - Math.cos(t)) - 0.004 * Math.sin(2 * t);
            loop.append("GPS,").append(1700000000000L + i * 1000L).append(',').append(i * 1000L).append(',')
                    .append(String.format(Locale.ROOT, "%.7f", lat)).append(',').append(String.format(Locale.ROOT, "%.7f", lon))
                    .append(',').append(i % 9 == 0 ? "12.5" : "4.0").append(",3.1,90.0,120.0\n");
            if (i % 37 == 0) loop.append("TELEMETRY,1,2,speed_kmh,18.0\nPRESSURE,1,2,1013.2\n");
        }
        loop.append("STOP,1700000200000,200000,\n");
        StringBuilder rejects = new StringBuilder(head);
        rejects.append("GPS,1,1,45.5,-122.6,36,0,0,0\n")      // too inaccurate
                .append("GPS,1,1,45.5,-122.6,-1,0,0,0\n")      // negative accuracy
                .append("GPS,1,1,NaN,-122.6,5,0,0,0\n")        // no latitude
                .append("GPS,1,1,91,-122.6,5,0,0,0\n")         // off the globe
                .append("GPS,1,1,45.5,181,5,0,0,0\n")
                .append("GPS,1,1,45.5,-122.6\n")               // short row
                .append("GPS,1,1,abc,-122.6,5,0,0,0\n")        // not a number
                .append("GPS ,1,1,45.5,-122.6,5,0,0,0\n")      // not a GPS row
                .append("gps,1,1,45.5,-122.6,5,0,0,0\n")
                .append("GPS,1,1,45.50,-122.60,35,0,0,0\r\n")  // kept: accuracy 35, a CRLF line
                .append("GPS,1,1, 45.51 ,-122.62,0,0,0,0\r")   // kept: spaces around a number, a CR line
                .append("GPS,1,1,45.515,-122.59,7.5f,,,\n");   // kept: Java's float suffix
        StringBuilder north = new StringBuilder(head);
        for (int i = 0; i < 40; i++) north.append("GPS,1,1,").append(String.format(Locale.ROOT, "%.6f", 47.0 + i * 0.0005)).append(",-121.000100,3,0,0,0\n");
        StringBuilder polar = new StringBuilder(head);
        for (int i = 0; i < 70; i++) polar.append("GPS,1,1,").append(String.format(Locale.ROOT, "%.6f", 89.9 - i * 0.00001)).append(',')
                .append(String.format(Locale.ROOT, "%.6f", 10.0 + i * 0.01)).append(",3,0,0,0\n");
        StringBuilder two = new StringBuilder(head);
        two.append("GPS,1,1,51.5,-0.12,3,0,0,0\n").append("GPS,1,1,51.5004,-0.1194,3,0,0,0\n");
        StringBuilder sixtyFive = new StringBuilder(head);
        for (int i = 0; i < 65; i++) sixtyFive.append("GPS,1,1,").append(String.format(Locale.ROOT, "%.6f", -33.86 + (i % 5) * 0.0002)).append(',')
                .append(String.format(Locale.ROOT, "%.6f", 151.2 + i * 0.0003)).append(",8,0,0,0\n");
        return new String[][]{
                {"empty", ""},
                {"no-gps", head + "TELEMETRY,1,2,speed_kmh,18.0\nSTOP,3,4,\n"},
                {"one-fix", head + "GPS,1,1,40.7128,-74.006,4,0,0,0\n"},
                {"still", head + "GPS,1,1,40.7128,-74.006,4,0,0,0\nGPS,2,2,40.7128,-74.006,4,0,0,0\nGPS,3,3,40.7128,-74.006,9,0,0,0\n"},
                {"two-fixes", two.toString()},
                {"loop-200", loop.toString()},
                {"rejects", rejects.toString()},
                {"north-south", north.toString()},
                {"polar", polar.toString()},
                {"sixty-five", sixtyFive.toString()},
        };
    }

    // ---- RidesScreen, copied one for one ----

    private static final float[] NO_ROUTE = new float[0];

    /** RidesScreen.readThumb(file, null). */
    static float[] readThumb(File file) {
        if (!file.isFile() || file.length() > 16L * 1024 * 1024) return NO_ROUTE;
        ArrayList<double[]> fixes = new ArrayList<double[]>();
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(new FileInputStream(file), "UTF-8"))) {
            String line;
            while ((line = reader.readLine()) != null) {
                if (Thread.currentThread().isInterrupted()) return null;
                if (!line.startsWith("GPS,")) continue;
                String[] v = line.split(",", -1); if (v.length < 6) continue;
                try {
                    double lat = Double.parseDouble(v[3]), lon = Double.parseDouble(v[4]), accuracy = Double.parseDouble(v[5]);
                    if (Double.isNaN(lat) || Double.isNaN(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180 || !(accuracy >= 0 && accuracy <= 35)) continue;
                    fixes.add(new double[]{lat, lon});
                } catch (NumberFormatException ignored) { }
            }
        } catch (IOException | RuntimeException e) { return NO_ROUTE; }
        if (fixes.isEmpty()) return NO_ROUTE;
        int count = Math.min(64, fixes.size());
        double latitude = 0; for (double[] fix : fixes) latitude += fix[0]; latitude /= fixes.size();
        double cos = Math.max(.05, Math.cos(Math.toRadians(latitude)));
        double[] xs = new double[count], ys = new double[count];
        double minX = Double.MAX_VALUE, maxX = -Double.MAX_VALUE, minY = Double.MAX_VALUE, maxY = -Double.MAX_VALUE;
        for (int i = 0; i < count; i++) {
            double[] fix = fixes.get(count <= 1 ? 0 : (int) ((long) i * (fixes.size() - 1) / (count - 1)));
            xs[i] = fix[1] * cos; ys[i] = -fix[0];
            minX = Math.min(minX, xs[i]); maxX = Math.max(maxX, xs[i]); minY = Math.min(minY, ys[i]); maxY = Math.max(maxY, ys[i]);
        }
        double span = Math.max(maxX - minX, maxY - minY);
        float[] result = new float[2 + 2 * count];
        if (span < 1e-7) { result[0] = 0; result[1] = 0; for (int i = 0; i < count; i++) { result[2 + 2 * i] = 0; result[3 + 2 * i] = 0; } return result; }
        result[0] = (float) ((maxX - minX) / span); result[1] = (float) ((maxY - minY) / span);
        for (int i = 0; i < count; i++) { result[2 + 2 * i] = (float) ((xs[i] - minX) / span); result[3 + 2 * i] = (float) ((ys[i] - minY) / span); }
        return result;
    }

    /** RouteThumb.onDraw's arithmetic (dp = 1): "placeholder", a dot, or the line's points. */
    private static void drawing(ParityExport.Json out, float[] route, float width, float height, float insetDp) {
        out.open('{');
        boolean placeholder = route == null || route.length < 4;
        if (placeholder) { out.key("kind").str("placeholder").close('}'); return; }
        float inset = insetDp, w = width - 2 * inset, h = height - 2 * inset;
        float scale = Math.min(w / Math.max(1e-4f, route[0]), h / Math.max(1e-4f, route[1]));
        if (route[0] < 1e-4f && route[1] < 1e-4f) scale = 0;
        float ox = inset + (w - route[0] * scale) / 2, oy = inset + (h - route[1] * scale) / 2;
        if (route.length == 4 || scale == 0) {
            out.key("kind").str("dot").key("points").open('[').dbl(ox + route[2] * scale).dbl(oy + route[3] * scale).close(']').close('}');
            return;
        }
        out.key("kind").str("line").key("points").open('[');
        out.dbl(ox + route[2] * scale).dbl(oy + route[3] * scale);
        for (int i = 4; i + 1 < route.length; i += 2) out.dbl(ox + route[i] * scale).dbl(oy + route[i + 1] * scale);
        out.close(']').close('}');
    }

    /** RidesScreen.storageSize. */
    private static String storageSize(long bytes) {
        if (bytes <= 0) return "";
        return bytes < 1000 * 1000 ? T.fmtQuantity(Fmt.decimal(Locale.US, Math.max(1, bytes / 1000.0), 0), T.ridesUnitKilobyte()) : T.fmtQuantity(Fmt.decimal(Locale.US, bytes / 1e6, 1), T.ridesUnitMegabyte());
    }

    /** RidesScreen.updateHistoryCount's text. */
    private static String historyCount(int savedCount, long storedBytes) {
        String count = savedCount == 0 ? T.ridesHistoryNone() : T.ridesHistoryCount(savedCount, savedCount);
        String storageText = storageSize(storedBytes);
        return storageText.isEmpty() ? count : count + " · " + storageText;
    }
}
