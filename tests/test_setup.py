"""The one-command setup and what it adds: the VPN guard, the update switch, the app list
and removing a launcher the owner named, against a pretend Fire TV.

Run: python3 -m unittest discover -s tests -v
"""
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

from test_extras import FakeTv, ROOT, WRITES

GUARD = "tv.dontv.vpnguard/tv.dontv.vpnguard.GuardService"
HOME = "tv.dumbtv.home/tv.dumbtv.home.Guard"
A11Y = "secure/enabled_accessibility_services"
BOUND = "Bound services:{Service[label=dontv VPN guard, feedbackType]}"
SWAP = 'VPN_SWAP=1\nVPN_APPS="a.sports b.films"\n'


def app(system=False):
    return {"system": system, "enabled": True}


class VpnTest(unittest.TestCase):
    def tv(self, tmp, **extra):
        return FakeTv(tmp, conf=SWAP, a11y_dump=BOUND, packages={"ch.protonvpn.android": app()},
                      installs={"package": "tv.dontv.vpnguard", "versionCode": 5}, **extra)

    def test_on_keeps_the_home_guard_and_frees_the_vpn_slot(self):
        with tempfile.TemporaryDirectory() as tmp:
            tv = self.tv(tmp, settings={A11Y: HOME, "secure/always_on_vpn_app": "dnsfilter.android"})
            for _ in range(2):  # a second run must not add the service twice
                result = tv.run("vpn", "-y")
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(tv.settings[A11Y], f"{HOME}:{GUARD}")
            self.assertEqual(tv.settings["global/dontv_vpn_apps"], "a.sports,b.films")
            self.assertNotIn("secure/always_on_vpn_app", tv.settings)

    def test_off_takes_out_only_its_own_service(self):
        with tempfile.TemporaryDirectory() as tmp:
            tv = self.tv(tmp, settings={A11Y: f"{HOME}:{GUARD}", "global/dontv_vpn_apps": "a.sports"})
            result = tv.run("vpn", "off", "-y")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(tv.settings[A11Y], HOME)
            self.assertNotIn("global/dontv_vpn_apps", tv.settings)

    def test_dry_run_changes_nothing(self):
        with tempfile.TemporaryDirectory() as tmp:
            tv = self.tv(tmp, settings={A11Y: HOME})
            result = tv.run("vpn", "--dry-run")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertFalse([c for c in tv.commands if c.startswith(WRITES + ("appwidget",))])

    def test_shipped_apk_matches_its_checksum(self):
        want = re.search(r"^APK_SHA256=(\w{64})$", (ROOT / "vpnguard/version.env").read_text(), re.M).group(1)
        self.assertEqual(hashlib.sha256((ROOT / "vpnguard/dontv-vpnguard.apk").read_bytes()).hexdigest(), want)


class UpdatesTest(unittest.TestCase):
    def test_allow_switches_the_blocker_off_and_the_guard_first(self):
        with tempfile.TemporaryDirectory() as tmp:
            tv = FakeTv(tmp, conf=SWAP, packages={"dnsfilter.android": app(),
                                                  "com.amazon.device.software.ota": app(True)})
            result = tv.run("updates", "allow", "-y")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            guard = tv.commands.index("settings put global dontv_vpn_filter 0")
            self.assertLess(guard, tv.commands.index("pm disable-user --user 0 dnsfilter.android"))
            self.assertIn("appops set com.amazon.device.software.ota RUN_IN_BACKGROUND allow", tv.commands)


class NamedLauncherTest(unittest.TestCase):
    def run_debloat(self, conf, **extra):
        with tempfile.TemporaryDirectory() as tmp:
            tv = FakeTv(tmp, conf=conf + 'REMOVE_EXTRA="com.spocky.projengmenu"\n',
                        home_activities=["com.spocky.projengmenu"], **extra)
            result = tv.run("debloat", "-y", "--no-reboot")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            return "pm uninstall --user 0 com.spocky.projengmenu" in tv.commands

    def test_a_named_launcher_not_in_use_goes(self):
        self.assertTrue(self.run_debloat("", packages={"com.spocky.projengmenu": app()}))

    def test_the_home_screen_in_use_stays(self):
        self.assertFalse(self.run_debloat("HOME_APP=projectivy\n", packages={"com.spocky.projengmenu": app()}))

    def test_a_system_launcher_stays(self):
        self.assertFalse(self.run_debloat("", packages={"com.spocky.projengmenu": app(True)}))


