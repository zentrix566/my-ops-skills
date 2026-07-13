#!/bin/bash
# ============================================================
# var-disk-troubleshoot.sh — /var分区满盘隐患一键排查脚本 v5.1
# 兼容 sh/bash，直接 bash var-disk-troubleshoot.sh 即可运行
# 建议用root执行以获取完整信息
# ============================================================

warn_count=0
err_count=0

pass()  { printf "  \033[0;32m✅\033[0m %s\n" "$1"; }
warn()  { printf "  \033[0;33m⚠️\033[0m %s\n" "$1"; warn_count=$((warn_count+1)); }
fail()  { printf "  \033[0;31m🔴\033[0m %s\n" "$1"; err_count=$((err_count+1)); }
head()  { printf "\n\033[0;36m━━━ %s ━━━\033[0m\n" "$1"; }

HOSTNAME=$(hostname)
echo "============================================================"
printf "  /var分区满盘隐患排查报告: %s\n" "$HOSTNAME"
printf "  排查时间: %s\n" "$(date '+%Y-%m-%d %H:%M:%S')"
[ "$(id -u)" -ne 0 ] && printf "  \033[0;33m⚠️  当前非root用户，部分信息可能不完整\033[0m\n"
echo "============================================================"

# ====== 0. /var挂载点检查 ======
var_mount=$(df -P /var | tail -1 | awk '{print $6}')
if [ "$var_mount" != "/var" ]; then
    warn "/var未单独分区（挂载点: $var_mount），检查结果反映的是${var_mount}分区情况"
fi

# ====== 1. 磁盘使用率 ======
head "1. /var分区磁盘使用率"
var_line=$(df -h /var | tail -1)
var_size=$(echo "$var_line" | awk '{print $2}')
var_used=$(echo "$var_line" | awk '{print $3}')
var_avail=$(echo "$var_line" | awk '{print $4}')
var_use=$(echo "$var_line" | awk '{print $5}')
var_use_num=$(echo "$var_use" | tr -d '%')
echo "  /var总容量: $var_size, 已用: $var_used, 可用: $var_avail, 使用率: $var_use"
if [ "$var_use_num" -lt 70 ] 2>/dev/null; then
    pass "/var使用率${var_use}，空间充裕"
elif [ "$var_use_num" -lt 80 ] 2>/dev/null; then
    warn "/var使用率${var_use}，接近告警水位（80%）"
elif [ "$var_use_num" -lt 90 ] 2>/dev/null; then
    fail "/var使用率${var_use}，需要尽快清理"
else
    fail "/var使用率${var_use}，严重告警！立即处理"
fi

# ====== 2. inode使用率 ======
head "2. /var分区inode使用率"
inode_line=$(df -i /var | tail -1)
inode_total=$(echo "$inode_line" | awk '{print $2}')
inode_used=$(echo "$inode_line" | awk '{print $3}')
inode_use=$(echo "$inode_line" | awk '{print $5}')
inode_use_num=$(echo "$inode_use" | tr -d '%')
echo "  inode总数: $inode_total, 已用: $inode_used, 使用率: $inode_use"
if [ "$inode_use_num" -lt 50 ] 2>/dev/null; then
    pass "inode使用率${inode_use}，正常"
elif [ "$inode_use_num" -lt 80 ] 2>/dev/null; then
    warn "inode使用率${inode_use}，偏高"
else
    fail "inode使用率${inode_use}，可能存在小文件堆积"
fi

