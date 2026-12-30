package tv.dontv.vpnguard;

import android.accessibilityservice.AccessibilityService;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.media.AudioManager;
import android.net.ConnectivityManager;
import android.net.LinkAddress;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.provider.Settings;
import android.util.Log;
import android.view.accessibility.AccessibilityEvent;
import android.view.accessibility.AccessibilityNodeInfo;

import java.util.HashSet;
import java.util.Set;

/**
 * Watches which app is in front and carries out what Policy decides. Android keeps an enabled
 * accessibility service running and starts it at boot, which is why this is one.
 *
 * scripts/vpn.sh keeps the choices on the TV, in global settings:
 *   dontv_vpn_apps    the packages that need Proton VPN, comma separated
 *   dontv_vpn_filter  1 when personalDNSfilter should run the rest of the time
 */
public final class GuardService extends AccessibilityService implements Cover.Keys {
    static final String TAG = "dontv-vpn";
    private static final long TICK_MS = 1_000;
    private static final long IDLE_TICK_MS = 5_000;
    private static final long PRESS_AGAIN_MS = 8_000;
    private static final long CONNECT_TIMEOUT_MS = 45_000;
    private static final long FILTER_TIMEOUT_MS = 30_000;
    private static final long FILTER_RESTART_MS = 5_000;
    private static final long FILTER_RETRY_MS = 2 * 60_000;

    private enum Busy { NO, CONNECTING, FAILED, STARTING_FILTER }

    private final Handler handler = new Handler(Looper.getMainLooper());
    private final Policy policy = new Policy();
    private final Runnable tick = this::tick;
    private Proton proton;
    private Cover cover;
    private Busy busy = Busy.NO;
    private long busySince;
    private long pressedAt;
    private long filterNotBefore;
    private boolean saved;
    private String savedFront = "";

    @Override protected void onServiceConnected() {
        proton = new Proton(this);
        cover = new Cover(this);
        configure();
        resume();
        proton.attach();
        Log.i(TAG, "ready, vpn " + vpn());
        schedule(IDLE_TICK_MS);
    }

    @Override public void onAccessibilityEvent(AccessibilityEvent e) {
        if (proton == null || e.getPackageName() == null || e.getClassName() == null) return;
        String pkg = e.getPackageName().toString();
        if (pkg.equals(getPackageName())) return;
        // Dialogs, toasts and the keyboard send this event too; only an activity is an app in front.
        try {
            getPackageManager().getActivityInfo(new ComponentName(pkg, e.getClassName().toString()), 0);
        } catch (PackageManager.NameNotFoundException x) {
            return;
        }
        if (busy == Busy.STARTING_FILTER && pkg.equals(Filter.PKG)) return;
        // Proton's own screens never count as leaving the app that asked for it.
        if ((busy == Busy.CONNECTING || busy == Busy.FAILED) && pkg.equals(Proton.PKG)) return;
        if (!policy.front(pkg, SystemClock.elapsedRealtime())) return;
        configure();
        if (busy != Busy.NO && !policy.chosenInFront()) done();
        schedule(0);
    }

    @Override public void onInterrupt() { }

    @Override public boolean onUnbind(Intent intent) {
        handler.removeCallbacks(tick);
        if (cover != null) cover.hide();
        if (proton != null) proton.detach();
        return super.onUnbind(intent);
    }

    private SharedPreferences memory() { return getSharedPreferences("guard", MODE_PRIVATE); }

    private int boot() { return Settings.Global.getInt(getContentResolver(), Settings.Global.BOOT_COUNT, 0); }

    /** What it knew before a restart in the same boot; after a reboot no VPN is left to look after. */
    private void resume() {
        SharedPreferences m = memory();
        saved = m.getInt("boot", -1) == boot() && m.getBoolean("ours", false);
        savedFront = m.getString("front", "");
        if (!saved) return;
        AccessibilityNodeInfo root = getRootInActiveWindow();
        String now = root == null || root.getPackageName() == null ? "" : root.getPackageName().toString();
        policy.resume(true, now.isEmpty() || now.equals(getPackageName()) ? savedFront : now,
                SystemClock.elapsedRealtime());
        Log.i(TAG, "restarted with Proton VPN connected by this app, in front: " + policy.front());
    }

    private void remember(boolean ours) {
        if (ours == saved && (!ours || policy.front().equals(savedFront))) return;
        saved = ours;
        savedFront = policy.front();
        memory().edit().putInt("boot", boot()).putBoolean("ours", ours).putString("front", savedFront).apply();
    }