class ProfileTest(unittest.TestCase):
    def values(self):
        out = subprocess.run(["bash", "-c", 'source "$1"; echo "$VPN_APPS|$STORE_APPS|$REMOVE_EXTRA|$KEEP_APPS"',
                              "x", (ROOT / "profiles/standard.conf").as_posix()], capture_output=True, text=True)
        return [set(v.split()) for v in out.stdout.strip().split("|")]

    def test_nothing_wanted_is_removed_and_every_name_is_known(self):
        vpn, store, remove, keep = self.values()
        self.assertTrue(vpn and store and remove)
        self.assertFalse(remove & (vpn | store | keep))
        for kept in ("com.community.mbox.tv", "org.jellyfin.mobile"):
            self.assertNotIn(kept, remove)
        names = (ROOT / "data/apps.txt").read_text(encoding="utf-8")
        for p in vpn | store:
            self.assertIn(p, names)

    def test_setup_refuses_an_unknown_flag(self):
        r = subprocess.run(["bash", (ROOT / "scripts/setup.sh").as_posix(), "--nope"],
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 2)
        self.assertIn("usage", r.stderr)

    def test_one_script_runs_with_the_tvs_own_record(self):
        with tempfile.TemporaryDirectory() as tmp:
            adb = Path(tmp) / "adb"
            adb.write_text("#!/bin/sh\ncase \"$*\" in devices) echo '203.0.113.7:5555 device' ;;\n"
                           "*serialno*) echo SERIAL1 ;; *model*) echo AFTX ;; esac\n", newline="\n")
            adb.chmod(0o755)
            scripts = Path(tmp) / "scripts"
            scripts.mkdir()
            (Path(tmp) / "profiles").mkdir()
            (Path(tmp) / "profiles/standard.conf").touch()
            shutil.copy(ROOT / "scripts/setup.sh", scripts)
            (scripts / "updates.sh").write_text(
                '#!/usr/bin/env bash\necho "ran $* | $ADB_SERIAL | ${REPORT##*/} | ${CONF##*/}"\n', newline="\n")
            (scripts / "updates.sh").chmod(0o755)

            def run(*args):
                return subprocess.run(["bash", (scripts / "setup.sh").as_posix(), "203.0.113.7", *args],
                                      env=dict(os.environ, ADB=adb.as_posix()), capture_output=True, text=True)
            r = run("updates", "allow", "-y")
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
            self.assertIn("ran allow -y | 203.0.113.7:5555 | SERIAL1 | standard.conf", r.stdout)
            for wrong in ("nope", "../setup", "setup"):
                self.assertEqual(run(wrong).returncode, 2)


def script(path, text):
    path.write_text(text, newline="\n", encoding="utf-8")
    path.chmod(0o755)


