#!/system/bin/sh
# carpd 看护脚本：保证车机重启/下电回来之后，CarPropDaemon 和（可选的）组网节点还会自己起来。
#
# 用车机自带 sh 跑，不需要 su：
#   adb shell 'sh /data/local/tmp/carpd.sh' &
#
# 三件事：
#   1. 同一 boot_id 只允许一份看护在跑（开机后第一个拉起的赢，其余立刻退出）；
#   2. 每 20 秒确认 CarPropDaemon 活着，死了就重新 setsid 拉起来；
#   3. /data/local/tmp/easytier/hs.sh 存在就顺带拉起组网节点，并把网关 /32 路由补上。
#
# 参数都能用环境变量覆盖：DEX / PORT / ET_SCRIPT / ET_IP / ET_GW

DEX=${DEX:-/data/local/tmp/carpd.dex}
PORT=${PORT:-26002}
LOCK=/data/local/tmp/carpd.lock
WLOG=/data/local/tmp/carpd_watch.log
DLOG=/data/local/tmp/carpd.log
ET_SCRIPT=${ET_SCRIPT:-/data/local/tmp/easytier/hs.sh}
ET_IP=${ET_IP:-10.0.0.2}
ET_GW=${ET_GW:-10.0.0.1}

# —— 1. 同一 boot 只管一份 ——
BOOT=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
if [ -f $LOCK ]; then
  OLD_PID=$(awk '{print $1}' $LOCK 2>/dev/null)
  OLD_BOOT=$(awk '{print $2}' $LOCK 2>/dev/null)
  if [ "$OLD_BOOT" = "$BOOT" ] && [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null; then
    exit 0
  fi
fi
echo "$$ $BOOT" > $LOCK

# 上一个 boot 遗留的看护（boot_id 已变）先清掉，避免叠着跑
for p in $(pgrep -f '[/]data/local/tmp/carpd[.]sh'); do
  [ "$p" -lt "$$" ] && kill -9 "$p" 2>/dev/null
done

while true; do
  # —— 2. 守护进程 ——
  if ! pgrep -f "[C]arPropDaemon $PORT" >/dev/null 2>&1; then
    echo "$(date +%F_%T) carpd start" >> $WLOG
    setsid app_process64 \
      -Djava.class.path=$DEX:/system/framework/android.car.jar \
      /system/bin CarPropDaemon $PORT >> $DLOG 2>&1 &
    sleep 3
  fi

  # —— 3. 可选：组网节点（脚本自己写好，凭据不放在本仓库）——
  if [ -x $ET_SCRIPT ] && ! pgrep -f "[i]nstance-name" >/dev/null 2>&1; then
    echo "$(date +%F_%T) et start" >> $WLOG
    setsid $ET_SCRIPT </dev/null >> "$(dirname $ET_SCRIPT)/hs.log" 2>&1 &
    sleep 4
  fi
  if pgrep -f "[i]nstance-name" >/dev/null 2>&1; then
    T=$(ip -o -4 addr show | awk -v ip="$ET_IP" '{split($4,a,"/"); if (a[1]==ip) {print $2; exit}}')
    [ -n "$T" ] && ip route replace $ET_GW/32 dev $T src $ET_IP 2>/dev/null
  fi

  sleep 20
done
