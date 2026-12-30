package tv.dontv.vpnguard;

import java.util.HashSet;
import java.util.Set;

/**
 * Decides what the VPN should be doing. No Android classes, so it is tested on a computer
 * (tests/PolicyTest.java). Android runs one VPN at a time, and two apps here want it:
 * Proton VPN while a chosen app is in front, personalDNSfilter (the update blocker) otherwise.
 */
final class Policy {
    enum Vpn { NONE, FILTER, PROTON }
    enum Do { NOTHING, CONNECT, DISCONNECT, START_FILTER }

    /** On the home screen: long enough to pick another chosen app without a reconnect. */
    static final long HOME_GRACE_MS = 30_000;
    /** Another app was opened: some of them (Prime Video) refuse to play over a VPN. */
    static final long OTHER_GRACE_MS = 5_000;

    private final Set<String> chosen = new HashSet<>();
    private final Set<String> homes = new HashSet<>();
    private boolean manageFilter;
    private String front = "";
    private long since;
    /** Proton was connected by us. One the person connected is never disconnected. */
    private boolean ours;
    /** The person chose to go on without the VPN; holds until they leave the app. */
    private boolean waived;

    void configure(String apps, Set<String> homePackages, boolean filter) {
        chosen.clear();
        if (apps != null) {
            for (String p : apps.split("[,\\s]+")) if (!p.isEmpty()) chosen.add(p);
        }
        homes.clear();
        homes.addAll(homePackages);
        manageFilter = filter;
    }

    /** Returns true when a different app came to the front. */
    boolean front(String pkg, long now) {
        if (pkg.equals(front)) return false;
        front = pkg;
        since = now;
        waived = false;
        return true;
    }

    String front() { return front; }
    boolean chosenInFront() { return chosen.contains(front); }
    boolean atHome() { return front.isEmpty() || homes.contains(front); }
    void connectedByUs() { ours = true; }
    boolean ours() { return ours; }

    /**
     * Fire OS ends and restarts this service when memory runs short. Without what it knew, a
     * VPN it connected would look like one the person connected, and would stay on.
     */
    void resume(boolean wasOurs, String inFront, long now) {
        ours = wasOurs;
        front = inFront;
        since = now;
    }
    void waive() { waived = true; }

    /** @param sound something is playing: a music app may keep playing behind the home screen. */
    Do next(Vpn vpn, boolean sound, long now) {
        if (chosenInFront()) return vpn == Vpn.PROTON || waived ? Do.NOTHING : Do.CONNECT;
        if (vpn == Vpn.PROTON) {
            if (!ours) return Do.NOTHING;
            if (atHome() && sound) {
                since = now;
                return Do.NOTHING;
            }
            return now - since >= (atHome() ? HOME_GRACE_MS : OTHER_GRACE_MS) ? Do.DISCONNECT : Do.NOTHING;
        }
        ours = false;
        // Starting the filter shows its screen for a moment, so only from the home screen.
        return vpn == Vpn.NONE && manageFilter && atHome() ? Do.START_FILTER : Do.NOTHING;
    }
}
