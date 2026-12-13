#!/bin/bash
set -e
SDK=${ANDROID_SDK:-$HOME/android/sdk}
BT=$SDK/build-tools/33.0.2
PLAT=$SDK/platforms/android-33/android.jar
OUT=build
DIST=../dist

rm -rf $OUT && mkdir -p $OUT/res $OUT/gen $OUT/classes $OUT/dex

echo "① aapt2 编译资源"
$BT/aapt2 compile --dir res -o $OUT/res/res.zip

echo "② aapt2 链接（生成 R.java + 基础 APK）"
# 版本号唯一来源：src/com/netal/key/Version.java
VCODE=$(grep -oE "CODE = [0-9]+" src/com/netal/key/Version.java | grep -oE "[0-9]+")
VNAME=$(grep -oE 'NAME = "[^"]+"' src/com/netal/key/Version.java | sed -E 's/.*"([^"]+)".*/\1/')
[ -n "$VCODE" ] && [ -n "$VNAME" ] || { echo "✗ Version.java 里读不到 CODE/NAME"; exit 1; }
echo "   versionCode=$VCODE versionName=$VNAME"
$BT/aapt2 link -o $OUT/base.apk -I $PLAT --manifest AndroidManifest.xml \
  --java $OUT/gen --min-sdk-version 26 --target-sdk-version 33 \
  --version-code "$VCODE" --version-name "$VNAME" "$OUT/res/res.zip"

echo "③ javac"
find src $OUT/gen -name "*.java" > $OUT/sources.txt
set -o pipefail
javac -source 8 -target 8 -nowarn -encoding UTF-8 \
  -classpath $PLAT \
  -d $OUT/classes @$OUT/sources.txt 2>&1 | grep -v "bootstrap class path" || true
set +o pipefail
# 真正的失败判定：javac 报错就必须停（以前用了 || true，编译失败也照样打出一个旧包）
if [ ! -f $OUT/classes/com/netal/key/MainActivity.class ] || [ ! -f $OUT/classes/com/netal/key/Backup.class ]; then
  echo "✗ javac 失败（缺关键 class），构建中止"; exit 1
fi
echo "   class 文件数 $(find $OUT/classes -name '*.class' | wc -l)"

echo "④ d8 → classes.dex"
$BT/d8 --release --min-api 26 --lib $PLAT --output $OUT/dex $(find $OUT/classes -name "*.class")

echo "⑤ 组装 APK"
cp $OUT/base.apk $OUT/app-unsigned.apk
cd $OUT && zip -q -j app-unsigned.apk dex/classes.dex && cd ..

echo "⑥ 签名"
KS=${KEYSTORE:-keys/release.jks}
if [ ! -f $KS ]; then
  mkdir -p $(dirname $KS)
  keytool -genkeypair -keystore $KS -storepass changeit -keypass changeit \
    -alias netal -keyalg RSA -keysize 2048 -validity 10950 \
    -dname "CN=Neta L Key, OU=personal, O=personal, L=Unknown, C=CN" >/dev/null 2>&1
  echo "   已生成签名证书"
fi
$BT/zipalign -f 4 $OUT/app-unsigned.apk $OUT/app-aligned.apk
$BT/apksigner sign --ks $KS --ks-pass pass:changeit --key-pass pass:changeit \
  --v1-signing-enabled true --v2-signing-enabled true \
  --out $OUT/netaL-android.apk $OUT/app-aligned.apk
$BT/apksigner verify --print-certs $OUT/netaL-android.apk | head -3 || true

mkdir -p $DIST
cp -f $OUT/netaL-android.apk $DIST/netaL-android-$VNAME.apk
echo
echo "✓ 完成: $DIST/netaL-android-$VNAME.apk"
ls -lh $DIST/netaL-android-$VNAME.apk | awk '{print "  大小 "$5}'
sha256sum $DIST/netaL-android-$VNAME.apk | cut -c1-24 | awk '{print "  sha256 "$1}'
