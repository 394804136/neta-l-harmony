#!/bin/bash
# 编「车辆数据桥」APK：无 Gradle，aapt2 + javac + d8 + apksigner
set -e
cd "$(dirname "$0")"

SDK=${ANDROID_SDK:-$HOME/android/sdk}
BT=${ANDROID_BUILD_TOOLS:-$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -1)}
PLAT=$SDK/platforms/android-33/android.jar
OUT=build

[ -f "$PLAT" ] || { echo "缺 $PLAT"; exit 1; }
[ -x "$BT/aapt2" ] || { echo "缺 aapt2（$BT）"; exit 1; }

rm -rf $OUT && mkdir -p $OUT/classes $OUT/dex

echo "① aapt2 链接（无资源，只要 manifest）"
$BT/aapt2 link -o $OUT/base.apk -I $PLAT --manifest AndroidManifest.xml \
  --min-sdk-version 26 --target-sdk-version 30 --version-code 6 --version-name 0.3

echo "② javac"
find src -name "*.java" > $OUT/sources.txt
SDKJAR="libs/netamade-vehicle-data-sdk-v1.jar"
javac -source 8 -target 8 -nowarn -encoding UTF-8 -classpath "$PLAT:$SDKJAR" \
  -d $OUT/classes @$OUT/sources.txt 2>&1 | grep -v "bootstrap class path" || true
[ -f $OUT/classes/com/netal/vdsbridge/VdsCore.class ] || { echo "✗ javac 失败"; exit 1; }
echo "   class 文件数 $(find $OUT/classes -name '*.class' | wc -l)"

echo "③ d8 → classes.dex"
$BT/d8 --release --min-api 26 --lib $PLAT --output $OUT/dex $(find $OUT/classes -name "*.class") "$SDKJAR"

echo "④ 组装 + 签名"
cp $OUT/base.apk $OUT/app-unsigned.apk
(cd $OUT && zip -q -j app-unsigned.apk dex/classes.dex)

KS=${KEYSTORE:-keys/release.jks}
if [ ! -f $KS ]; then
  mkdir -p $(dirname $KS)
  keytool -genkeypair -keystore $KS -storepass changeit -keypass changeit \
    -alias netal -keyalg RSA -keysize 2048 -validity 10950 \
    -dname "CN=VDS Bridge, OU=personal, O=personal, L=Unknown, C=CN" >/dev/null 2>&1
  echo "   已生成签名证书 $KS"
fi
$BT/zipalign -f 4 $OUT/app-unsigned.apk $OUT/app-aligned.apk
$BT/apksigner sign --ks $KS --ks-pass pass:changeit --key-pass pass:changeit \
  --v1-signing-enabled true --v2-signing-enabled true \
  --out $OUT/vdsbridge.apk $OUT/app-aligned.apk
$BT/apksigner verify $OUT/vdsbridge.apk && echo "✓ $OUT/vdsbridge.apk"
ls -lh $OUT/vdsbridge.apk | awk '{print "  大小 "$5}'
