package tv.dontv.vpnguard;

import android.appwidget.AppWidgetHost;
import android.appwidget.AppWidgetHostView;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProviderInfo;
import android.content.ComponentName;
import android.content.Context;
import android.content.SharedPreferences;
import android.content.res.Resources;
import android.os.Bundle;
import android.util.Log;
import android.view.View;
import android.view.ViewGroup;
import android.widget.TextView;

/**
 * Presses the button on Proton VPN's own home-screen widget. Proton has no connect action
 * other apps may call, but any launcher may show its widget and pass on a press; the widget is
 * never drawn. Holding it needs `appwidget grantbind`, which scripts/vpn.sh runs over adb.
 */
final class Proton {
    static final String PKG = "ch.protonvpn.android";
    private static final ComponentName WIDGET =
            new ComponentName(PKG, "com.protonvpn.android.widget.ProtonVpnWidgetReceiver");
    private static final int HOST_ID = 1;

    private final Context context;
    private final AppWidgetManager manager;
    private final AppWidgetHost host;
    private AppWidgetHostView view;

    Proton(Context c) {
        context = c;
        manager = AppWidgetManager.getInstance(c);
        host = new AppWidgetHost(c, HOST_ID);
    }

    /** Ready to press. Tried again on each use: Proton may be installed after this app. */
    boolean attach() {
        SharedPreferences prefs = context.getSharedPreferences("widget", Context.MODE_PRIVATE);
        int id = prefs.getInt("id", 0);
        AppWidgetProviderInfo info = id == 0 ? null : manager.getAppWidgetInfo(id);
        if (info != null && view != null) return true;
        try {
            if (info == null) {
                host.deleteHost();
                view = null;
                id = host.allocateAppWidgetId();
                // Small, so that the only buttons are the card and Connect.
                Bundle size = new Bundle();
                size.putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 220);
                size.putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, 220);
                size.putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 210);
                size.putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 210);
                if (!manager.bindAppWidgetIdIfAllowed(id, WIDGET, size)) {
                    Log.w(GuardService.TAG, "may not hold Proton's widget; run scripts/vpn.sh");
                    host.deleteAppWidgetId(id);
                    return false;
                }
                prefs.edit().putInt("id", id).apply();
                info = manager.getAppWidgetInfo(id);
            }
            if (info == null) return false;
            view = host.createView(context, id, info);
            host.startListening();
            return true;
        } catch (RuntimeException e) {
            Log.w(GuardService.TAG, "Proton's widget is not available", e);
            view = null;
            return false;
        }
    }

    void detach() {
        try {
            host.stopListening();
        } catch (RuntimeException e) {
            Log.w(GuardService.TAG, "stopListening", e);
        }
        view = null;
    }

    boolean pressConnect() { return press("connect", "Connect"); }
    boolean pressDisconnect() { return press("disconnect", "Disconnect"); }

    /** The button is found by its label, in Proton's own language, so the wrong one is never pressed. */
    private boolean press(String resource, String english) {
        if (!attach()) return false;
        String label = english;
        try {
            Resources r = context.getPackageManager().getResourcesForApplication(PKG);
            int id = r.getIdentifier(resource, "string", PKG);
            if (id != 0) label = r.getString(id);
        } catch (Exception e) {
            Log.w(GuardService.TAG, "label " + resource, e);
        }
        View button = find(view, label);
        if (button == null && !label.equals(english)) button = find(view, english);
        boolean pressed = button != null && button.performClick();
        Log.i(GuardService.TAG, "press " + english + ": " + pressed + (button == null ? ", shown: " + texts(view) : ""));
        return pressed;
    }

    /** The clickable view that is, or directly surrounds, the text. */
    private static View find(View v, String label) {
        if (v == null || v.getVisibility() != View.VISIBLE) return null;
        if (v instanceof TextView && label.contentEquals(((TextView) v).getText())) {
            View up = v;
            for (int i = 0; i < 3 && up != null; i++) {
                if (up.hasOnClickListeners()) return up;
                up = up.getParent() instanceof View ? (View) up.getParent() : null;
            }
        }
        if (v instanceof ViewGroup) {
            ViewGroup g = (ViewGroup) v;
            for (int i = 0; i < g.getChildCount(); i++) {
                View hit = find(g.getChildAt(i), label);
                if (hit != null) return hit;
            }
        }
        return null;
    }

    private static String texts(View v) {
        if (v instanceof TextView) return "[" + ((TextView) v).getText() + "]";
        StringBuilder s = new StringBuilder();
        if (v instanceof ViewGroup) {
            ViewGroup g = (ViewGroup) v;
            for (int i = 0; i < g.getChildCount(); i++) s.append(texts(g.getChildAt(i)));
        }
        return s.toString();
    }
}
