#!/bin/bash
# server-health-check.sh — Linux服务器一键健康巡检脚本 v2.2
# 兼容CentOS6/7/8、Ubuntu、Debian等所有主流发行版
# 用法：bash server-health-check.sh ，完整结果请用 sudo bash server-health-check.sh 执行

# -------------------------- 初始化 --------------------------
# 兼容sh执行，自动切bash
if [ -z "$BASH_VERSION" ]; then
    exec bash "$0" "$@"
fi
# 颜色定义（非终端自动关闭）
if [ -t 1 ]; then
    RED=$'\033[0;31m'
    GREEN=$'\033[0;32m'
    YELLOW=$'\033[1;33m'
    BLUE=$'\033[0;34m'
    NC=$'\033[0m'
else
    RED=''
    GREEN=''
    YELLOW=''
    BLUE=''
    NC=''
fi
divider="========================================================================"
CPU_CORES=$(nproc)
OS_VERSION=$(grep PRETTY_NAME /etc/os-release 2>/dev/null | cut -d'"' -f2)
KERNEL_VERSION=$(uname -r)
HOSTNAME=$(hostname)
MAIN_IP=$(ip route get 1.1.1.1 2>/dev/null | awk '{print $7; exit}')
[ -z "$MAIN_IP" ] && MAIN_IP=$(hostname -I 2>/dev/null | awk '{print $1}')
UPTIME=$(uptime -p 2>/dev/null || uptime | awk -F'up ' '{print $2}' | awk -F',' '{print $1","$2}')
IS_ROOT=0
[ "$(id -u)" -eq 0 ] && IS_ROOT=1

# 端口服务映射（父shell定义，避免子shell兼容问题）
declare -A PORT_MAP=(
    [22]="SSH远程登录"
    [80]="HTTP Web服务"
    [443]="HTTPS Web服务"
    [3306]="MySQL数据库"
    [5432]="PostgreSQL数据库"
    [6379]="Redis缓存"
    [8080]="Java/HTTP代理服务"
    [9200]="Elasticsearch"
    [27017]="MongoDB数据库"
    [2375]="Docker服务"
    [6443]="Kubernetes API"
    [12000]="NLP模型API服务"
    [12100]="业务服务端口"
    [28000]="自定义业务服务"
    [30000]="Flask/Python服务"
)

# -------------------------- 输出头部 --------------------------
[ -t 1 ] && clear  # 仅交互式终端清屏，避免管道/重定向时输出乱码
printf "%s\n" "${GREEN}$divider"
printf "               🖥️  服务器一键巡检报告 - %s\n" "$(date '+%Y-%m-%d %H:%M:%S')"
printf "%s\n\n" "$divider${NC}"
[ $IS_ROOT -eq 0 ] && printf "%s\n\n" "${YELLOW}⚠️  当前为普通用户，部分信息（端口进程、Docker等）需sudo查看完整结果${NC}"

# ========================== 1. 系统基础信息 ==========================
printf "%s\n" "${GREEN}▌1. 系统基础信息${NC}"
printf "主机名:   %s\n" "$HOSTNAME"
printf "主IP地址: %s\n" "$MAIN_IP"
printf "操作系统: %s\n" "$OS_VERSION"
printf "内核版本: %s\n" "$KERNEL_VERSION"
printf "运行时长: %s\n" "$UPTIME"
[ $IS_ROOT -eq 0 ] && printf "当前用户: 普通用户(%s)，部分信息需sudo查看完整结果\n" "$(whoami)"

# ========================== 2. CPU配置 ==========================
printf "\n%s\n" "${GREEN}▌2. CPU配置${NC}"
CPU_MODEL=$(lscpu 2>/dev/null | grep "Model name" | cut -d: -f2 | xargs)
CPU_MHZ=$(lscpu 2>/dev/null | grep "CPU MHz" | cut -d: -f2 | xargs | cut -d. -f1)
printf "逻辑核数: %s vCPU\n" "$CPU_CORES"
printf "CPU型号:  %s\n" "$CPU_MODEL"
[ -n "$CPU_MHZ" ] && printf "主频:     %sMHz\n" "$CPU_MHZ"
VIRT=$(systemd-detect-virt 2>/dev/null || lscpu 2>/dev/null | grep "Hypervisor vendor" | cut -d: -f2 | xargs)
if [ -n "$VIRT" ] && [ "$VIRT" != "none" ]; then
    case $VIRT in
        kvm) VIRT_NAME="KVM虚拟机" ;;
        vmware) VIRT_NAME="VMware虚拟机" ;;
        docker) VIRT_NAME="Docker容器" ;;
        *) VIRT_NAME="虚拟机(${VIRT})" ;;
    esac
    printf "环境:     %s\n" "$VIRT_NAME"
