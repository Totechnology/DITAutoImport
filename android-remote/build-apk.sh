#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
export JAVA_HOME="${JAVA_HOME:-$HOME/Library/Java/JDK17}"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android}"
export PATH="$JAVA_HOME/bin:$PATH"

ANDROID_JAR="$ANDROID_HOME/platforms/android-34/android.jar"
BT="$ANDROID_HOME/build-tools/34.0.0"
OUT_DIR="$ROOT_DIR/build"
DIST_DIR="$ROOT_DIR/dist"
KEYSTORE_DIR="$ROOT_DIR/keystore"
KEYSTORE="$KEYSTORE_DIR/dit-remote.keystore"

rm -rf "$OUT_DIR/compiled_res.zip" "$OUT_DIR/classes" "$OUT_DIR/dex" "$OUT_DIR/gen" "$OUT_DIR/unaligned.apk" "$OUT_DIR/unsigned.apk" "$OUT_DIR/aligned.apk"
mkdir -p "$OUT_DIR/classes" "$OUT_DIR/dex" "$OUT_DIR/gen" "$DIST_DIR" "$KEYSTORE_DIR"

echo "[1/6] Compiling resources with aapt2..."
"$BT/aapt2" compile --dir "$ROOT_DIR/res" -o "$OUT_DIR/compiled_res.zip"
"$BT/aapt2" link -o "$OUT_DIR/unaligned.apk" \
    --manifest "$ROOT_DIR/AndroidManifest.xml" \
    -I "$ANDROID_JAR" \
    --java "$OUT_DIR/gen" \
    "$OUT_DIR/compiled_res.zip"

echo "[2/6] Compiling Java sources..."
JAVAC_SOURCES=$(find "$ROOT_DIR/src" "$OUT_DIR/gen" -name "*.java")
javac -source 8 -target 8 \
    -encoding UTF-8 \
    -cp "$ANDROID_JAR" \
    -d "$OUT_DIR/classes" \
    $JAVAC_SOURCES

echo "[3/6] Dexing with d8..."
CLASS_FILES=$(find "$OUT_DIR/classes" -name "*.class")
"$BT/d8" --lib "$ANDROID_JAR" --min-api 26 --output "$OUT_DIR/dex" $CLASS_FILES

echo "[4/6] Adding classes.dex..."
cp "$OUT_DIR/unaligned.apk" "$OUT_DIR/unsigned.apk"
python3 - "$OUT_DIR/unsigned.apk" "$OUT_DIR/dex/classes.dex" <<'PYEOF'
import sys, zipfile, shutil
apk, dex = sys.argv[1], sys.argv[2]
tmp = apk + ".tmp"
with zipfile.ZipFile(apk, 'r') as zin, zipfile.ZipFile(tmp, 'w', compression=zipfile.ZIP_DEFLATED) as zout:
    for item in zin.infolist():
        zout.writestr(item, zin.read(item.filename))
    zout.write(dex, "classes.dex")
shutil.move(tmp, apk)
PYEOF

echo "[5/6] Aligning..."
"$BT/zipalign" -f 4 "$OUT_DIR/unsigned.apk" "$OUT_DIR/aligned.apk"

if [ ! -f "$KEYSTORE" ]; then
    echo "Generating signing keystore (one-time, kept for future updates)..."
    keytool -genkeypair -v -keystore "$KEYSTORE" \
        -alias ditremote -keyalg RSA -keysize 2048 -validity 10000 \
        -storepass ditremote123 -keypass ditremote123 \
        -dname "CN=DIT Remote, OU=DIT, O=DITAutoImport, C=CN" 2>/dev/null
fi

echo "[6/6] Signing and verifying..."
"$BT/apksigner" sign \
    --ks "$KEYSTORE" \
    --ks-key-alias ditremote \
    --ks-pass pass:ditremote123 \
    --key-pass pass:ditremote123 \
    --out "$DIST_DIR/DIT-Remote.apk" \
    "$OUT_DIR/aligned.apk"

"$BT/apksigner" verify --print-certs "$DIST_DIR/DIT-Remote.apk"
"$BT/aapt2" dump badging "$DIST_DIR/DIT-Remote.apk" | head -8
ls -lh "$DIST_DIR/DIT-Remote.apk"
echo "APK READY: $DIST_DIR/DIT-Remote.apk"
