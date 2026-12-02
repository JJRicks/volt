package com.jjricks.volt;

import android.app.AlertDialog;
import android.widget.LinearLayout;
import android.widget.TextView;

/**
 * The sheet Home's Keep the scooter on suggestion opens (ChargeEstimateTip.Tip.KEEP_ON; KeepOnCharging): its title, why
 * (a locked scooter turns itself off when its lock duration runs out, here before this charge is done), then Turn on,
 * which switches on Keep the scooter on while charging for this charge and every later one, and Not now. Either answer
 * is the suggestion's last: it shows once ever. Closing the sheet any other way leaves it unanswered for this charge.
 */
final class KeepOnTipSheet {
    /** View tags: the sheet, Turn on and Not now. */
    static final String TAG_SHEET = "keep_on_tip_sheet", TAG_TURN_ON = "keep_on_tip_turn_on";

    private KeepOnTipSheet() { }

    /** Shows the sheet and returns it. hours: the scooter's lock duration now (6 or 12), 0 while unknown. */
    static AlertDialog show(ScreenHost host, int hours, Runnable turnOn, Runnable notNow) {
        Ui ui = host.ui();
        AlertDialog[] shown = new AlertDialog[1];
        Runnable close = () -> { if (shown[0] != null) shown[0].dismiss(); };
        CharSequence lock = T.mainValueHoursShort(Fmt.integer(hours > 0 ? hours : KeepOnCharging.hours(1)));
        LinearLayout content = host.sheetContent(HubText.keepOnTipTitle(), HubText.keepOnTipText(lock), close);
        content.setTag(TAG_SHEET);
        TextView main = ui.button(HubText.keepOnTipTurnOn().render(), () -> { close.run(); turnOn.run(); });
        main.setTag(TAG_TURN_ON);
        content.addView(main, ChargeInviteSheet.buttonSpace(ui, 14));
        TextView later = ui.secondaryButton(T.mainReportNotNow(), () -> { close.run(); notNow.run(); });
        later.setTag(ChargeEstimateTip.TAG_NOT_NOW);
        content.addView(later, ChargeInviteSheet.buttonSpace(ui, 8));
        shown[0] = host.showSheet(content);
        return shown[0];
    }
}
