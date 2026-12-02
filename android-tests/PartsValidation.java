package com.jjricks.volt.tests;

import android.os.Bundle;

/**
 * Runs one {@link ValidationPart}, named by {@code -e part <class name>} (for example {@code -e part
 * ChargeTimeSizeValidation}); every other argument goes to the part as it would to its own instrumentation. One
 * {@code <instrumentation>} element for many validations keeps the runner's manifest under Android 16's cap of 100
 * (see ValidationPart).
 */
public final class PartsValidation extends ValidationInstrumentation {
    private ValidationPart part;

    @Override public void onCreate(Bundle arguments) {
        String name = arguments == null ? null : arguments.getString("part");
        try {
            if (name == null || !name.matches("[A-Z][A-Za-z0-9]*")) throw new IllegalArgumentException("say which with -e part <class name>");
            Class<?> type = Class.forName(PartsValidation.class.getPackage().getName() + "." + name);
            if (!ValidationPart.class.isAssignableFrom(type)) throw new IllegalArgumentException(name + " is not a ValidationPart");
            java.lang.reflect.Constructor<?> make = type.getDeclaredConstructor();
            make.setAccessible(true);
            part = (ValidationPart) make.newInstance();
        } catch (ReflectiveOperationException | RuntimeException refused) {
            Bundle result = new Bundle();
            result.putString("result", "FAIL");
            result.putString("error", "PartsValidation: no part " + name + ": " + refused);
            result.putInt("scooter_mutations", 0);
            finish(1, result);
            return;
        }
        part.attach(this);
        part.onCreate(arguments);
    }

    @Override public void onStart() {
        part.onStart();
    }
}
