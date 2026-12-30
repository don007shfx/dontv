package tv.dontv.vpnguard;

import android.app.ActivityManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.util.Log;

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
        ActivityManager am = (ActivityManager) c.getSystemService(Context.ACTIVITY_SERVICE);
        am.killBackgroundProcesses(PKG);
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
}