else
    printf "环境:     物理机\n"
fi

# ========================== 3. 内存使用 ==========================
printf "\n%s\n" "${GREEN}▌3. 内存使用${NC}"
MEM_TOTAL=$(free -h | awk '/Mem:/{print $2}')
MEM_USED=$(free -h | awk '/Mem:/{print $3}')
MEM_AVAILABLE=$(free -h | awk '/Mem:/{print $7}')
MEM_USAGE_PERCENT=$(free | awk '/Mem:/{printf "%.1f%%", $3/$2*100}')
SWAP_TOTAL=$(free -h | awk '/Swap:/{print $2}')
SWAP_USED=$(free -h | awk '/Swap:/{print $3}')
SWAP_PERCENT=$(free | awk '/Swap:/{if($2>0) printf "%.1f%%", $3/$2*100; else print "0%"}')
printf "总内存:   %s  已用: %s  可用: %s  使用率: %s\n" "$MEM_TOTAL" "$MEM_USED" "$MEM_AVAILABLE" "$MEM_USAGE_PERCENT"
printf "Swap:     %s  已用: %s  使用率: %s\n" "$SWAP_TOTAL" "$SWAP_USED" "$SWAP_PERCENT"
# 修复：先去掉%符号，再取整数部分，避免"0%"无小数点导致解析错误
SWAP_PERCENT_CLEAN=${SWAP_PERCENT%\%}
SWAP_PERCENT_INT=${SWAP_PERCENT_CLEAN%%.*}
[ -z "$SWAP_PERCENT_INT" ] && SWAP_PERCENT_INT=0
if [ "$SWAP_PERCENT_INT" -gt 70 ]; then
    printf "%s\n" "${YELLOW}⚠️  提示: Swap使用率超70%，长期运行服务器属于正常现象（历史换出页未回收），新部署服务需排查内存泄漏${NC}"
elif [ "$SWAP_PERCENT_INT" -gt 50 ]; then
    printf "%s\n" "${YELLOW}⚠️  提示: Swap使用率超50%，可关注历史内存使用情况${NC}"
fi

# ========================== 4. 平均负载 ==========================
printf "\n%s\n" "${GREEN}▌4. 系统平均负载${NC}"
LOAD1=$(uptime | awk -F'load average:' '{print $2}' | cut -d, -f1 | xargs)
LOAD5=$(uptime | awk -F'load average:' '{print $2}' | cut -d, -f2 | xargs)
LOAD15=$(uptime | awk -F'load average:' '{print $2}' | cut -d, -f3 | xargs)
printf "1分钟/5分钟/15分钟负载: %s / %s / %s (总核数: %s)\n" "$LOAD1" "$LOAD5" "$LOAD15" "$CPU_CORES"
LOAD1_INT=$(echo $LOAD1 | cut -d. -f1)
if [ "$LOAD1_INT" -gt "$CPU_CORES" ]; then
    printf "%s\n" "${RED}❌ 警告: 当前1分钟负载超过CPU总核数，系统繁忙${NC}"
elif [ "$LOAD1_INT" -gt "$((CPU_CORES * 7 / 10))" ]; then
    printf "%s\n" "${YELLOW}⚠️  注意: 当前负载超过CPU核数70%，资源利用率较高${NC}"
else
    printf "%s\n" "✅ 负载正常: 系统资源充足"
fi

# ========================== 5. 磁盘使用 ==========================
printf "\n%s\n" "${GREEN}▌5. 磁盘容量与剩余${NC}"
printf "%-28s %-6s %-6s %-6s %-6s %-s\n" "文件系统" "类型" "总大小" "已用" "可用" "挂载点"
printf "%s\n" "------------------------------------------------------------------------"
df -hT -x tmpfs -x devtmpfs -x overlay 2>/dev/null | tail -n+2 | while read fs type size used avail pct mount; do
    pct_num=${pct%\%}
    if [ "$pct_num" -ge 90 ]; then
        printf "${RED}❌ %-28s %-6s %-6s %-6s %-6s %-s 使用率: %s${NC}\n" "$fs" "$type" "$size" "$used" "$avail" "$mount" "$pct"
    elif [ "$pct_num" -ge 80 ]; then
        printf "${YELLOW}⚠️  %-28s %-6s %-6s %-6s %-6s %-s 使用率: %s${NC}\n" "$fs" "$type" "$size" "$used" "$avail" "$mount" "$pct"
    else
        printf "✅ %-28s %-6s %-6s %-6s %-6s %-s 使用率: %s\n" "$fs" "$type" "$size" "$used" "$avail" "$mount" "$pct"
    fi
