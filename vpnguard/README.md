# dontv VPN guard

Connects Proton VPN when a chosen app opens, and keeps the update blocker running the rest
of the time. Plain Java, no libraries, 33 KB, **no internet permission**.

## Why it exists

- Proton VPN has no "connect" action other apps may call. It does ship a home-screen widget,
  and Android lets a launcher hold a widget and pass on a press. The guard holds that widget,
  never draws it, and presses **Connect** or **Disconnect** by its label.
- Android runs one VPN at a time, and personalDNSfilter, which blocks Fire OS updates, is one
  too. The guard lets the two take turns.

## What it does

| In front | VPN |
|---|---|
| an app from `VPN_APPS` | Proton VPN. A cover hides the app until it is up |
| the home screen, 30 s after such an app | Proton disconnects and the update blocker starts. While something plays, such as music in the background, it waits |
| any other app, 5 s after such an app | Proton disconnects (Prime Video refuses VPNs). The blocker starts at the next visit to the home screen |

- If Proton is not up within 45 s the cover says so: **OK** goes on without the VPN, **Back**
  goes home.
- A connection you made yourself in Proton is never disconnected.
- It remembers across a restart that it connected Proton, because Fire OS ends apps when memory
  runs short.

## Limits

- The cover hides an app but does not stop it: in the seconds before Proton is up, the app can
  already use the normal connection. After that, Proton's own kill switch settings apply.
- Fire OS updates are not blocked while Proton is connected.
- It reads which app is in front from Android's accessibility events. It may
  read window content, and uses that for two things: pressing RESTART in personalDNSfilter
  (`Filter.java`), and the name of the app in front when Fire OS has restarted the guard while
  Proton was on. No other app's content is looked into, and it has no way to send anything.

## Setup and build

`./scripts/vpn.sh` installs and configures it, `./scripts/vpn.sh status` shows its state and
`./scripts/vpn.sh off` stops it. `./vpnguard/build.sh` builds the APK; `tests/PolicyTest.java`
tests the decisions without a TV. On the TV: `adb logcat -s dontv-vpn`.

The APK in this folder is signed with a key that is not in the repository. A build signed with
another key needs `adb uninstall tv.dontv.vpnguard` first.
