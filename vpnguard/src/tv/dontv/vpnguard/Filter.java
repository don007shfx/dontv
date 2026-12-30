package tv.dontv.vpnguard;

import android.accessibilityservice.AccessibilityService;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.util.Log;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityWindowInfo;

/**
 * Starts personalDNSfilter, the update blocker. Its own autostart is off when this app is in
 * use (AUTOSTART = false): dontv home wakes the filter every 15 minutes, and with autostart on
 * each wake would take the VPN slot from Proton in the middle of a stream. That leaves its
 * main screen, which starts the filter only when its process is new.
 */
final class Filter {
    static final String PKG = "dnsfilter.android";
    /** The address its tunnel always has (ADDRESS_IPV4 in its DNSFilterService). */
    static final String ADDRESS = "10.0.2.15";

    static boolean start(Context c) {
        try {
            c.startActivity(new Intent().setComponent(new ComponentName(PKG, PKG + ".DNSProxyActivity"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_NO_ANIMATION
                            | Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS));
            return true;
        } catch (RuntimeException e) {
            Log.w(GuardService.TAG, "personalDNSfilter did not start", e);
            return false;
        }
    }

    /**
     * Presses RESTART on the filter's screen, and closes its info dialog first if that is in
     * the way. The app starts filtering by itself only in a new process, and Fire OS 8 does not
     * let one app end another's.
     */
    static boolean pressRestart(AccessibilityService s) {
        AccessibilityNodeInfo close = find(s, "closeInfoPopupBtn");
        if (close != null) {
            AccessibilityNodeInfo never = find(s, "disableInfoPopUp");
            if (never != null && !never.isChecked()) never.performAction(AccessibilityNodeInfo.ACTION_CLICK);
            close.performAction(AccessibilityNodeInfo.ACTION_CLICK);
            return false;
        }
        AccessibilityNodeInfo restart = find(s, "startBtn");
        return restart != null && restart.performAction(AccessibilityNodeInfo.ACTION_CLICK);
    }

    private static AccessibilityNodeInfo find(AccessibilityService s, String id) {
        for (AccessibilityWindowInfo w : s.getWindows()) {
            AccessibilityNodeInfo root = w.getRoot();
            if (root == null || root.getPackageName() == null || !PKG.contentEquals(root.getPackageName())) continue;
            for (AccessibilityNodeInfo n : root.findAccessibilityNodeInfosByViewId(PKG + ":id/" + id)) return n;
        }
        return null;
    }
}