done

# ========================== 6. 对外监听端口 ==========================
printf "\n%s\n" "${GREEN}▌6. 对外监听端口（非本地回环）${NC}"
# 提取端口：兼容带%网卡名的IP、IPv4/IPv6，去重，过滤空值（用awk一次处理，兼容无grep -P的系统）
PORT_LIST=$(ss -tln 2>/dev/null | grep -v "127.0.0.1" | grep -v "::1" | tail -n+2 | awk '{
    split($4, a, ":"); port=a[length(a)];
    if (port ~ /^[0-9]+$/) print port
}' | sort -n | uniq)
PORT_COUNT=$(echo "$PORT_LIST" | grep -cE '^[0-9]+$' 2>/dev/null || echo 0)
# 循环处理每个端口（在父shell执行，避免关联数组兼容问题）
for port in $PORT_LIST; do
    port_desc=${PORT_MAP[$port]}
    [ -n "$port_desc" ] && port_desc=" ($port_desc)"
    # 检查能不能看到进程（用sed替代grep -oP，兼容所有系统）
    proc_line=$(ss -tlnp 2>/dev/null | grep ":$port " | grep -v "127.0.0.1" | head -1)
    proc_name=$(echo "$proc_line" | sed -n 's/.*users:(("\([^"]*\)".*/\1/p' 2>/dev/null)
    if [ -z "$proc_name" ] && [ $IS_ROOT -eq 0 ]; then
        printf "  端口: %-5s%s  ${YELLOW}需sudo查看进程名${NC}\n" "$port" "$port_desc"
    elif [ -n "$proc_name" ]; then
        printf "  端口: %-5s%s  进程: %s\n" "$port" "$port_desc" "$proc_name"
    else
        printf "  端口: %-5s%s\n" "$port" "$port_desc"
    fi
done | head -30
[ "$PORT_COUNT" -gt 30 ] && printf "  ... 共监听 %s 个端口，仅显示前30个\n" "$PORT_COUNT"

