#!/usr/bin/env bash
# Builds vpnguard/dontv-vpnguard.apk from the bare SDK tools: no Gradle, no libraries.
# Needs a JDK 17+ and an Android SDK (ANDROID_HOME) with any platform from 30 up and build-tools.
# Usage: ./vpnguard/build.sh [--check]   --check compiles and signs with a throwaway key, and
#                                        leaves the shipped APK alone (CI)
# The signing key is not in the repository. Keep it: Android only updates an installed app
# with an APK signed by the same key.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
# shellcheck disable=SC1091
source version.env
SDK=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
[[ -z $SDK && -d /c/Android/sdk ]] && SDK=C:/Android/sdk
SDK=${SDK//\\//}
[[ -d $SDK ]] || { echo "error: set ANDROID_HOME to an Android SDK" >&2; exit 1; }
JAR=$(find "$SDK"/platforms -maxdepth 2 -name android.jar | grep -E 'android-(3[0-6])/' | sort -V | tail -1)
BT=$(find "$SDK/build-tools" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -1)
[[ -f $JAR && -d $BT ]] || { echo "error: $SDK has no platform 30-36 or no build-tools" >&2; exit 1; }
EXE=""; BAT=""
case $(uname -s) in MINGW*|MSYS*|CYGWIN*) EXE=.exe; BAT=.bat ;; esac

# A JAVA_HOME left over from a removed JDK breaks d8 and apksigner; without one they use PATH.
[[ -n ${JAVA_HOME:-} && ! -d $JAVA_HOME ]] && unset JAVA_HOME
mkdir -p build
WORK=build/work
rm -rf "$WORK"; mkdir -p "$WORK/gen" "$WORK/classes"
OUT=dontv-vpnguard.apk
KEYSTORE=${DONTV_KEYSTORE:-$HOME/.android/dontv-vpnguard.keystore}
if [[ ${1:-} == --check ]]; then OUT=build/check.apk; KEYSTORE=$WORK/check.keystore; fi
KEYPASS=${DONTV_KEYPASS:-dontvvpnguard}
if [[ ! -f $KEYSTORE ]]; then
  mkdir -p "$(dirname "$KEYSTORE")"
  MSYS2_ARG_CONV_EXCL='CN=' keytool -genkeypair -keystore "$KEYSTORE" -alias guard -keyalg RSA -keysize 2048 \
    -validity 10000 -storepass "$KEYPASS" -keypass "$KEYPASS" -dname "CN=dontv" >/dev/null 2>&1
  echo "created signing key $KEYSTORE (back it up: updates need the same key)"
fi

"$BT/aapt2$EXE" compile --dir res -o "$WORK/res.zip"
"$BT/aapt2$EXE" link -I "$JAR" --manifest AndroidManifest.xml "$WORK/res.zip" \
  --min-sdk-version 28 --target-sdk-version 28 \
  --version-code "$VERSION_CODE" --version-name "$VERSION_NAME" --java "$WORK/gen" -o "$WORK/app.apk"
find src "$WORK/gen" -name '*.java' > "$WORK/sources.txt"
javac --release 8 -Xlint:all -Xlint:-options -Xlint:-deprecation -Werror -encoding UTF-8 \
  -classpath "$JAR" -d "$WORK/classes" @"$WORK/sources.txt"
(cd "$WORK/classes" && jar cf ../classes.jar .)
"$BT/d8$BAT" --release --min-api 28 --lib "$JAR" --output "$WORK" "$WORK/classes.jar"
(cd "$WORK" && jar uf0M app.apk classes.dex)
"$BT/zipalign$EXE" -f -p 4 "$WORK/app.apk" "$WORK/aligned.apk"
"$BT/apksigner$BAT" sign --ks "$KEYSTORE" --ks-pass "pass:$KEYPASS" --key-pass "pass:$KEYPASS" --v4-signing-enabled false \
  --out "$OUT" "$WORK/aligned.apk"
"$BT/apksigner$BAT" verify "$OUT"
if [[ ${1:-} != --check ]]; then
  sum=$( { sha256sum "$OUT" 2>/dev/null || shasum -a 256 "$OUT"; } | awk '{print $1}')
  sed -i.dumbtv "s/^APK_SHA256=.*/APK_SHA256=$sum/" version.env && rm -f version.env.dumbtv
fi
echo "built vpnguard/$OUT  $(wc -c < "$OUT" | tr -d ' ') bytes"
