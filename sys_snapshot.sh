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

DEFAULT_SERVICES="ssh docker nginx"
DEFAULT_LOG_FILE="/var/log/syslog"

show_help() {
    echo "用法: $0 [选项]"
    echo "选项:"
    echo "  -h, --help              显示帮助信息"
    echo "  -o, --output 目录       指定输出目录（默认: 桌面）"
    echo "  -s, --services 服务列表 指定要检查的服务（默认: ssh docker nginx）"
    echo "  -l, --logfile 日志文件  指定日志文件路径（默认: /var/log/syslog）"
    echo ""
    echo "功能说明:"
    echo "  采集系统状态信息并生成快照报告，包括:"
    echo "  - 基础系统信息（CPU、内存、磁盘、运行时间）"
    echo "  - CPU占用率最高的5个进程"
    echo "  - 网络连通性检测（ping测试、本机IP、网络延迟）"
    echo "  - 服务状态检查"
    echo "  - 日志摘要提醒"
    echo "  - 系统健康状态评估"
}

# 检测操作系统类型
detect_os() {
    case "$(uname -s)" in
        Darwin*) echo "macOS" ;;
        Linux*) echo "Linux" ;;
        MINGW*|MSYS*|CYGWIN*) echo "Windows" ;;
        *) echo "Unknown" ;;
    esac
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

get_network_info() {
    local os_type=$(detect_os)
    local ping_target="8.8.8.8"
    local ping_result=""
    local latency=""
    local local_ip=""
    local status="未连接"
    local icon="❌"
    
    if [ "$os_type" = "Linux" ] || [ "$os_type" = "macOS" ]; then
        ping_result=$(ping -c 1 -W 3 $ping_target 2>/dev/null)
        if [ $? -eq 0 ]; then
            status="已连接"
            icon="✅"
            latency=$(echo "$ping_result" | grep -o 'time=[0-9.]*' | tail -1 | cut -d'=' -f2 | cut -d'.' -f1)
            if [ -z "$latency" ]; then
                latency=$(echo "$ping_result" | grep -o 'time=[0-9.]* ms' | tail -1 | awk '{print $2}')
            fi
            [ -z "$latency" ] && latency="N/A"
        else
            ping_result=$(ping -c 1 -W 3 114.114.114.114 2>/dev/null)
            if [ $? -eq 0 ]; then
                status="已连接"
                icon="✅"
                latency=$(echo "$ping_result" | grep -o 'time=[0-9.]*' | tail -1 | cut -d'=' -f2 | cut -d'.' -f1)
                [ -z "$latency" ] && latency="N/A"
            fi
        fi
        
        if [ "$os_type" = "Linux" ]; then
            local_ip=$(ip route get 1 2>/dev/null | awk '{print $7; exit}')
            [ -z "$local_ip" ] && local_ip=$(hostname -I 2>/dev/null | awk '{print $1}')
        elif [ "$os_type" = "macOS" ]; then
            local_ip=$(ifconfig 2>/dev/null | grep "inet " | grep -v 127.0.0.1 | awk '{print $2}' | head -1)
        fi
    elif [ "$os_type" = "Windows" ]; then
        ping_result=$(ping -n 1 -w 3000 $ping_target 2>/dev/null)
        if [ $? -eq 0 ]; then
            status="已连接"
            icon="✅"
            latency=$(echo "$ping_result" | grep -o 'time[=<][0-9]*' | tail -1 | cut -d'=' -f2 | cut -d'<' -f2)
            [ -z "$latency" ] && latency="N/A"
        fi
        local_ip=$(ipconfig 2>/dev/null | grep -A 1 "IPv4" | grep -oE '\b[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\b' | head -1)
    fi
    
    [ -z "$local_ip" ] && local_ip="N/A"
    
    echo "$status|$icon|$local_ip|$latency"
}

check_service_status() {
    local service_name=$1
    local os_type=$(detect_os)
    local status="未知"
    local icon="❓"
    
    if [ "$os_type" = "Linux" ]; then
        if command -v systemctl &>/dev/null; then
            if systemctl is-active --quiet "$service_name" 2>/dev/null; then
                status="运行中"
                icon="✅"
            elif systemctl is-enabled --quiet "$service_name" 2>/dev/null; then
                status="已停止"
                icon="⚠️"
            else
                status="未安装"
                icon="❌"
            fi
        elif command -v service &>/dev/null; then
            if service "$service_name" status &>/dev/null; then
                status="运行中"
                icon="✅"
            else
                status="已停止"
                icon="⚠️"
            fi
        fi
    elif [ "$os_type" = "macOS" ]; then
        if launchctl list | grep -q "$service_name" 2>/dev/null; then
            status="运行中"
            icon="✅"
        elif [ -f "/Library/LaunchDaemons/com.$service_name.plist" ] || [ -f "$HOME/Library/LaunchAgents/com.$service_name.plist" ]; then
            status="已停止"
            icon="⚠️"
        else
            status="未安装"
            icon="❌"
        fi
    elif [ "$os_type" = "Windows" ]; then
        if sc query "$service_name" 2>/dev/null | grep -q "RUNNING"; then
            status="运行中"
            icon="✅"
        elif sc query "$service_name" 2>/dev/null | grep -q "STOPPED"; then
            status="已停止"
            icon="⚠️"
        else
            status="未安装"
            icon="❌"
        fi
    fi
    
    echo "$status|$icon"
}