# ====== 3. 幽灵文件 ======
head "3. 幽灵文件检查（已删除但仍被进程占用的文件）"
# lsof只执行一次，结果复用到第9节tmpfs检查，提高效率
lsof_tmp=$(mktemp 2>/dev/null || echo "/tmp/lsof_$$.tmp")
lsof +L1 2>/dev/null | tail -n +2 > "$lsof_tmp"
deleted_count=$(wc -l < "$lsof_tmp" 2>/dev/null || echo 0)
deleted_count=$((deleted_count+0))
if [ "$deleted_count" -gt 0 ]; then
    # 用awk一次性计算总大小和rsyslog大小（浮点MB，避免bash整数除法截断）
    eval $(awk '
        BEGIN { total=0; rsys=0 }
        {
            cmd=$1; size=$7;
            if (size ~ /^0t/) size=0;
            if (size !~ /^[0-9]+$/) size=0;
            total += size;
            if (cmd == "rsyslogd") rsys += size;
        }
        END {
            printf "total_mb=%.0f rsys_mb=%.0f", total/1048576, rsys/1048576
        }
    ' < "$lsof_tmp")
    print_list=""
    while IFS= read -r line; do
        [ -z "$line" ] && continue
        cmd=$(echo "$line" | awk '{print $1}')
        pid=$(echo "$line" | awk '{print $2}')
        size=$(echo "$line" | awk '{print $7}')
        case "$size" in
            0t*) size=0 ;;
        esac
        case "$size" in
            ''|*[!0-9]*) size=0 ;;
        esac
        name=$(echo "$line" | awk '{for(i=9;i<=NF;i++) printf "%s%s", $i, (i<NF?" ":"")}')
        if [ "$size" -gt 10485760 ]; then  # 大于10MB的文件才列表显示
            size_mb=$(awk "BEGIN{printf \"%.1f\", $size/1048576}" 2>/dev/null || echo "$((size/1048576))")
            print_list="${print_list}    ${size_mb}MB  ${cmd}(PID=${pid}) -> ${name}
"
        fi
    done < "$lsof_tmp"

    echo "  幽灵文件数量: $deleted_count, 总占用: ~${total_mb}MB"
    if [ -n "$print_list" ]; then
        echo "  大于10MB的幽灵文件TOP10："
        echo "$print_list" | sort -rn -k1 | head -10
    fi

    if [ "$rsys_mb" -gt 10 ] 2>/dev/null; then
        fail "rsyslog持有${rsys_mb}MB幽灵文件！logrotate HUP失效，需restart rsyslog"
    fi
    if [ "$total_mb" -gt 500 ] 2>/dev/null; then
        fail "幽灵文件共占${total_mb}MB，需重启对应进程释放"
    elif [ "$total_mb" -gt 100 ] 2>/dev/null; then
        warn "幽灵文件共占${total_mb}MB，建议关注"
    else
        pass "幽灵文件占用${total_mb}MB，暂无风险"
    fi
else
    pass "无幽灵文件"
fi
# 注意：$lsof_tmp 暂不删除，第9节tmpfs检查还要复用

# ====== 4. 蓝鲸GSE Agent日志 ======
# 注：蓝鲸GSE是腾讯蓝鲸监控Agent，非蓝鲸环境可忽略此项
head "4. 蓝鲸GSE Agent日志"
if [ -d /var/log/gse ]; then
    gse_size=$(du -sm /var/log/gse 2>/dev/null | awk '{print $1}')
    gse_old_count=$(find /var/log/gse -name "bk-gse-agent-*.202*" -type f 2>/dev/null | wc -l)
    echo "  /var/log/gse总大小: ${gse_size}MB, 历史轮转文件数: $gse_old_count"
    if [ -f /etc/logrotate.d/gse ]; then
        pass "GSE logrotate配置存在"
        if grep -q "copytruncate" /etc/logrotate.d/gse 2>/dev/null; then
            pass "GSE logrotate包含copytruncate"
        else
            warn "GSE logrotate缺少copytruncate"
        fi
    else
        fail "GSE logrotate配置不存在！日志会无限堆积"
    fi
    if [ "$gse_old_count" -gt 30 ]; then
        fail "GSE历史文件${gse_old_count}个，严重堆积"
    elif [ "$gse_old_count" -gt 10 ]; then
        warn "GSE历史文件${gse_old_count}个，建议配置轮转"
    else
        pass "GSE历史文件数${gse_old_count}，正常"
    fi
    if [ "$gse_size" -gt 2000 ]; then
        fail "/var/log/gse ${gse_size}MB，立即清理"
    elif [ "$gse_size" -gt 500 ]; then
        warn "/var/log/gse ${gse_size}MB，偏高"
    else
        pass "/var/log/gse ${gse_size}MB，正常"
    fi
else
    pass "GSE Agent未安装"
fi

