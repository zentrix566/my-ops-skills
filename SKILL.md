---
name: server-load-troubleshoot
description: 服务器负载高排查技能。当用户反馈服务器负载高、CPU 高、系统卡顿、响应慢、load average 异常时触发。覆盖 rsyslogd/audit 日志轰炸、NFS 存储延迟、软中断 si 高、D 状态进程等常见场景。支持一键快照和决策树定位。
---

# 服务器负载高排查

本技能将两天的排查经验压缩成决策树。不要上来就盲目跑一堆命令——先看整体画像，再按分支深入。

## 触发条件

用户提到以下任一关键词时触发：
- 负载高、load average 高、CPU 高、系统卡顿、响应慢
- 服务器告警、服务器问题
- rsyslogd、audit、NFS、软中断、D 状态

---

## 第一阶段：30 秒整体画像

让用户在目标服务器上执行以下命令，把输出贴回来：

```bash
# 一键快照（或分开跑下面四行）
echo "=== uptime ===" && uptime \
  && echo "=== CPU ===" && top -bn1 | head -5 \
  && echo "=== top5 CPU ===" && ps aux --sort=-%cpu | head -6 \
  && echo "=== D-state ===" && ps aux | awk '$8 ~ /D/ {print $0}' | head -10 \
  && echo "=== D-state count ===" && ps aux | awk '$8 ~ /D/' | wc -l
```

拿到输出后，按以下顺序判断：

### 1.1 先看 load average

```
load average: X.XX, Y.YY, Z.ZZ  /  CPU核数N
```

- `X / N > 1.0`：每个核排队超过 1 个任务 → 确认有问题
- 看 1min / 5min / 15min 趋势：`1min > 15min` → 正在恶化中；`1min < 15min` → 已在恢复

### 1.2 看 CPU 拆解（`%Cpu(s)` 行）

| 指标 | 正常值 | 异常判定 | 指向 |
|------|--------|---------|------|
| `us` (user) | < 50% | 单个进程 > 80% | 用户态进程 CPU 密集，看 top5 |
| `sy` (system) | < 10% | > 20% | 内核态消耗高，配合 si 看 |
| `wa` (iowait) | < 5% | > 10% | I/O 等待，大概率 NFS/磁盘 → 第二阶段 |
| `si` (softirq) | < 1% | > 10% | 网络软中断高 → 第三阶段 |
| `hi` (hardirq) | < 1% | > 5% | 硬中断高，配合 si 看 |
| `id` (idle) | > 30% | < 10% | CPU 真忙；> 30% 但负载高 → 等的不是 CPU |
| `st` (steal) | < 5% | > 10% | 虚拟化宿主机超卖 |

### 1.3 看 top5 进程

- `rsyslogd` CPU > 20%：→ 分支 A（日志轰炸）
- `nginx` / `java` / 业务进程 D 状态：→ 第二阶段
- 某进程 CPU > 80% 且 R 状态：常规 CPU 密集，`strace -c -p <PID>` 看它在忙什么

### 1.4 分支分派

| 特征 | 跳转 |
|------|------|
| rsyslogd CPU 高、top5 有 rsyslogd | → 分支 A |
| D 状态进程 > 2 个、wa > 10% | → 第二阶段（NFS/I/O） |
| si > 15%、NET_RX 集中在单核 | → 第三阶段（软中断） |
| 以上都不明显、id < 10% | → 分支 D（常规 CPU 密集） |

---

## 分支 A：rsyslogd / audit 日志轰炸

### A.1 确认谁在刷日志

```bash
journalctl --since "1 hour ago" | awk '{print $5}' | sort | uniq -c | sort -rn | head -5
```

- `audit:` 排第一且 > 10000 条 → EDR 审计日志轰炸
- `kernel:` 排第一 → 内核日志异常
- 某业务进程排第一 → 业务日志打太多

### A.2 确认 rsyslog 配置

```bash
grep -v "^#" /etc/rsyslog.conf | grep -v "^$"
ls /etc/rsyslog.d/
```

- 看到 `*.debug` → 日志级别太宽松
- 看到 `imjournal` → rsyslog 从 journald 拉日志

### A.3 解决

**治标（立即生效，风险低）**：
```bash
echo ':msg, contains, "audit" stop' > /etc/rsyslog.d/ignore-audit.conf
systemctl restart rsyslog
```

**治本（需评估）**：
- 改 auditctl 规则或 EDR 策略，从源头减少审计事件
- `auditctl -l` 查看当前规则

