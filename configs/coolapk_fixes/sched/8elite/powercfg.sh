set_value() {
  value=$1
  path=$2
  if [[ -f $path ]]; then
    current_value="$(cat $path)"
    if [[ ! "$current_value" = "$value" ]]; then
      chmod 0664 "$path"
      echo "$value" > "$path"
    fi;
  fi;
}

lock_value() {
  if [[ -f $2 ]];then
    chmod 644 $2
    echo $1 > $2
    chmod 444 $2
  fi
}

dev_mount=/dev/$(cat /dev/urandom | tr -dc 'a-z_' | head -c 8; echo)
# v1.2: 记录所有被改动/绑定的节点，供 uninstall.sh 精确回滚
STATE_DIR="$(dirname "$0")/.state"
mkdir -p "$STATE_DIR" 2>/dev/null
record() { echo "$1" >> "$STATE_DIR/$2" 2>/dev/null; }

# hide_value /sys/module/task_turbo/parameters/feats [write_value]
hide_value() {
  if [[ -e "$1" ]]; then
    umount "$1" 2>/dev/null
    c_path="$dev_mount${1}"
    if [[ ! -f "$c_path" ]]; then
      mkdir -p "$c_path"
      rm -r "$c_path"
    fi
    cp -f "$1" "$c_path"
    if [[ "$2" != "" ]]; then
      set_value "$2" "$1"
    fi
    mount --bind "$c_path" "$1"
    record "$1" bind_mounts
  else
    echo "$1" Not Found!
  fi
}

for c in 0 6; do
  lock_value 0 /sys/devices/system/cpu/cpufreq/policy$c/walt/adaptive_high_freq
  lock_value 0 /sys/devices/system/cpu/cpufreq/policy$c/walt/adaptive_low_freq
done
echo 1024 > /proc/sys/kernel/sched_util_clamp_max
# echo 1024 > /proc/sys/kernel/sched_util_clamp_min

hide_value /sys/module/msm_performance/parameters/cpu_max_freq '0:4294967295 1:4294967295 2:4294967295 3:4294967295 4:4294967295 5:4294967295 6:4294967295 7:4294967295'
chattr +i  /sys/module/msm_performance/parameters/cpu_max_freq
hide_value /sys/module/msm_performance/parameters/cpu_min_freq '0:0 1:0 2:0 3:0 4:0 5:0 6:0 7:0'
chattr +i  /sys/module/msm_performance/parameters/cpu_min_freq

t_message=/sys/class/thermal/thermal_message
if [[ -f $t_message/cpu_limits ]]; then
  chmod 664 $t_message/cpu_limits
  for i in $(seq 0 7); do
    maxfreq=$(cat /sys/devices/system/cpu/cpu$i/cpufreq/cpuinfo_max_freq)
    echo cpu$i $maxfreq > $t_message/cpu_limits
  done
  chmod 444 $t_message/cpu_limits
fi
hide_value $t_message/temp_state 0
hide_value $t_message/market_download_limit 0
hide_value $t_message/cpu_nolimit_temp 49500

lock_value 1 /sys/module/perfmgr/parameters/load_scaling_y

rmdir /dev/cpuset/background/untrustedapp
rmdir /dev/cpuset/foreground/boost
echo $(pgrep -f kcompactd0) > /dev/cpuset/foreground/tasks
echo 88 88 > /sys/devices/system/cpu/cpu6/core_ctl/busy_up_thres
echo 62 62 > /sys/devices/system/cpu/cpu6/core_ctl/busy_down_thres
echo 16 > /sys/devices/system/cpu/cpu6/core_ctl/offline_delay_ms
pgrep kswapd0 > /dev/cpuset/top-app/tasks

