package tv.dontv.vpnguard;

import java.util.Collections;

/** javac -d out src/tv/dontv/vpnguard/Policy.java tests/PolicyTest.java && java -cp out tv.dontv.vpnguard.PolicyTest */
public final class PolicyTest {
    private static int checks;

    private static Policy policy() {
        Policy p = new Policy();
        p.configure("a.sports, b.music,c.films", Collections.singleton("home"), true);
        return p;
    }

    private static void is(Object want, Object got, String what) {
        checks++;
        if (!want.equals(got)) throw new AssertionError(what + ": want " + want + ", got " + got);
    }

    public static void main(String[] args) {
        Policy p = policy();
        p.front("a.sports", 0);
        is(Policy.Do.CONNECT, p.next(Policy.Vpn.FILTER, false, 0), "chosen app over the filter");
        is(Policy.Do.CONNECT, p.next(Policy.Vpn.NONE, false, 0), "chosen app, no vpn");
        p.connectedByUs();
        is(Policy.Do.NOTHING, p.next(Policy.Vpn.PROTON, false, 1), "already connected");
        is(Policy.Do.CONNECT, p.next(Policy.Vpn.FILTER, false, 2), "slot stolen while watching");
        p.front("c.films", 3);
        is(Policy.Do.NOTHING, p.next(Policy.Vpn.PROTON, false, 99_999), "from one chosen app to another");

        p.front("home", 100_000);
        is(Policy.Do.NOTHING, p.next(Policy.Vpn.PROTON, false, 129_999), "grace on the home screen");
        is(Policy.Do.NOTHING, p.next(Policy.Vpn.PROTON, true, 150_000), "music behind the home screen");
        is(Policy.Do.NOTHING, p.next(Policy.Vpn.PROTON, false, 170_000), "grace restarts after the music");
        is(Policy.Do.DISCONNECT, p.next(Policy.Vpn.PROTON, false, 180_000), "grace over");
        is(Policy.Do.START_FILTER, p.next(Policy.Vpn.NONE, false, 181_000), "filter back");
        is(Policy.Do.NOTHING, p.next(Policy.Vpn.FILTER, false, 182_000), "at rest");

        p = policy();
        p.front("b.music", 0);
        p.connectedByUs();
        p.front("prime", 10);
        is(Policy.Do.NOTHING, p.next(Policy.Vpn.PROTON, true, 5_009), "short grace in another app");
        is(Policy.Do.DISCONNECT, p.next(Policy.Vpn.PROTON, true, 5_010), "another app's sound does not hold the vpn");
        is(Policy.Do.NOTHING, p.next(Policy.Vpn.NONE, false, 6_000), "filter waits for the home screen");

        p = policy();
        p.front("home", 0);
        is(Policy.Do.NOTHING, p.next(Policy.Vpn.PROTON, false, 999_999), "a vpn the person connected stays");

        p = policy();
        p.resume(true, "home", 1_000);
        is(Policy.Do.NOTHING, p.next(Policy.Vpn.PROTON, false, 30_999), "restarted on the home screen: grace");
        is(Policy.Do.DISCONNECT, p.next(Policy.Vpn.PROTON, false, 31_000), "restarted: still its own vpn");
        p = policy();
        p.resume(true, "a.sports", 1_000);
        is(Policy.Do.NOTHING, p.next(Policy.Vpn.PROTON, false, 999_999), "restarted while a chosen app is in front");
        p.front("home", 1_000_000);
        is(Policy.Do.DISCONNECT, p.next(Policy.Vpn.PROTON, false, 1_030_000), "and left it afterwards");
        is(Policy.Do.START_FILTER, p.next(Policy.Vpn.NONE, false, 1_031_000), "filter back after a restart");
        is(false, p.ours(), "nothing left to remember");

        p = policy();
        p.front("a.sports", 0);
        p.waive();
        is(Policy.Do.NOTHING, p.next(Policy.Vpn.NONE, false, 1), "went on without the vpn");
        p.front("home", 2);
        p.front("a.sports", 3);
        is(Policy.Do.CONNECT, p.next(Policy.Vpn.NONE, false, 4), "asked again next time");

        p = new Policy();
        p.configure(null, Collections.singleton("home"), false);
        is(Policy.Do.NOTHING, p.next(Policy.Vpn.NONE, false, 0), "not configured, filter not managed");
        System.out.println("PolicyTest: " + checks + " checks passed");
    }
}