### A.4 验证

```bash
# 等几分钟后
top -bn1 | grep rsyslogd    # CPU 应降到正常
journalctl --since "5 min ago" | awk '{print $5}' | sort | uniq -c | sort -rn | head -3
```

---

## 第二阶段：D 状态 / I/O 等待排查

### B.1 确认卡在哪种 I/O

```bash
# 列出所有 D 状态进程，取第一个看 wchan
ps aux | awk '$8 ~ /D/ {print $2, $11}'
PID=$(ps aux | awk '$8 ~ /D/ {print $2; exit}')
cat /proc/$PID/wchan 2>/dev/null
cat /proc/$PID/stack 2>/dev/null | head -5
```

**wchan 解读**：

| wchan 值 | 含义 | 下一步 |
|----------|------|--------|
| `rpc_wait_bit_killable` | 卡在 NFS（SUNRPC） | → 分支 B-NFS |
| `nfs_wait_*` | 卡在 NFS 操作 | → 分支 B-NFS |
| `io_schedule` | 卡在本地磁盘 I/O | → 分支 B-磁盘 |
| `wait_on_page_*` | 卡在内存页 | → 分支 B-磁盘 |
| `0` | 采样边界（进程刚好切换），换一个 D 进程再看 | — |

### B-NFS：NFS 存储慢

```bash
# 挂载一览
mount | grep nfs

# 容量
df -h | grep :

# 操作分布（看 open/close 占比）
nfsstat -c | grep -A2 "Client nfs v4"

# 实时延迟（看 avg RTT 和 retrans）
nfsiostat 1 2 2>/dev/null
```

**关键判定**：

| 指标 | 正常 | 异常 | 说明 |
|------|------|------|------|
| `read avg RTT` | < 20ms | > 50ms | NFS 服务端慢 |
| `retrans` | 0 | > 0 | 网络丢包，非服务端问题 |
| 容量 | < 80% | > 90% | 满存储性能劣化 |
| `open_noat` 占比 | < 20% | > 40% | 海量 open/close，考虑 open_file_cache |
| `ops/s` | < 100 | > 200 | NFS 操作压力大 |

**本地能做的**：

| 手段 | 解决什么 | 命令/配置 |
|------|---------|----------|
| `open_file_cache` | 减少 NFS open/close | nginx: `open_file_cache max=20000 inactive=60s;` |
| 热点文件本地缓存 | 减少 NFS read | 取决于 nginx 是静态服务还是反向代理 |

**找存储团队时给的硬数据**：
> NFS `X.X.X.X:/path` read RTT = XXms（正常 < 20ms），retrans=0 排除网络丢包，问题在服务端。该存储容量 XX%。

### B-磁盘：本地磁盘 I/O

```bash
iostat -x 1 3
```

关注 `%util`（> 90% = 磁盘瓶颈）、`await`（> 20ms = I/O 等待严重）。

---

## 第三阶段：软中断 si 高

### C.1 确认软中断分布

```bash
cat /proc/softirqs | grep -E "NET_RX|NET_TX"
```

- NET_RX 集中在单个 CPU → 网卡单队列瓶颈
- 分布均匀 → 流量真的大

### C.2 确认网卡队列数

```bash
ethtool -l eth0
```

- `Combined: 1` → 单队列网卡（虚拟机 virtio 常见），无法硬件分摊
- `Combined: 4+` → 多队列，检查中断亲和性

### C.3 确认中断分布

```bash
cat /proc/interrupts | grep "eth0\|virtio" | head -10
```

### C.4 缓解手段（单队列网卡）

```bash
# RPS（软件分摊，效果有限）
echo f > /sys/class/net/eth0/queues/rx-0/rps_cpus
echo 32768 > /sys/class/net/eth0/queues/rx-0/rps_flow_cnt
echo 32768 > /proc/sys/net/core/rps_sock_flow_entries
```

> RPS 对单队列网卡效果有限，根治需宿主机增加 virtio 队列数（需停机）。

---

## 分支 D：常规 CPU 密集

```bash
# 找 CPU 大户
ps aux --sort=-%cpu | head -11

# 看它在忙什么（临时采样 10 秒，生产慎用）
strace -c -p <PID> &
sleep 10
kill %1
```

常见场景：
- Java 进程：GC 频繁 → `jstat -gc <PID> 1s`，考虑调 JVM 参数
- MySQL/数据库：慢查询 → `SHOW FULL PROCESSLIST`
- 某脚本/定时任务跑飞 → 看 crontab
