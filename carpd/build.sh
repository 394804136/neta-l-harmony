#!/bin/bash
# 编 carpd.dex：javac 出 class，d8 转 dex，产物 carpd.dex 直接丢进 /data/local/tmp/
set -e
cd "$(dirname "$0")"

SDK=${ANDROID_SDK:-$HOME/android/sdk}
PLATFORM=${ANDROID_PLATFORM:-android-33}
BT=$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -1)
JAR=$SDK/platforms/$PLATFORM/android.jar

[ -f "$JAR" ] || { echo "缺 $JAR（装 ${ANDROID_PLATFORM}）"; exit 1; }
[ -f "$BT/lib/d8.jar" ] || { echo "缺 $BT/lib/d8.jar"; exit 1; }

rm -rf classes dexout
mkdir classes dexout
javac -source 8 -target 8 -nowarn -cp "$JAR" -d classes CarPropDaemon.java
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --min-api 30 --output dexout classes/*.class

mv dexout/classes.dex carpd.dex
rm -rf classes dexout
ls -l carpd.dex
