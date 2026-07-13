# my-ops-skills

运维排查技能库。把每次线上排障的经验固化成可复用的 Skill，配合 AI 智能体快速定位问题。

## 主要功能

- 决策树式排查路径，避免盲目跑一堆命令
- 一键采集脚本，快速定位问题：
  - `quick-check.sh` - 30秒采集CPU/内存/负载/进程/端口等负载画像
  - `server-health-check.sh` - 服务器全面健康巡检（CPU/内存/磁盘/端口/容器/服务识别）
  - `var-disk-troubleshoot.sh` - /var分区满盘隐患深度排查（幽灵文件/inode/日志轮转/rsyslog状态）
- 覆盖常见场景：日志轰炸、NFS 慢、软中断、D 状态、常规 CPU 密集、磁盘满

## 已有技能

### server-load-troubleshoot

服务器负载高排查。覆盖场景：

- **rsyslogd / audit 日志轰炸**：EDR 审计日志每小时刷几十万条，吃满 CPU
- **NFS 存储延迟**：D 状态进程 + `rpc_wait_bit_killable` → read RTT 飙到 134ms
- **软中断 si 高**：单队列 virtio 网卡，NET_RX 集中在单核
- **常规 CPU 密集**：进程跑飞、GC 频繁、慢查询

## 使用方式

### 方式 1：服务器健康巡检（全面摸底）

新接手服务器或需要做常规巡检时，执行：

```bash
sudo bash scripts/server-health-check.sh
```

输出系统信息、CPU/内存/负载、磁盘使用率、监听端口、TOP进程、Docker/K8s、业务目录、自动识别运行服务。

### 方式 2：/var分区满盘排查

当/var分区使用率告警时，执行：

```bash
sudo bash scripts/var-disk-troubleshoot.sh
```

深度排查：磁盘/inode使用率、幽灵文件（已删除未释放）、GSE/rsyslog日志状态、YUM缓存、大文件扫描、tmpfs内存占用等9大项。

### 方式 3：快速负载快照（配合AI排查）

服务器负载高问题，需要快速采集现场时，执行：

```bash
bash scripts/quick-check.sh
```

把输出贴给 AI，AI 会加载 `SKILL.md` 里的决策树帮你定位。

### 方式 2：让 AI 引导排查

对 AI 说："服务器负载高了，帮我排查"，AI 会按 `SKILL.md` 的决策树逐步引导执行命令、分析输出。

## 常用命令

服务器全面健康巡检：

```bash
sudo bash scripts/server-health-check.sh
```

/var分区满盘深度排查：

```bash
sudo bash scripts/var-disk-troubleshoot.sh
```

采集一次负载问题快照（本地或远端都可）：

```bash
bash scripts/quick-check.sh
```

把快照结果重定向到文件，便于粘贴给 AI 或存档：

```bash
bash scripts/quick-check.sh > snapshot-$(date +%Y%m%d-%H%M).txt
```

远程执行（不落地脚本，一次性跑）：

```bash
ssh user@host 'bash -s' < scripts/quick-check.sh
ssh user@host 'sudo bash -s' < scripts/server-health-check.sh
ssh user@host 'sudo bash -s' < scripts/var-disk-troubleshoot.sh
```

## 目录结构

```
my-ops-skills/
├── README.md
├── LICENSE
├── .gitignore
├── SKILL.md                           # server-load-troubleshoot 技能定义
└── scripts/
    ├── quick-check.sh                 # 快速负载快照脚本（配合AI排障）
    ├── server-health-check.sh         # 服务器全面健康巡检脚本
    └── var-disk-troubleshoot.sh       # /var分区满盘隐患深度排查脚本
```

## 贡献

每次线上排障完成后，把新的排查路径补充到对应 skill 中。

## 作者

zentrix566

## 许可证

[MIT](./LICENSE)