    private void configure() {
        Set<String> homes = new HashSet<>();
        for (ResolveInfo r : getPackageManager().queryIntentActivities(
                new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), 0)) {
            homes.add(r.activityInfo.packageName);
        }
        // Fire OS's Settings also answers HOME, as a fallback.
        homes.remove("com.android.settings");
        homes.remove("com.amazon.tv.settings.v2");
        policy.configure(Settings.Global.getString(getContentResolver(), "dontv_vpn_apps"), homes,
                "1".equals(Settings.Global.getString(getContentResolver(), "dontv_vpn_filter")));
    }

    private void schedule(long delay) {
        handler.removeCallbacks(tick);
        handler.postDelayed(tick, delay);
    }

    private void tick() {
        long now = SystemClock.elapsedRealtime();
        Policy.Vpn vpn = vpn();
        switch (busy) {
            case CONNECTING:
                if (vpn == Policy.Vpn.PROTON) {
                    Log.i(TAG, "Proton VPN is up after " + (now - busySince) + " ms");
                    policy.connectedByUs();
                    done();
                } else if (now - busySince > CONNECT_TIMEOUT_MS) {
                    Log.w(TAG, "Proton VPN did not connect");
                    busy = Busy.FAILED;
                    cover.show(R.string.failed, R.string.failed_hint, this);
                } else if (now - pressedAt > PRESS_AGAIN_MS && proton.pressConnect()) {
                    // Only while the widget still says Connect; while it is connecting it says Cancel.
                    pressedAt = now;
                }
                break;
            case FAILED:
                if (vpn == Policy.Vpn.PROTON) {
                    policy.connectedByUs();
                    done();
                }
                break;
            case STARTING_FILTER:
                if (vpn == Policy.Vpn.FILTER || now - busySince > FILTER_TIMEOUT_MS) {
                    Log.i(TAG, "update blocker " + (vpn == Policy.Vpn.FILTER ? "is on" : "did not start"));
                    if (vpn != Policy.Vpn.FILTER) filterNotBefore = now + FILTER_RETRY_MS;
                    performGlobalAction(GLOBAL_ACTION_HOME);
                    done();
                } else if (now - busySince > FILTER_RESTART_MS && now - pressedAt > PRESS_AGAIN_MS) {
                    // Until it works: the screen may still be opening.
                    if (Filter.pressRestart(this)) {
                        Log.i(TAG, "pressed RESTART in personalDNSfilter");
                        pressedAt = now;
                    }
                }
                break;
            default:
                act(vpn, now);
                if (busy == Busy.NO) remember(policy.ours());
        }
        schedule(busy == Busy.NO ? IDLE_TICK_MS : TICK_MS);
    }

    private void act(Policy.Vpn vpn, long now) {
        boolean sound = ((AudioManager) getSystemService(Context.AUDIO_SERVICE)).isMusicActive();
        switch (policy.next(vpn, sound, now)) {
            case CONNECT:
                Log.i(TAG, policy.front() + " is in front, connecting Proton VPN (was " + vpn + ")");
                begin(Busy.CONNECTING, now);
                remember(true);
                cover.show(R.string.connecting, R.string.connecting_hint, this);
                proton.pressConnect();
                pressedAt = now;
                break;
            case DISCONNECT:
                if (now - pressedAt > PRESS_AGAIN_MS) {
                    Log.i(TAG, "left the VPN apps, disconnecting Proton VPN");
                    proton.pressDisconnect();
                    pressedAt = now;
                }
                break;
            case START_FILTER:
                if (now < filterNotBefore
                        || !((PowerManager) getSystemService(Context.POWER_SERVICE)).isInteractive()) break;
                begin(Busy.STARTING_FILTER, now);
                cover.show(R.string.restoring, 0, this);
                if (!Filter.start(this)) {
                    filterNotBefore = now + FILTER_RETRY_MS;
                    done();
                }
                break;
            default:
        }
    }

    private void begin(Busy what, long now) {
        busy = what;
        busySince = now;
    }

    private void done() {
        busy = Busy.NO;
        cover.hide();
    }

    @Override public void ok() {
        if (busy != Busy.FAILED) return;
        policy.waive();
        done();
    }

    @Override public void back() {
        if (busy != Busy.CONNECTING && busy != Busy.FAILED) return;
        // The cover stays until the home screen is in front, so the app is not shown without the VPN.
        performGlobalAction(GLOBAL_ACTION_HOME);
    }

    private Policy.Vpn vpn() {
        ConnectivityManager cm = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
        for (Network n : cm.getAllNetworks()) {
            NetworkCapabilities c = cm.getNetworkCapabilities(n);
            if (c == null || !c.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) continue;
            LinkProperties p = cm.getLinkProperties(n);
            if (p == null) continue;
            for (LinkAddress a : p.getLinkAddresses()) {
                if (Filter.ADDRESS.equals(a.getAddress().getHostAddress())) return Policy.Vpn.FILTER;
            }
            // Another app's VPN cannot be told from Proton's here; it counts as protected.
            return Policy.Vpn.PROTON;
        }
        return Policy.Vpn.NONE;
    }
}