# ====== 5. rsyslog状态 ======
head "5. rsyslog系统日志状态"
if systemctl is-active rsyslog >/dev/null 2>&1; then
    pass "rsyslog服务运行中"
    rsyslog_pid=$(pidof rsyslogd)
    write_fds=$(lsof -p "$rsyslog_pid" 2>/dev/null | grep -E "[[:space:]][0-9]+w[[:space:]]" | grep -v "/dev/null")
    write_fd_count=$(echo "$write_fds" | grep -c . 2>/dev/null || echo 0)
    echo "  rsyslog PID: $rsyslog_pid, 打开的写FD数: $write_fd_count"
    if [ "$write_fd_count" -ge 3 ] 2>/dev/null; then
        pass "rsyslog写FD数${write_fd_count}，日志输出正常"
        echo "$write_fds" | awk '{printf "    -> %s\n", $NF}'
    elif [ "$write_fd_count" -ge 1 ] 2>/dev/null; then
        warn "rsyslog写FD数${write_fd_count}，部分日志文件未打开（懒加载，cron/secure/maillog有消息才打开）"
        echo "$write_fds" | awk '{printf "    -> %s\n", $NF}'
    else
        fail "rsyslog写FD数为0！进程处于哑巴状态，需restart rsyslog"
    fi

    if [ -f /var/log/messages ]; then
        msize_bytes=$(stat -c %s /var/log/messages 2>/dev/null || echo 0)
        msize_mb=$(awk "BEGIN{printf \"%.1f\", $msize_bytes/1048576}" 2>/dev/null || echo "0")
        mmtime=$(stat -c %Y /var/log/messages 2>/dev/null || echo 0)
        now=$(date +%s)
        age=$(( (now - mmtime) / 60 ))
        echo "  /var/log/messages: ${msize_mb}MB, 最后修改: ${age}分钟前"
        if [ "$age" -gt 60 ] 2>/dev/null; then
            fail "/var/log/messages超过${age}分钟未写入！"
        else
            pass "/var/log/messages最近${age}分钟内有写入"
        fi
    else
        warn "/var/log/messages文件不存在"
    fi

    # 注：ignore-audit.conf 用于过滤audit日志，避免audit消息灌爆messages（蓝鲸环境标配）
    if [ -f /etc/rsyslog.d/ignore-audit.conf ]; then
        pass "ignore-audit.conf存在（audit日志过滤）"
        if grep -q 'programname.*==.*"audit"' /etc/rsyslog.d/ignore-audit.conf 2>/dev/null; then
            pass "audit过滤使用programname匹配（正确）"
        elif grep -q 'msg.*contains.*"audit"' /etc/rsyslog.d/ignore-audit.conf 2>/dev/null; then
            warn "audit过滤只用了msg匹配，拦不住auditd来源"
        else
            warn "audit过滤配置无法识别，请检查"
        fi
    else
        warn "ignore-audit.conf不存在！audit消息可能会灌爆messages（非蓝鲸环境可忽略）"
    fi

    echo "  采样audit消息速率（5秒）..."
    audit_count=$(timeout 5 journalctl -f _TRANSPORT=audit 2>/dev/null | wc -l)
    audit_per_sec=$((audit_count / 5))
    echo "  audit消息速率: ~${audit_per_sec}条/秒（5秒采样${audit_count}条）"
    if [ "$audit_per_sec" -gt 50 ]; then
        fail "audit速率${audit_per_sec}条/秒，过高"
    elif [ "$audit_per_sec" -gt 10 ]; then
        warn "audit速率${audit_per_sec}条/秒，偏高"
    else
        pass "audit速率${audit_per_sec}条/秒，正常"
    fi

    # 检查logrotate配置
    lr_files=""
    for f in /etc/logrotate.d/syslog /etc/logrotate.d/rsyslog; do
        [ -f "$f" ] && lr_files="$lr_files $f"
    done
    lr_count=$(echo "$lr_files" | wc -w)
    if [ "$lr_count" -gt 1 ]; then
        warn "发现${lr_count}个syslog轮转配置（$lr_files），可能冲突，建议只保留一个"
    fi
    if [ -n "$lr_files" ]; then
        has_copytruncate=0; has_compress=0; uses_restart=0; uses_hup=0
        for f in $lr_files; do
            grep -q "copytruncate" "$f" 2>/dev/null && has_copytruncate=1
            grep -q "^[[:space:]]*compress" "$f" 2>/dev/null && has_compress=1
            grep -q "restart rsyslog" "$f" 2>/dev/null && uses_restart=1
            grep -qE "kill.*-HUP|kill.*-s HUP" "$f" 2>/dev/null && uses_hup=1
        done
        [ $has_copytruncate -eq 1 ] && pass "logrotate包含copytruncate" || warn "logrotate缺少copytruncate"
        [ $has_compress -eq 1 ] && pass "logrotate包含compress" || warn "logrotate缺少compress"
        if [ $uses_restart -eq 1 ]; then
            pass "postrotate使用restart（最可靠）"
        elif [ $uses_hup -eq 1 ]; then
            warn "postrotate使用HUP信号，高负载下可能失效，建议改为restart"
        fi
    else
        warn "未找到syslog logrotate配置"
    fi
