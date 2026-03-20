#!/bin/bash
# 系统状态快照工具 - 轻量级系统监控脚本
# 兼容Linux/macOS

# 默认输出目录（桌面）
DEFAULT_OUTPUT_DIR="$HOME/Desktop"

# 颜色定义
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m' # No Color

# 显示帮助信息
show_help() {
    echo "用法: $0 [选项]"
    echo "选项:"
    echo "  -h, --help          显示帮助信息"
    echo "  -o, --output 目录   指定输出目录（默认: 桌面）"
    echo ""
    echo "功能说明:"
    echo "  采集系统状态信息并生成快照报告，包括:"
    echo "  - 基础系统信息（CPU、内存、磁盘、运行时间）"
    echo "  - CPU占用率最高的5个进程"
    echo "  - 系统健康状态评估"
}

# 检测操作系统类型
detect_os() {
    # 首先尝试使用uname检测
    if command -v uname >/dev/null 2>&1; then
        case "$(uname -s)" in
            Darwin*) echo "macOS" ;;
            Linux*) echo "Linux" ;;
            MINGW*|MSYS*|CYGWIN*) echo "Windows" ;;
            *) 
                # 检查是否为Windows环境
                if command -v cmd.exe >/dev/null 2>&1 || command -v powershell.exe >/dev/null 2>&1; then
                    echo "Windows"
                else
                    echo "Unknown"
                fi
                ;;
        esac
    else
        # 如果uname不可用，检查是否为Windows环境
        if command -v cmd.exe >/dev/null 2>&1 || command -v powershell.exe >/dev/null 2>&1; then
            echo "Windows"
        else
            echo "Unknown"
        fi
    fi
}

# 获取CPU使用率
get_cpu_usage() {
    local os_type=$(detect_os)
    if [ "$os_type" = "Linux" ]; then
        # Linux: 使用top命令获取CPU使用率
        top -bn2 -d0.1 2>/dev/null | grep "Cpu(s)" | tail -n1 | awk '{print 100 - $8}' | cut -d. -f1
    elif [ "$os_type" = "macOS" ]; then
        # macOS: 使用top命令获取CPU使用率
        top -l2 -n0 -s0 2>/dev/null | grep "CPU usage" | tail -n1 | awk '{print $3+$5}' | cut -d. -f1
    elif [ "$os_type" = "Windows" ]; then
        # Windows (Git Bash): 使用WMIC获取CPU使用率
        echo "0"  # 简化处理，Windows下可能需要其他方式
    else
        echo "0"
    fi
}

# 获取内存使用情况
get_memory_info() {
    local os_type=$(detect_os)
    if [ "$os_type" = "Linux" ]; then
        # Linux: 使用free命令
        free -m 2>/dev/null | awk 'NR==2 {printf "%.0f %.0f %.1f", $2, $3, $3*100/$2}'
    elif [ "$os_type" = "macOS" ]; then
        # macOS: 使用vm_stat和sysctl
        local total=$(sysctl -n hw.memsize 2>/dev/null | awk '{print $1/1024/1024}')
        local used=$(vm_stat 2>/dev/null | grep "Pages active" | awk '{print $3*4096/1024/1024}')
        local usage=$(echo "$used $total" | awk '{printf "%.1f", $1*100/$2}')
        echo "$total $used $usage" | awk '{printf "%.0f %.0f %.1f", $1, $2, $3}'
    elif [ "$os_type" = "Windows" ]; then
        # Windows (Git Bash): 简化处理
        echo "0 0 0"
    else
        echo "0 0 0"
    fi
}

# 获取磁盘使用情况（根分区）
get_disk_info() {
    local os_type=$(detect_os)
    if [ "$os_type" = "Linux" ] || [ "$os_type" = "macOS" ]; then
        df -h / 2>/dev/null | awk 'NR==2 {print $2, $3, $5}' | sed 's/%//'
    elif [ "$os_type" = "Windows" ]; then
        # Windows (Git Bash): 获取C盘使用情况
        df -h /c 2>/dev/null | awk 'NR==2 {print $2, $3, $5}' | sed 's/%//'
    else
        echo "0 0 0"
    fi
}

