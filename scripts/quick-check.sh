#!/bin/bash
# quick-check.sh — 服务器负载问题一键快照
# 用法: bash quick-check.sh
# 把输出贴给 AI，配合 server-load-troubleshoot skill 快速定位

echo "========== 服务器负载快照 $(date) =========="
echo ""

echo "=== 1. uptime ==="
uptime
echo ""

echo "=== 2. CPU 拆解 ==="
top -bn1 | head -5
echo ""

echo "=== 3. TOP5 CPU 进程 ==="
ps aux --sort=-%cpu | head -6
echo ""

echo "=== 4. D 状态进程 ==="
D_COUNT=$(ps aux | awk '$8 ~ /D/' | wc -l)
echo "D-state count: $D_COUNT"
ps aux | awk '$8 ~ /D/ {print $0}' | head -10
echo ""

echo "=== 5. D 状态 wchan（前 3 个） ==="
for pid in $(ps aux | awk '$8 ~ /D/ {print $2}' | head -3); do
    wchan=$(cat /proc/$pid/wchan 2>/dev/null)
    cmd=$(cat /proc/$pid/cmdline 2>/dev/null | tr '\0' ' ')
    echo "PID $pid [$cmd] -> wchan: $wchan"
done
echo ""

echo "=== 6. NFS 挂载与容量 ==="
mount 2>/dev/null | grep nfs
df -h 2>/dev/null | grep :
echo ""

echo "=== 7. NFS 实时延迟 ==="
nfsiostat 1 2 2>/dev/null || echo "nfsiostat not available (nfs-utils not installed)"
echo ""

echo "=== 8. 软中断分布 ==="
cat /proc/softirqs 2>/dev/null | grep -E "NET_RX|NET_TX"
echo ""

echo "=== 9. 网卡队列数 ==="
for iface in $(ls /sys/class/net/ 2>/dev/null | grep -v lo); do
    queues=$(ls -d /sys/class/net/$iface/queues/rx-* 2>/dev/null | wc -l)
    echo "$iface: $queues RX queue(s)"
done
echo ""

echo "=== 10. rsyslogd CPU ==="
ps aux 2>/dev/null | grep [r]syslogd | awk '{print "CPU:", $3"%", "PID:", $2}'
echo ""

echo "=== 11. 最近 1 小时日志 TOP3 来源 ==="
journalctl --since "1 hour ago" 2>/dev/null | awk '{print $5}' | sort | uniq -c | sort -rn | head -3 || echo "journalctl not available"
echo ""

echo "========== 快照结束 =========="