else
    fail "rsyslog服务未运行！"
fi

# ====== 6. YUM缓存 ======
head "6. YUM缓存"
if [ -d /var/cache/yum ]; then
    yum_size=$(du -sm /var/cache/yum 2>/dev/null | awk '{print $1}')
    yum_size=${yum_size:-0}
    printf "  YUM缓存: %sMB\n" "$yum_size"
    yum_oldest=$(find /var/cache/yum -type f -printf '%T+ %p\n' 2>/dev/null | sort | head -1 | awk '{print $1}' | cut -c1-10)
    if [ -n "$yum_oldest" ]; then
        printf "  最早缓存: %s\n" "$yum_oldest"
    fi
    if [ "$yum_size" -gt 1000 ] 2>/dev/null; then
        fail "YUM缓存${yum_size}MB，长期未清理"
    elif [ "$yum_size" -gt 200 ] 2>/dev/null; then
        warn "YUM缓存${yum_size}MB，偏大"
    else
        pass "YUM缓存${yum_size}MB，正常"
    fi
else
    pass "/var/cache/yum不存在"
fi
grep -q "^keepcache=0" /etc/yum.conf 2>/dev/null && pass "yum.conf已配置keepcache=0" || warn "yum.conf未配置keepcache=0"

# ====== 7. 其他常见大日志 ======
# 注：以下为常见第三方软件日志检查，未安装则自动跳过
head "7. 其他大日志文件"
# oswatcher：Oracle OSWatcher系统监控工具
if [ -f /var/log/oswatcher.log ]; then
    osw_size=$(du -sm /var/log/oswatcher.log | awk '{print $1}')
    if [ "$osw_size" -gt 200 ]; then
        warn "oswatcher.log ${osw_size}MB，建议配置轮转"
    else
        pass "oswatcher.log ${osw_size}MB"
    fi
else
    pass "无oswatcher.log"
fi

# 安全狗：服务器安全防护软件
if [ -d /etc/safedog/logs ]; then
    sd_size=$(du -sm /etc/safedog/logs 2>/dev/null | awk '{print $1}')
    echo "  安全狗日志: ${sd_size}MB（根分区）"
    if [ ! -f /etc/logrotate.d/safedog ] && [ "$sd_size" -gt 50 ]; then
        warn "安全狗日志未配置logrotate，建议补充"
    else
        pass "安全狗日志${sd_size}MB"
    fi
fi

# 博睿APM：博睿数据应用性能监控
if [ -d /opt/bonree/apm/logs ]; then
    br_size=$(du -sm /opt/bonree/apm/logs 2>/dev/null | awk '{print $1}')
    echo "  博睿APM日志: ${br_size}MB（非/var分区）"
    [ "$br_size" -gt 500 ] && warn "博睿APM日志${br_size}MB，建议检查轮转"
fi