check_all_services() {
    local services="$1"
    local result=""
    
    for service in $services; do
        local service_info=($(check_service_status "$service"))
        local status=$(echo "${service_info[0]}" | cut -d'|' -f1)
        local icon=$(echo "${service_info[0]}" | cut -d'|' -f2)
        result="${result}$(printf "%-12s : %s %s\n" "$service" "$status" "$icon")"
    done
    
    echo "$result"
}

check_log_errors() {
    local log_file="$1"
    local os_type=$(detect_os)
    local error_count=0
    local warning_count=0
    local total_errors=0
    
    if [ "$os_type" = "Linux" ]; then
        if [ -f "$log_file" ]; then
            error_count=$(grep -c "ERROR\|error\|Error" "$log_file" 2>/dev/null || echo "0")
            warning_count=$(grep -c "WARNING\|warning\|Warning" "$log_file" 2>/dev/null || echo "0")
        elif command -v journalctl &>/dev/null; then
            error_count=$(journalctl --since "10 minutes ago" -p err 2>/dev/null | wc -l)
            warning_count=$(journalctl --since "10 minutes ago" -p warning 2>/dev/null | wc -l)
        fi
    elif [ "$os_type" = "macOS" ]; then
        if [ -f "/var/log/system.log" ]; then
            error_count=$(grep -c "ERROR\|error\|Error" /var/log/system.log 2>/dev/null || echo "0")
            warning_count=$(grep -c "WARNING\|warning\|Warning" /var/log/system.log 2>/dev/null || echo "0")
        fi
    elif [ "$os_type" = "Windows" ]; then
        error_count=$(wevtutil qe System /c:100 /rd:true /f:text 2>/dev/null | grep -c "Error" || echo "0")
        warning_count=$(wevtutil qe System /c:100 /rd:true /f:text 2>/dev/null | grep -c "Warning" || echo "0")
    fi
    
    total_errors=$((error_count + warning_count))
    
    echo "$total_errors|$error_count|$warning_count|$log_file"
}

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
    local output_dir="$DEFAULT_OUTPUT_DIR"
    local services="$DEFAULT_SERVICES"
    local log_file="$DEFAULT_LOG_FILE"

    while [[ $# -gt 0 ]]; do
        case $1 in
            -h|--help)
                show_help
                exit 0
                ;;
            -o|--output)
                output_dir="$2"
                shift
                shift
                ;;
            -s|--services)
                services="$2"
                shift
                shift
                ;;
            -l|--logfile)
                log_file="$2"
                shift
                shift
                ;;
            *)
                echo "未知参数: $1"
                show_help
                exit 1
                ;;
        esac
    done

    mkdir -p "$output_dir" 2>/dev/null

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
    
    local health_status=$(echo "${health_info[0]}" | cut -d'|' -f1)
    local health_icon=$(echo "${health_info[0]}" | cut -d'|' -f2)
    local health_color_code=$(echo "${health_info[0]}" | cut -d'|' -f3)
    local health_advice=$(echo "${health_info[0]}" | cut -d'|' -f4)
    
    local health_color=""
    case "$health_color_code" in
        "GREEN") health_color=$GREEN ;;
        "YELLOW") health_color=$YELLOW ;;
        "RED") health_color=$RED ;;
        *) health_color=$NC ;;
    esac

    local network_info=($(get_network_info))
    local net_status=$(echo "${network_info[0]}" | cut -d'|' -f1)
    local net_icon=$(echo "${network_info[0]}" | cut -d'|' -f2)
    local net_ip=$(echo "${network_info[0]}" | cut -d'|' -f3)
    local net_latency=$(echo "${network_info[0]}" | cut -d'|' -f4)
    
    local service_status=$(check_all_services "$services")
    
    local log_info=($(check_log_errors "$log_file"))
    local log_total=$(echo "${log_info[0]}" | cut -d'|' -f1)
    local log_errors=$(echo "${log_info[0]}" | cut -d'|' -f2)
    local log_warnings=$(echo "${log_info[0]}" | cut -d'|' -f3)
    local log_path=$(echo "${log_info[0]}" | cut -d'|' -f4)

    local file_timestamp=$(date "+%Y%m%d_%H%M%S")
    local safe_computer_name=$(echo "$computer_name" | sed 's/[^a-zA-Z0-9_-]/_/g')
    local filename="状态快照_${safe_computer_name}_${file_timestamp}.txt"
    local filepath="$output_dir/$filename"

    local report="
================================================================================
                         系统状态快照报告
================================================================================

📅 快照时间: $timestamp
🖥️  计算机名: $computer_name
⏱️  运行时间: $uptime
🌐 网络状态 : $net_status ($net_ip) 延迟 ${net_latency}ms $net_icon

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
                         服务状态
--------------------------------------------------------------------------------
$service_status
--------------------------------------------------------------------------------
                         系统健康状态评估
--------------------------------------------------------------------------------
状态标识: $health_icon $health_status
诊断建议: $health_advice

--------------------------------------------------------------------------------
                         日志提醒
--------------------------------------------------------------------------------
【日志提醒】最近10分钟发现 $log_total 条错误日志 (查看详情: $log_path)

================================================================================
报告已保存至: $filepath
================================================================================
"

    while IFS= read -r line; do
        if [[ "$line" == *"状态标识: $health_icon $health_status"* ]]; then
            echo -e "$health_color$line$NC"
        else
            echo -e "$line"
        fi
    done <<< "$report"

    echo "$report" > "$filepath"

    echo ""
    echo -e "${GREEN}报告已成功生成!${NC}"
}

# 执行主函数
main "$@"