c_min(){
  echo $(cat /sys/devices/system/cpu/cpufreq/policy*/cpuinfo_min_freq)
}
# Xiaomi
if [[ -d /proc/mi_display ]]; then
  for dir in /sys/module/migt/parameters /sys/module/metis/parameters /proc/sys/migt /sys/class/misc/migt /sys/module/mi_game/parameters;do
    if [[ -d $dir ]];then
      for file in `ls $dir`; do
        case "$file" in
          'add_'*)
            chmod 444 $dir/$file
          ;;
          glk_maxfreq)
            lock_value '0 0 0' $dir/$file
          ;;
          min_cluster_freqs|user_min_freq)
            lock_value '0,0,0' $dir/$file
          ;;
          glk_minfreq)
            lock_value "$(c_min)" $dir/$file
          ;;
          migt_ceiling_freq|migt_freq)
            lock_value '0:0 1:0 2:0 3:0 4:0 5:0 6:0 7:0' $dir/$file
          ;;
          glk_fbreak_enable|force_cluster_sched_enable|glk_freq_limit_start|glk_freq_limit_walt|thermal_break_enable|is_break_enable|mi_freq_enable|force_stask_to_big|freq_break_enable|enable_pkg_monitor|flt_enable_other|flt_in_frame_enable|cluaff_control|override_schedboost_in_coldstart|metis_schlat_enable|limit_bgtask_sched|choose_cpu_exclusive_enable|frame_boost_enable)
            lock_value 0 $dir/$file
          ;;
          flt_deq_ajust_enable|flt_in_frame_enable|flt_preboost_enable|flt_wakeup_enable)
            lock_value 0 $dir/$file
          ;;
          # 导致Xiaomi 15上日常会非常激进的使用大核
          mi_fboost_enable)
            set_value 1 $dir/$file
          ;;
          render_prefer_cluster|vip_prefer_cluster|stask_prefer_cluster|ip_prefer_cluster)
            lock_value -1 $dir/$file
          ;;
          glk_disable|affinity_only|force_reset_runtime|reset_clus_affinity_uidlist|reset_rebind_task|clean_user_group)
            lock_value 1 $dir/$file
          ;;
          game_minfreq_limit|game_maxfreq_limit)
            lock_value '0 0 0' $dir/$file
          ;;
          flt_preboost_cluster_enable)
            lock_value '0,0' $dir/$file
          ;;
          flt_cal_freq_enable|flt_in_frame_enable_cluster)
            lock_value '0,0,0,0' $dir/$file
          ;;
        esac
      done
    fi
  done
  # 只在节点确实存在时才 chmod，避免对不存在的路径报错
  [[ -d /sys/module/metis/parameters ]] && chmod 444 /sys/module/metis/parameters
  [[ -d /sys/module/migt/parameters ]] && chmod 444 /sys/module/migt/parameters
  # joyose 是独立的小米性能服务，与 migt/metis 参数是两回事：
  # 即使 migt/metis 存在并已被接管，joyose 仍可能介入干扰，故无条件停用。
  # （v1.3 一度改成"有 migt/metis 就不杀"，事后确认该假设不成立，已改回官方行为）
  am force-stop com.xiaomi.joyose
fi

# OnePlus
if [[ -d  /proc/game_opt ]]; then
  hide_value /proc/game_opt/cpu_max_freq '0:2147483647 1:2147483647 2:2147483647 3:2147483647 4:2147483647 5:2147483647 6:2147483647 7:2147483647'
  hide_value /proc/game_opt/cpu_min_freq '0:0 1:0 2:0 3:0 4:0 5:0 6:0 7:0'
  # hide_value /proc/game_opt/disable_cpufreq_limit 1
  # v1.3：oplus-votable 不是所有 OPPO 系机型都有，加存在性判断
  [[ -e /proc/oplus-votable/GAUGE_UPDATE/force_val ]] && set_value '1000' /proc/oplus-votable/GAUGE_UPDATE/force_val
  [[ -e /proc/oplus-votable/GAUGE_UPDATE/force_active ]] && set_value '1' /proc/oplus-votable/GAUGE_UPDATE/force_active
  stop thermal-engine
  start thermal-engine
fi


# AYANEO
if [[ "$(getprop ro.product.manufacturer)" == 'AYANEO' ]]; then
  stop thermal-engine
  for tz in `ls /sys/class/thermal | grep thermal_zone`
  do
    if [[ -f /sys/class/thermal/$tz/trip_point_0_temp ]] && [[ $(cat /sys/class/thermal/$tz/trip_point_0_temp) -lt "105000" ]] && [[ $(cat /sys/class/thermal/$tz/trip_point_0_temp) -gt "70000" ]]; then
      echo 105000 > /sys/class/thermal/$tz/trip_point_0_temp
    fi
  done
fi

echo 99 > /proc/sys/walt/walt_rtg_cfs_boost_prio # default 119
echo 1 > /proc/sys/walt/sched_pipeline_util_thres # default 400
echo 1 > /proc/sys/walt/walt_low_latency_task_threshold # default 325

# ---- 保守优化：按"节点是否存在"处理，不按品牌猜 ----
# 原则：只写【确认存在】且【语义已知】的节点，不存在就跳过，绝不报错。
# 这样任何机型走到的分支都是它真正支持的。
# ⚠ 不要在这里重复写上面已设过的节点（load_scaling_y / sched_pipeline_util_thres
#   等），重复写会让"以谁为准"变模糊。
set_if() {   # set_if <值> <路径>
  [[ -e "$2" ]] && echo "$1" > "$2" 2>/dev/null
}