# 获取系统运行时间
get_uptime() {
    local os_type=$(detect_os)
    if [ "$os_type" = "Linux" ]; then
        uptime -p 2>/dev/null | sed 's/up //' || uptime | awk -F, '{print $1}' | sed 's/.*up //'
    elif [ "$os_type" = "macOS" ]; then
        uptime | awk -F, '{print $1}' | sed 's/.*up //'
    elif [ "$os_type" = "Windows" ]; then
        # Windows (Git Bash): 使用WMIC获取系统启动时间
        echo "未知"  # 简化处理
    else
        echo "未知"
    fi
}

# 检测网络连通性
check_network() {
    local os_type=$(detect_os)
    local ping_targets=("8.8.8.8" "114.114.114.114")
    local connected=false
    local latency="N/A"
    
    for target in "${ping_targets[@]}"; do
        if [ "$os_type" = "Linux" ] || [ "$os_type" = "macOS" ]; then
            # Linux/macOS: ping一次，超时2秒
            ping_result=$(ping -c 1 -W 2 "$target" 2>/dev/null)
            if [ $? -eq 0 ]; then
                connected=true
                # 提取延迟时间（支持英文格式: time=75ms）
                latency=$(echo "$ping_result" | grep -oE 'time=[0-9.]+' | cut -d= -f2 | awk '{printf "%.0f", $1}')
                break
            fi
        elif [ "$os_type" = "Windows" ]; then
            # Windows: ping一次，超时2秒
            ping_result=$(ping -n 1 -w 2000 "$target" 2>/dev/null)
            if [ $? -eq 0 ]; then
                connected=true
                # 提取延迟时间（支持中英文格式: time=75ms 或 时间=75ms 或 时间<1ms）
                # 先检查是否有<1ms的情况
                if echo "$ping_result" | grep -qi '<1ms\|时间<1'; then
                    latency="1"
                else
                    # 提取=数字ms格式，使用简单的awk提取
                    latency=$(echo "$ping_result" | awk -F'[=<]' '/ms/ {print $2}' | grep -oE '[0-9]+' | head -1)
                fi
                break
            fi
        fi
    done
    
    # 确保latency是有效的数字
    if ! echo "$latency" | grep -qE '^[0-9]+$'; then
        latency="N/A"
    fi
    
    echo "$connected|$latency"
}

# 获取内网IP地址
get_internal_ip() {
    local os_type=$(detect_os)
    local ip="N/A"
    
    if [ "$os_type" = "Linux" ]; then
        # Linux: 使用ip命令获取
        ip=$(ip route get 1 2>/dev/null | grep -oP 'src \K\S+' | head -1)
        if [ -z "$ip" ] || [ "$ip" = "127.0.0.1" ]; then
            ip=$(hostname -I 2>/dev/null | awk '{print $1}')
        fi
    elif [ "$os_type" = "macOS" ]; then
        # macOS: 使用ifconfig获取
        ip=$(ifconfig 2>/dev/null | grep -E 'inet ' | grep -v '127.0.0.1' | awk '{print $2}' | head -1)
    elif [ "$os_type" = "Windows" ]; then
        # Windows: 使用简单直接的方式获取IP
        # 先获取所有IPv4地址，然后过滤
        ip=$(ipconfig 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | grep -vE '^127\.|^255\.' | head -1)
    fi
    
    # 如果获取失败，尝试使用hostname命令
    if [ -z "$ip" ] || [ "$ip" = "127.0.0.1" ]; then
        ip=$(hostname -i 2>/dev/null | awk '{print $1}' 2>/dev/null || hostname -I 2>/dev/null | awk '{print $1}' 2>/dev/null)
    fi
    
    # 清理输出中的空白字符和Windows换行符
    ip=$(echo "$ip" | tr -d '\r\n ' | head -1)
    
    # 确保返回有效的IP格式
    if echo "$ip" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$'; then
        echo "$ip"
    else
        echo "N/A"
    fi
}

