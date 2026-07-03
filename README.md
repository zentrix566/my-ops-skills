# my-ops-skills

运维排查技能库。把每次线上排障的经验固化成可复用的 Skill，配合 AI 智能体快速定位问题。

## 主要功能

- 决策树式排查路径，避免盲目跑一堆命令
- 一键快照脚本 `quick-check.sh`，30 秒采集负载画像
- 覆盖常见场景：日志轰炸、NFS 慢、软中断、D 状态、常规 CPU 密集

## 已有技能

### server-load-troubleshoot

服务器负载高排查。覆盖场景：

- **rsyslogd / audit 日志轰炸**：EDR 审计日志每小时刷几十万条，吃满 CPU
- **NFS 存储延迟**：D 状态进程 + `rpc_wait_bit_killable` → read RTT 飙到 134ms
- **软中断 si 高**：单队列 virtio 网卡，NET_RX 集中在单核
- **常规 CPU 密集**：进程跑飞、GC 频繁、慢查询

## 使用方式

### 方式 1：在服务器上跑快照

把 `scripts/quick-check.sh` 拷贝到目标服务器，执行：

```bash
bash scripts/quick-check.sh
```

把输出贴给 AI，AI 会加载 `SKILL.md` 里的决策树帮你定位。

### 方式 2：让 AI 引导排查

对 AI 说："服务器负载高了，帮我排查"，AI 会按 `SKILL.md` 的决策树逐步引导执行命令、分析输出。

## 常用命令

采集一次现场快照（本地或远端都可）：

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
```

## 目录结构

```
my-ops-skills/
├── README.md
├── LICENSE
├── .gitignore
├── SKILL.md                    # server-load-troubleshoot 技能定义
└── scripts/
    └── quick-check.sh          # 一键快照脚本
```

## 贡献

每次线上排障完成后，把新的排查路径补充到对应 skill 中。

## 作者

zentrix566

## 许可证

[MIT](./LICENSE)