# ========================== 7. 核心进程TOP10 ==========================
printf "\n%s\n" "${GREEN}▌7. 核心进程TOP10（按CPU占用排序）${NC}"
printf "%-7s %-10s %-6s %-6s %-s\n" "PID" "用户" "CPU%" "内存%" "进程命令"
printf "%s\n" "------------------------------------------------------------------------"
ps -eo pid,user,%cpu,%mem,cmd --no-header --sort=-%cpu 2>/dev/null | head -10 | while read pid user cpu mem cmd; do
    short_cmd=$(echo "$cmd" | cut -c1-90)
    [ ${#cmd} -gt 90 ] && short_cmd="${short_cmd}..."
    printf "%-7s %-10s %-6s %-6s %-s\n" "$pid" "$user" "$cpu" "$mem" "$short_cmd"
done

# ========================== 8. 容器环境检查 ==========================
printf "\n%s\n" "${GREEN}▌8. 容器/虚拟化环境检查${NC}"
DOCKER_RUN=0
if command -v docker &>/dev/null; then
    if docker ps &>/dev/null; then
        DOCKER_RUN=1
    elif sudo -n docker ps &>/dev/null 2>&1; then
        DOCKER_RUN=2
    fi
    if [ $DOCKER_RUN -eq 1 ] || [ $DOCKER_RUN -eq 2 ]; then
        [ $DOCKER_RUN -eq 2 ] && printf "%s\n" "ℹ️  Docker运行中（需sudo权限查看完整列表）"
        # 修复：正确分组，docker ps -q 输出也要经过 wc -l 统计
        if [ $DOCKER_RUN -eq 1 ]; then
            DOCKER_COUNT=$(docker ps -q 2>/dev/null | wc -l)
        else
            DOCKER_COUNT=$(sudo -n docker ps -q 2>/dev/null | wc -l)
        fi
        printf "✅ Docker已运行: 共 %s 个运行中容器\n" "$DOCKER_COUNT"
        # 修复：同样的||优先级问题，用if-else明确分支
        if [ $DOCKER_RUN -eq 1 ]; then
            docker ps --format "table {{.Names}}\t{{.Image}}\t{{.Ports}}" 2>/dev/null | head -6
        else
            sudo -n docker ps --format "table {{.Names}}\t{{.Image}}\t{{.Ports}}" 2>/dev/null | head -6
        fi
        [ "$DOCKER_COUNT" -gt 5 ] && printf "  ... 仅显示前5个容器，执行 docker ps 查看全部\n"
    else
        printf "%s\n" "⚠️  Docker已安装但未运行/当前用户无权限查看"
    fi
else
    printf "%s\n" "ℹ️  未安装Docker"
fi
# K8s检查
if command -v crictl &>/dev/null; then
    if crictl ps &>/dev/null || sudo -n crictl ps &>/dev/null 2>&1; then
        K8S_COUNT=$( (crictl ps -q 2>/dev/null || sudo -n crictl ps -q 2>/dev/null) | wc -l)
        [ "$K8S_COUNT" -gt 0 ] && printf "✅ Kubernetes节点: 共 %s 个运行中容器\n" "$K8S_COUNT"
    fi
fi
# KVM检查
if command -v virsh &>/dev/null; then
    VM_COUNT=$(virsh list --state-running 2>/dev/null | grep -c running)
    [ "$VM_COUNT" -gt 0 ] && printf "✅ KVM虚拟化宿主机: 运行中虚拟机 %s 台\n" "$VM_COUNT"
fi

# ========================== 9. 业务目录扫描 ==========================
printf "\n%s\n" "${GREEN}▌9. 业务部署目录扫描${NC}"
for check_dir in /data /opt /home /usr/local /www /app /workspace; do
    if [ -d "$check_dir" ]; then
        dir_content=$(ls -lh "$check_dir" 2>/dev/null | grep -v "total" | head -10)
        if [ -n "$dir_content" ]; then
            printf "%s\n" "${BLUE}--- $check_dir 目录 ---${NC}"
            printf "%s\n\n" "$dir_content"
        fi
    fi
done

# ========================== 10. 运行服务自动识别（修复版：用comm进程名，100%避免误判）==========================
printf "\n%s\n" "${GREEN}▌10. 自动识别运行中的核心服务${NC}"
SERVICES=()
# 只匹配进程名（comm字段，不带路径/参数），从根源避免误判
ps -eo comm --no-header 2>/dev/null | grep -qE "^mysqld$" && SERVICES+=("MySQL数据库服务")
ps -eo comm --no-header 2>/dev/null | grep -qE "^postgres$" && SERVICES+=("PostgreSQL数据库服务")
ps -eo comm --no-header 2>/dev/null | grep -qE "^redis-server$" && SERVICES+=("Redis缓存服务")
ps -eo comm --no-header 2>/dev/null | grep -qE "^java$" && ps -eo cmd --no-header 2>/dev/null | grep -q "org.elasticsearch.bootstrap.Elasticsearch" && SERVICES+=("Elasticsearch搜索引擎")
ps -eo comm --no-header 2>/dev/null | grep -qE "^nginx$|^httpd$|^apache2$" && SERVICES+=("Nginx/Apache Web服务")
ps -eo comm --no-header 2>/dev/null | grep -qE "^java$" && ps -eo cmd --no-header 2>/dev/null | grep -qE "org.apache.catalina.startup.Bootstrap|spring-boot| -jar " && SERVICES+=("Java应用服务(Tomcat/SpringBoot)")
ps -eo comm --no-header 2>/dev/null | grep -qE "^python$|^python3$|^gunicorn$|^uwsgi$" && ps -eo cmd --no-header 2>/dev/null | grep -qE "flask|django|fastapi" && SERVICES+=("Python Web/API服务(Flask/Django/FastAPI)")
ps -eo comm --no-header 2>/dev/null | grep -qE "^node$|^pm2$" && SERVICES+=("Node.js应用服务")
ps -eo comm --no-header 2>/dev/null | grep -qE "^mongod$" && SERVICES+=("MongoDB数据库服务")
ps -eo comm --no-header 2>/dev/null | grep -qE "^kubelet$|^kube-proxy$" && SERVICES+=("Kubernetes集群节点")
ps -eo comm --no-header 2>/dev/null | grep -qE "^zabbix_agentd$|^node_exporter$|^bkmonitorbeat$|^gse_agent$|^telegraf$" && SERVICES+=("运维监控Agent(已纳入监控平台)")

if [ ${#SERVICES[@]} -gt 0 ]; then
    printf "%s\n" "✅ 识别到以下核心服务:"
    for svc in "${SERVICES[@]}"; do
        printf "  • %s\n" "$svc"
    done
else
    printf "%s\n" "ℹ️  未识别到常见标准服务，业务为自定义部署，请查看上方进程列表"
fi

printf "\n%s\n" "${GREEN}$divider"
printf "                          ✅ 检查完成\n"
printf "%s\n" "$divider${NC}"
printf "%s\n" "💡 提示: 端口进程、Docker容器等信息显示不全时，使用 sudo 重新执行脚本获取完整结果"