# 获取TOP进程
get_top_processes() {
    local os_type=$(detect_os)
    local result=""
    
    if [ "$os_type" = "Linux" ]; then
        # Linux: 获取CPU最高的5个进程
        result=$(ps -eo pid,comm,%cpu,%mem --sort=-%cpu 2>/dev/null | awk 'NR>1 && NR<=6 {printf "%-8s %-20s %-8s %-8s\n", $1, $2, $3, $4}')
    elif [ "$os_type" = "macOS" ]; then
        # macOS: 获取CPU最高的5个进程
        result=$(ps -eo pid,comm,%cpu,%mem 2>/dev/null | sort -k3 -r | awk 'NR>1 && NR<=6 {printf "%-8s %-20s %-8s %-8s\n", $1, $2, $3, $4}')
    elif [ "$os_type" = "Windows" ]; then
        # Windows (Git Bash): 获取进程信息
        result=$(ps -eo pid,comm,%cpu,%mem 2>/dev/null | sort -k3 -r | awk 'NR>1 && NR<=6 {printf "%-8s %-20s %-8s %-8s\n", $1, $2, $3, $4}')
    fi
    
    # 检查结果是否为空或只包含空白字符
    if [ -z "$result" ] || [ -z "$(echo "$result" | tr -d '[:space:]')" ]; then
        echo "无法获取进程信息"
    else
        echo "$result"
    fi
}

# 默认服务列表
DEFAULT_SERVICES=("ssh" "docker" "nginx" "cron" "systemd")

# 检查单个服务状态
check_service() {
    local service=$1
    local os_type=$(detect_os)
    local status="stopped"
    
    if [ "$os_type" = "Linux" ]; then
        # Linux: 使用systemctl或service命令
        if command -v systemctl >/dev/null 2>&1; then
            systemctl is-active --quiet "$service" 2>/dev/null && status="running"
        elif command -v service >/dev/null 2>&1; then
            service "$service" status 2>/dev/null | grep -qE 'running|active|start' && status="running"
        else
            # 尝试检查进程是否存在
            pgrep -x "$service" >/dev/null 2>&1 && status="running"
        fi
    elif [ "$os_type" = "macOS" ]; then
        # macOS: 使用launchctl或检查进程
        launchctl list | grep -q "$service" 2>/dev/null && status="running"
        pgrep -x "$service" >/dev/null 2>&1 && status="running"
    elif [ "$os_type" = "Windows" ]; then
        # Windows: 使用sc命令或tasklist
        sc query "$service" 2>/dev/null | grep -q "STOPPED" || status="running"
        tasklist | grep -qi "$service" 2>/dev/null && status="running"
    fi
    
    echo "$status"
}