# ====== 8. /var下超过100M大文件 ======
head "8. /var下超过100M大文件TOP10"
big_count=0
big_tmp=$(mktemp 2>/dev/null || echo "/tmp/big_$$.tmp")
find /var -xdev -type f -size +100M -exec ls -lh {} \; 2>/dev/null | sort -k5 -hr | head -10 > "$big_tmp"
while IFS= read -r line; do
    [ -z "$line" ] && continue
    big_count=$((big_count+1))
    size=$(echo "$line" | awk '{print $5}')
    path=$(echo "$line" | awk '{for(i=9;i<=NF;i++) printf "%s%s", $i, (i<NF?" ":"")}')
    printf "  %-8s  %s\n" "$size" "$path"
done < "$big_tmp"
rm -f "$big_tmp"
[ "$big_count" -eq 0 ] && pass "/var下无超过100M大文件"
[ "$big_count" -gt 5 ] && warn "/var下有${big_count}个超过100M文件，请确认是否配置轮转"

# ====== 9. tmpfs幽灵文件 ======
head "9. tmpfs幽灵文件（/tmp等内存文件系统，占用物理内存）"
# 复用第3节的lsof结果，不再重复执行lsof
tmp_tmp=$(mktemp 2>/dev/null || echo "/tmp/tmp_$$.tmp")
awk '{
    dev=$6; name=""; for(i=9;i<=NF;i++) name=name (i>9?" ":"") $i;
    if (dev ~ /^0,/ || name ~ /^\/tmp\//) print $0
}' < "$lsof_tmp" > "$tmp_tmp"
tmp_count=$(wc -l < "$tmp_tmp" 2>/dev/null || echo 0)
tmp_count=$((tmp_count+0))
if [ "$tmp_count" -gt 0 ]; then
    # 用awk计算总大小，避免bash整数除法
    tmp_total_mb=$(awk '
        BEGIN { total=0 }
        {
            size=$7;
            if (size ~ /^0t/) size=0;
            if (size !~ /^[0-9]+$/) size=0;
            total += size;
        }
        END { printf "%.0f", total/1048576 }
    ' < "$tmp_tmp")
    tmp_total_mb=${tmp_total_mb:-0}
    tmp_print=""
    while IFS= read -r line; do
        [ -z "$line" ] && continue
        cmd=$(echo "$line" | awk '{print $1}')
        pid=$(echo "$line" | awk '{print $2}')
        size=$(echo "$line" | awk '{print $7}')
        case "$size" in 0t*) size=0 ;; esac
        case "$size" in ''|*[!0-9]*) size=0 ;; esac
        name=$(echo "$line" | awk '{for(i=9;i<=NF;i++) printf "%s%s", $i, (i<NF?" ":"")}')
        if [ "$size" -gt 10485760 ]; then  # 大于10MB才显示
            size_mb=$(awk "BEGIN{printf \"%.1f\", $size/1048576}" 2>/dev/null || echo "$((size/1048576))")
            tmp_print="${tmp_print}    ${size_mb}MB  ${cmd}(PID=${pid}) -> ${name}
"
        fi
    done < "$tmp_tmp"
    echo "  tmpfs幽灵文件: ${tmp_count}个, 占用: ~${tmp_total_mb}MB物理内存"
    if [ -n "$tmp_print" ]; then
        echo "  大于10MB的文件："
        echo "$tmp_print" | sort -rn -k1 | head -5
    fi
    [ "$tmp_total_mb" -gt 200 ] && warn "tmpfs幽灵占用${tmp_total_mb}MB物理内存，建议重启或截断对应进程FD"
else
    pass "/tmp下无显著幽灵文件"
fi
rm -f "$tmp_tmp"
rm -f "$lsof_tmp"  # 第3节和第9节都用完了，统一删除临时文件

# ====== 总结 ======
head "总结"
echo "  严重错误: $err_count 项"
echo "  警告:     $warn_count 项"
echo ""
if [ "$err_count" -eq 0 ] && [ "$warn_count" -eq 0 ]; then
    printf "  \033[0;32m✅ 所有检查项通过，/var健康\033[0m\n"
elif [ "$err_count" -eq 0 ]; then
    printf "  \033[0;33m⚠️  %s个警告项，建议择机处理\033[0m\n" "$warn_count"
else
    printf "  \033[0;31m🔴 %s个严重问题需要处理！\033[0m\n" "$err_count"
fi
echo ""
echo "============================================================"
