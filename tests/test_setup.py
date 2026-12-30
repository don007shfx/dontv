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

    def test_setup_needs_an_address(self):
        r = subprocess.run(["bash", (ROOT / "scripts/setup.sh").as_posix()], capture_output=True, text=True)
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


if __name__ == "__main__":
    unittest.main()