# 获取要检查的服务列表
get_services() {
    local services=()
    
    # 首先检查配置文件
    if [ -f "$HOME/.sys_snapshot_services" ]; then
        mapfile -t services < "$HOME/.sys_snapshot_services"
    elif [ -f "/etc/sys_snapshot_services" ]; then
        mapfile -t services < "/etc/sys_snapshot_services"
    else
        services=("${DEFAULT_SERVICES[@]}")
    fi
    
    # 过滤空行和注释
    local filtered=()
    for s in "${services[@]}"; do
        if [[ ! "$s" =~ ^# ]] && [[ ! -z "$s" ]]; then
            filtered+=("$s")
        fi
    done
    
    # 如果过滤后为空，使用默认列表
    if [ ${#filtered[@]} -eq 0 ]; then
        filtered=("${DEFAULT_SERVICES[@]}")
    fi
    
    echo "${filtered[@]}"
}

# 检查最近10分钟的日志错误
check_log_errors() {
    local os_type=$(detect_os)
    local error_count=0
    local warning_count=0
    local log_file=""
    
    # 确定日志文件位置
    if [ "$os_type" = "Linux" ]; then
        log_file="/var/log/syslog"
        [ -f "/var/log/messages" ] && log_file="/var/log/messages"
    elif [ "$os_type" = "macOS" ]; then
        log_file="/var/log/system.log"
    elif [ "$os_type" = "Windows" ]; then
        # Windows: 使用PowerShell获取事件日志
        log_file="Windows Event Log"
    fi
    
    if [ "$os_type" = "Linux" ] || [ "$os_type" = "macOS" ]; then
        # 检查日志文件是否存在并可读
        if [ -f "$log_file" ] && [ -r "$log_file" ]; then
            # 获取10分钟前的时间戳（Unix时间）
            local ten_min_ago=$(date -d "-10 minutes" +"%s" 2>/dev/null || date -v-10M +"%s" 2>/dev/null)
            
            if [ -n "$ten_min_ago" ]; then
                # 使用gawk解析日志时间并统计错误/警告
                error_count=$(gawk -v cutoff="$ten_min_ago" '
                BEGIN {
                    # 定义月份缩写到数字的映射
                    months["Jan"] = "01"; months["Feb"] = "02"; months["Mar"] = "03";
                    months["Apr"] = "04"; months["May"] = "05"; months["Jun"] = "06";
                    months["Jul"] = "07"; months["Aug"] = "08"; months["Sep"] = "09";
                    months["Oct"] = "10"; months["Nov"] = "11"; months["Dec"] = "12";
                }
                {
                    # 解析syslog格式: "Jan  1 12:00:00"
                    month = $1;
                    day = $2;
                    time = $3;
                    
                    # 转换为YYYY-MM-DD HH:MM:SS格式
                    gsub(/:/, " ", time);
                    split(time, t, " ");
                    
                    # 使用当前年份（简化处理）
                    year = strftime("%Y");
                    
                    # 构建日期时间字符串
                    datetime = sprintf("%s %s %s %s %s %s", year, months[month], day, t[1], t[2], t[3]);
                    
                    # 转换为Unix时间戳
                    cmd = "date -d \"" datetime "\" +%s 2>/dev/null";
                    cmd | getline timestamp;
                    close(cmd);
                    
                    # 检查是否在最近10分钟内并且包含ERROR/WARNING
                    if (timestamp >= cutoff && $0 ~ /ERROR|error|Error|WARNING|warning|Warning/) {
                        if ($0 ~ /ERROR|error|Error/) {
                            error_count++;
                        } else {
                            warning_count++;
                        }
                    }
                }
                END {
                    print error_count;
                }' "$log_file" 2>/dev/null || echo "0")
            else
                # 如果无法获取时间戳，使用简单的grep统计
                error_count=$(grep -c -i "error" "$log_file" 2>/dev/null | head -20 || echo "0")
            fi
        fi
    elif [ "$os_type" = "Windows" ]; then
        # Windows: 使用PowerShell检查最近10分钟的错误事件
        error_count=$(powershell.exe -Command "(Get-WinEvent -LogName System -ErrorAction SilentlyContinue | Where-Object { \$_.LevelDisplayName -eq 'Error' -and \$_.TimeCreated -gt (Get-Date).AddMinutes(-10) }).Count" 2>/dev/null || echo "0")
    fi
    
    # 确保返回数字
    echo "${error_count:-0}|${warning_count:-0}|${log_file:-N/A}"
}

# 评估健康状态
evaluate_health() {
    local cpu_usage=$1
    local mem_usage=$2
    local disk_usage=$3

    # 转换为整数以便比较（移除非数字字符）
    cpu_int=$(echo "$cpu_usage" | sed 's/[^0-9.]//g' | cut -d. -f1)
    mem_int=$(echo "$mem_usage" | sed 's/[^0-9.]//g' | cut -d. -f1)
    disk_int=$(echo "$disk_usage" | sed 's/[^0-9.]//g' | cut -d. -f1)

    # 确保值在合理范围内
    cpu_int=$((cpu_int > 100 ? 100 : cpu_int < 0 ? 0 : cpu_int))
    mem_int=$((mem_int > 100 ? 100 : mem_int < 0 ? 0 : mem_int))
    disk_int=$((disk_int > 100 ? 100 : disk_int < 0 ? 0 : disk_int))

    # 初始化状态
    local status="正常"
    local icon="✅"
    local color_code="GREEN"
    local color=$GREEN
    local advice="系统运行正常"

    # 检查是否有指标超过85%
    if [ $cpu_int -gt 85 ] || [ $mem_int -gt 85 ] || [ $disk_int -gt 85 ]; then
        status="危险"
        icon="🔴"
        color_code="RED"
        color=$RED
        advice="系统资源严重不足，请立即处理"
    # 检查是否有指标在70%-85%之间
    elif [ $cpu_int -ge 70 ] || [ $mem_int -ge 70 ] || [ $disk_int -ge 70 ]; then
        status="警告"
        icon="⚠️"
        color_code="YELLOW"
        color=$YELLOW
        # 确定具体哪个资源有问题
        if [ $cpu_int -ge 70 ]; then
            advice="CPU使用较高，建议关闭不必要的程序"
        elif [ $mem_int -ge 70 ]; then
            advice="内存使用较高，建议清理内存"
        else
            advice="磁盘空间不足，建议清理文件"
        fi
    fi

    echo "$status|$icon|$color_code|$advice"
}

# 主函数
main() {
    # 解析命令行参数
    local output_dir="$DEFAULT_OUTPUT_DIR"

    while [[ $# -gt 0 ]]; do
        case $1 in
            -h|--help)
                show_help
                exit 0
                ;;
            -o|--output)
                output_dir="$2"
                shift # 移除参数名
                shift # 移除参数值
                ;;
            *)
                echo "未知参数: $1"
                show_help
                exit 1
                ;;
        esac
    done

    # 创建输出目录（如果不存在）
    mkdir -p "$output_dir" 2>/dev/null

    # 采集系统信息
    local timestamp=$(date "+%Y-%m-%d %H:%M:%S")
    local computer_name=$(hostname 2>/dev/null || echo "未知主机")
    local cpu_usage=$(get_cpu_usage)
    local mem_info=($(get_memory_info))
    local mem_total=${mem_info[0]:-0}
    local mem_used=${mem_info[1]:-0}
    local mem_usage=${mem_info[2]:-0}
    local disk_info=($(get_disk_info))
    local disk_total=${disk_info[0]:-0}
    local disk_used=${disk_info[1]:-0}
    local disk_usage=${disk_info[2]:-0}
    local uptime=$(get_uptime)
    local top_processes=$(get_top_processes)
    local health_info=($(evaluate_health $cpu_usage $mem_usage $disk_usage))
    
    # 解析健康状态信息
    local health_status=$(echo "${health_info[0]}" | cut -d'|' -f1)
    local health_icon=$(echo "${health_info[0]}" | cut -d'|' -f2)
    local health_color_code=$(echo "${health_info[0]}" | cut -d'|' -f3)
    local health_advice=$(echo "${health_info[0]}" | cut -d'|' -f4)
    
    # 根据颜色代码设置实际颜色值
    local health_color=""
    case "$health_color_code" in
        "GREEN") health_color=$GREEN ;;
        "YELLOW") health_color=$YELLOW ;;
        "RED") health_color=$RED ;;
        *) health_color=$NC ;;
    esac
    
    # 采集网络信息
    local network_info=($(check_network))
    local network_connected=$(echo "${network_info[0]}" | cut -d'|' -f1)
    local network_latency=$(echo "${network_info[0]}" | cut -d'|' -f2)
    local internal_ip=$(get_internal_ip)
    
    # 格式化网络状态显示
    local network_status=""
    if [ "$network_connected" = "true" ]; then
        # 处理延迟显示（只有有效数字时才显示ms）
        local latency_display=""
        if echo "$network_latency" | grep -qE '^[0-9]+$'; then
            latency_display=" 延迟 ${network_latency}ms"
        fi
        network_status="已连接 ($internal_ip)${latency_display} ✅"
    else
        network_status="未连接 ⚠️"
    fi
    
    # 采集服务状态信息
    local services=($(get_services))
    local service_status_block="【服务状态】\n"
    
    for service in "${services[@]}"; do
        local status=$(check_service "$service")
        if [ "$status" = "running" ]; then
            service_status_block+=$(printf "%-8s: 运行中 ✅\n" "$service")
        else
            service_status_block+=$(printf "%-8s: 已停止 ⚠️\n" "$service")
        fi
    done
    
    # 采集日志信息
    local log_info=($(check_log_errors))
    local log_error_count=$(echo "${log_info[0]}" | cut -d'|' -f1)
    local log_warning_count=$(echo "${log_info[0]}" | cut -d'|' -f2)
    local log_file=$(echo "${log_info[0]}" | cut -d'|' -f3)
    local total_issues=$((log_error_count + log_warning_count))
    
    # 格式化日志提醒
    local log_reminder=""
    if [ $total_issues -gt 0 ]; then
        log_reminder="【日志提醒】最近10分钟发现 ${total_issues} 条异常日志 (查看详情: ${log_file})"
    else
        log_reminder="【日志提醒】最近10分钟无新错误 ✅"
    fi

    # 生成文件名
    local file_timestamp=$(date "+%Y%m%d_%H%M%S")
    local safe_computer_name=$(echo "$computer_name" | sed 's/[^a-zA-Z0-9_-]/_/g')
    local filename="状态快照_${safe_computer_name}_${file_timestamp}.txt"
    local filepath="$output_dir/$filename"

    # 生成报告内容
    local report="
================================================================================
                         系统状态快照报告
================================================================================

📅 快照时间: $timestamp
🖥️  计算机名: $computer_name
⏱️  运行时间: $uptime
🌐 网络状态: $network_status

--------------------------------------------------------------------------------
                         基础系统信息
--------------------------------------------------------------------------------
CPU 使用率:  $cpu_usage%
内存总量:    ${mem_total} MB
内存已用:    ${mem_used} MB
内存使用率:  $mem_usage%
磁盘总量:    $disk_total
磁盘已用:    $disk_used
磁盘使用率:  $disk_usage%

--------------------------------------------------------------------------------
                         TOP 5 进程（按CPU使用率）
--------------------------------------------------------------------------------
PID      进程名                 CPU%     MEM%
-------- -------------------- -------- --------
$top_processes

--------------------------------------------------------------------------------
                         系统健康状态评估
--------------------------------------------------------------------------------
状态标识: $health_icon $health_status
诊断建议: $health_advice

--------------------------------------------------------------------------------
                         服务状态检查
--------------------------------------------------------------------------------
$service_status_block
$log_reminder

================================================================================
报告已保存至: $filepath
================================================================================
"

    # 输出到终端（彩色）
    while IFS= read -r line; do
        if [[ "$line" == *"状态标识: $health_icon $health_status"* ]]; then
            echo -e "$health_color$line$NC"
        else
            echo -e "$line"
        fi
    done <<< "$report"

    # 保存到文件
    echo "$report" > "$filepath"

    echo ""
    echo -e "${GREEN}报告已成功生成!${NC}"
}

# 执行主函数
main "$@"