# 关闭小米系"强制大核绑定 / 簇亲和覆盖"（有才关，没有就跳过）。
# 这两个节点会让调度无视负载把任务塞大核，是日常耗电的常见来源。
set_if 0 /sys/module/perfmgr/parameters/force_stask_to_big
set_if 0 /sys/module/perfmgr/parameters/cluaff_control

# msm_performance：显式清掉厂商侧的 min 限制（存在才写）。
# 厂商服务有时会把 min 抬起来，导致降频降不下去。
set_if '0:0 1:0 2:0 3:0 4:0 5:0 6:0 7:0' /sys/module/msm_performance/parameters/cpu_min_freq

# V2.0 Stable：轻载防脉冲偷跑开关（默认开启，除非明确写入 0）
IDLE_GUARD="1"
if [ -r /data/adb/love_hp/idle_guard.on ]; then
  read -r IDLE_GUARD < /data/adb/love_hp/idle_guard.on 2>/dev/null
fi
if [ "$IDLE_GUARD" != "0" ]; then
  set_if 1 /proc/sys/walt/sched_conservative_pl
  set_if 0 /proc/sys/walt/sched_boost
  set_if 3000 /sys/devices/system/cpu/cpufreq/policy0/walt/up_rate_limit_us
  set_if 500 /sys/devices/system/cpu/cpufreq/policy0/walt/down_rate_limit_us
  set_if 6000 /sys/devices/system/cpu/cpufreq/policy6/walt/up_rate_limit_us
  set_if 500 /sys/devices/system/cpu/cpufreq/policy6/walt/down_rate_limit_us
fi

# WALT 游戏库/线程识别 —— 严格遵循用户持久化开关，不再被切换档位强制清空
WALT_LIB_ON="0"
if [ -r /data/adb/love_hp/walt_lib.on ]; then
  read -r WALT_LIB_ON < /data/adb/love_hp/walt_lib.on 2>/dev/null
fi
if [ "$WALT_LIB_ON" = "1" ]; then
  echo 'libunity.so, libfb.so' > /proc/sys/walt/sched_lib_name 2>/dev/null
  echo 'UnityMain' > /proc/sys/walt/sched_lib_task 2>/dev/null
else
  echo '' > /proc/sys/walt/sched_lib_name 2>/dev/null
  echo '' > /proc/sys/walt/sched_lib_task 2>/dev/null
fi
echo 1 > /proc/sys/walt/sched_disable_mvp_thres # default 3000

echo '2400000 2400000 2745600 2745600 2918400' > /proc/sys/walt/cluster0/smart_freq/ipc_freq_levels
echo '3513600 3801600 3801600 4089600 4089600' > /proc/sys/walt/cluster1/smart_freq/ipc_freq_levels

# ---------- v1.5：执行身份探测（只写一个日志文件，无副作用） ----------
# 目的：确认本脚本跑在 Scene 的什么权限上下文里。
# 如果这里能写 cpufreq，说明"借 Scene 的手改频率"这条自动标定路线可行。
# 只执行一次（有标记就不重复），避免每次应用档位都写盘。
PROBE_FLAG=/data/adb/love_hp/.probe_done
if [ ! -f "$PROBE_FLAG" ]; then
  mkdir -p /data/adb/love_hp 2>/dev/null
  {
    echo "=== powercfg.sh 执行身份探测 ==="
    echo "时间: $(date '+%Y-%m-%d %H:%M:%S')"
    echo "id: $(id 2>/dev/null)"
    echo "selinux: $(getenforce 2>/dev/null)"
    echo "父进程: $(cat /proc/$PPID/cmdline 2>/dev/null | tr '\0' ' ')"
    P=/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq
    CUR=$(cat "$P" 2>/dev/null)
    echo "policy0 当前上限: $CUR"
    ERR=$( { echo "$CUR" > "$P"; } 2>&1 ); RC=$?
    if [ "$RC" -eq 0 ]; then
      echo "cpufreq 可写: ✅ 是 —— 自动标定可走此路线"
    else
      echo "cpufreq 可写: ❌ 否 (rc=$RC) $ERR"
    fi
    M=/sys/kernel/msm_performance/parameters/cpu_max_freq
    if [ -e "$M" ]; then
      MV=$(cat "$M" 2>/dev/null)
      ERR2=$( { echo "$MV" > "$M"; } 2>&1 ); RC2=$?
      echo "msm_performance 可写: $([ "$RC2" -eq 0 ] && echo 是 || echo 否) $ERR2"
    fi
  } > /data/adb/love_hp/exec_probe.txt 2>&1
  chmod 644 /data/adb/love_hp/exec_probe.txt 2>/dev/null
  touch "$PROBE_FLAG" 2>/dev/null
fi