class TiviMateTest(unittest.TestCase):
    """TIVIMATE=1 installs the maker's latest version, and leaves the TV alone when it has it."""

    def apps(self, on_tv="", answer="Success", online=True):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            here = tmp.as_posix()
            (tmp / "conf").write_text("TIVIMATE=1\n", newline="\n")
            (tmp / "on-tv").write_text(on_tv)
            script(tmp / "curl", "#!/usr/bin/env bash\n" + ("" if online else "exit 6\n") +
                   'while [[ $# -gt 1 ]]; do [[ $1 == -o ]] && out=$2; shift; done\nprintf new >"$out"\n')
            script(tmp / "adb", f"""#!/usr/bin/env bash
echo "$*" >>'{here}/log'
case "$*" in
  *get-state) echo device ;;
  *"echo ok") echo ok ;;
  *version.sdk) echo 30 ;;
  *sha256sum*) sha256sum <'{here}/on-tv' ;;
  *"pm install"*) echo '{answer}'; [[ '{answer}' != Success ]] || printf new >'{here}/on-tv' ;;
  *"pm path ar.tvplayer.tv"*|*"pm list packages"*) [[ ! -s '{here}/on-tv' ]] || echo package:ar.tvplayer.tv ;;
esac
""")
            r = subprocess.run(["bash", (ROOT / "scripts/apps.sh").as_posix(), "-y"], capture_output=True, text=True,
                               env=dict(os.environ, PATH=str(tmp) + os.pathsep + os.environ["PATH"],
                                        ADB=(tmp / "adb").as_posix(), ADB_SERIAL="tv:5555",
                                        CONF=(tmp / "conf").as_posix(), REPORT=here + "/report"))
            return r, (tmp / "log").read_text()

    def test_installs_updates_and_leaves_the_latest_alone(self):
        for on_tv, installs in (("", True), ("old", True), ("new", False)):
            with self.subTest(on_tv=on_tv):
                r, log = self.apps(on_tv)
                self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
                self.assertEqual("pm install" in log, installs, r.stdout)
                self.assertNotIn("KEYCODE_HOME", log)

    def test_a_failed_update_keeps_the_app_and_goes_on(self):
        self.assertEqual(self.apps("old", answer="Failure [INSTALL_FAILED_VERSION_DOWNGRADE]")[0].returncode, 0)
        self.assertEqual(self.apps("old", online=False)[0].returncode, 0)
        self.assertNotEqual(self.apps("", online=False)[0].returncode, 0)


class ChooseTest(unittest.TestCase):
    """No address: setup.sh lists what find.sh found and sets up the TVs that were picked."""
    FOUND = ("203.0.113.7:5555\tSam's | TV\tAFTX\tready\n203.0.113.8:5555\t\tAFTY\tallow\n"
             "203.0.113.9:5555\tKitchen\tAFTZ\toff\n203.0.113.10:5555\t\t\tunknown\n")

    def choose(self, answers, *args, found=FOUND, broken=""):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            (tmp / "profiles").mkdir()
            (tmp / "profiles/standard.conf").touch()
            (tmp / "scripts").mkdir()
            shutil.copy(ROOT / "scripts/setup.sh", tmp / "scripts")
            (tmp / "found").write_text(found, newline="\n", encoding="utf-8")
            script(tmp / "scripts/find.sh", '#!/usr/bin/env bash\ncat "${0%/*}/../found"\n')
            script(tmp / "adb", "#!/bin/sh\ncase \"$*\" in devices)\n"
                   "for n in 7 8 10; do echo \"203.0.113.$n:5555 device\"; done ;;\n"
                   "*serialno*) echo SERIAL1 ;; *model*) echo AFTX ;; esac\n")
            for s in "preflight debloat lockdown launcher youtube apps vpn dnsfilter verify".split():
                fail = f'[[ $ADB_SERIAL == {broken}:* ]] && exit 1\n' if broken and s == "debloat" else ""
                script(tmp / f"scripts/{s}.sh",
                       f'#!/usr/bin/env bash\n{fail}echo "ran {s} on $ADB_SERIAL [$*]"\n')
            r = subprocess.run(["bash", (tmp / "scripts/setup.sh").as_posix(), *args], input=answers,
                               env=dict(os.environ, ADB=(tmp / "adb").as_posix()),
                               capture_output=True, text=True, encoding="utf-8")
            r.tvs = re.findall(r"ran debloat on (\S+):5555 \[(.*?)\]", r.stdout)
            return r

    def test_lists_names_and_changes_nothing_on_enter(self):
        r = self.choose("\n")
        self.assertEqual((r.returncode, r.tvs), (0, []), r.stdout + r.stderr)
        self.assertRegex(r.stdout, r"1  203\.0\.113\.7 +Sam's / TV +AFTX +ready")
        self.assertRegex(r.stdout, r"2  203\.0\.113\.8 +\(no name\) +AFTY +will ask")
        self.assertRegex(r.stdout, r"-  203\.0\.113\.9 +Kitchen +AFTZ +ADB debugging is off")

    def test_sets_up_only_the_picked_tv(self):
        r = self.choose("9\nx\n2\n")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(r.tvs, [("203.0.113.8", "")])

    def test_all_leaves_out_what_may_not_be_a_fire_tv(self):
        r = self.choose("all\ny\n")
        self.assertEqual(r.tvs, [("203.0.113.7", "-y"), ("203.0.113.8", "-y")], r.stdout + r.stderr)
        self.assertEqual([t for t, _ in self.choose("1, 2\nn\n").tvs], ["203.0.113.7", "203.0.113.8"])

    def test_one_failure_does_not_stop_the_others(self):
        r = self.choose("1 2\n", "-y", broken="203.0.113.7")
        self.assertEqual(r.returncode, 1)
        self.assertEqual(r.tvs, [("203.0.113.8", "-y")])
        self.assertRegex(r.stdout, r"see above +Sam's / TV")

    def test_none_found(self):
        r = self.choose("1\nr\n\n", found="")
        self.assertEqual((r.returncode, r.tvs), (0, []), r.stdout + r.stderr)
        self.assertEqual(r.stdout.count("none found"), 2)


class FindTest(unittest.TestCase):
    def test_sorts_tvs_from_everything_else(self):
        def page(maker, model, name):
            return (f"<root><friendlyName>{name}</friendlyName><manufacturer>{maker}</manufacturer>"
                    f"<modelName>{model}</modelName></root>")
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            for n, text in {7: page("Amazon", "AFTX", "Sam&apos;s\tTV"), 9: page("Amazon", "AFTZ", "Kitchen"),
                            11: page("Roku", "4640X", "Den"), 12: page("Amazon", "Echo", "Echo")}.items():
                (tmp / f"page{n}").write_text(text)
            # The scan: 7, 8, 10 and 13 have ADB on. A TV elsewhere (8.20) only announced itself.
            (tmp / "far").write_text(page("Amazon", "AFTY", "Attic"))
            here = tmp.as_posix()
            script(tmp / "curl", f"""#!/usr/bin/env bash
if [[ "$*" == *announced.cfg* ]]; then
  cp '{here}/far' said-198.51.100.20-1.xml; echo "http://198.51.100.20:5555/ 0.01"; exit
fi
for n in 7 9 11 12; do cp "{here}/page$n" "scan-$n.xml"; done
for n in 7 8 10 13; do echo "http://203.0.113.$n:5555/ 0.01"; done
echo "http://203.0.113.9:5555/ 0.000000"
""")
            script(tmp / "perl", "#!/bin/sh\ncase \"$*\" in *M-SEARCH*) echo http://198.51.100.20:60000/dd.xml ;;\n"
                   "*) printf 203.0.113.2 ;; esac\n")
            script(tmp / "adb", f"""#!/bin/sh
echo "$*" >>'{here}/log'
case "$*" in
  devices) echo '203.0.113.7:5555 device' ;;
  *113.8:5555\\ shell*) printf 'Amazon\\nAFTQ\\nnull\\n' ;;
  *113.13:5555\\ shell*) printf 'samsung\\nPhone\\nMine\\n' ;;
esac
""")
            r = subprocess.run(["bash", (ROOT / "scripts/find.sh").as_posix()], capture_output=True, text=True,
                               env=dict(os.environ, PATH=str(tmp) + os.pathsep + os.environ["PATH"],
                                        ADB=(tmp / "adb").as_posix()))
            log = (tmp / "log").read_text()
        self.assertEqual(r.stdout.splitlines(), [
            "198.51.100.20:5555\tAttic\tAFTY\tallow",
            "203.0.113.7:5555\tSam's TV\tAFTX\tready",
            "203.0.113.8:5555\t\tAFTQ\tready",
            "203.0.113.9:5555\tKitchen\tAFTZ\toff",
            "203.0.113.10:5555\t\t\tunknown"], r.stderr)
        # No Allow question on a TV that already said its name, and no connection left behind.
        self.assertNotIn("connect 198.51.100.20", log)
        self.assertIn("disconnect 203.0.113.13:5555", log)


if __name__ == "__main__":
    unittest.main()
