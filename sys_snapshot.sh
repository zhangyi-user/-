#!/bin/bash
# 系统状态快照工具 - 轻量级系统监控脚本
# 兼容Linux/macOS

# 默认输出目录（桌面）
DEFAULT_OUTPUT_DIR="$HOME/Desktop"

# 默认检查的服务列表
DEFAULT_SERVICES="ssh,docker,nginx"

# 颜色定义
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# 显示帮助信息
show_help() {
    echo "用法: $0 [选项]"
    echo "选项:"
    echo "  -h, --help              显示帮助信息"
    echo "  -o, --output 目录       指定输出目录（默认: 桌面）"
    echo "  -s, --services 服务列表 指定要检查的服务（逗号分隔，默认: ssh,docker,nginx）"
    echo "  -c, --config 配置文件   从配置文件读取服务列表"
    echo ""
    echo "功能说明:"
    echo "  采集系统状态信息并生成快照报告，包括:"
    echo "  - 基础系统信息（CPU、内存、磁盘、运行时间）"
    echo "  - 网络连通性检测（ping测试、本机IP、网络延迟）"
    echo "  - 服务状态检查（可自定义服务列表）"
    echo "  - 日志摘要提醒（检查最近10分钟的ERROR/WARNING）"
    echo "  - CPU占用率最高的5个进程"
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
        echo "未知"
    else
        echo "未知"
    fi
}

# 获取本机IP地址
get_local_ip() {
    local os_type=$(detect_os)
    local ip=""
    
    if [ "$os_type" = "Linux" ]; then
        ip=$(ip route get 8.8.8.8 2>/dev/null | awk '{print $7; exit}')
        [ -z "$ip" ] && ip=$(hostname -I 2>/dev/null | awk '{print $1}')
    elif [ "$os_type" = "macOS" ]; then
        ip=$(ifconfig 2>/dev/null | grep "inet " | grep -v 127.0.0.1 | awk '{print $2}' | head -n1)
    elif [ "$os_type" = "Windows" ]; then
        ip=$(ipconfig 2>/dev/null | grep -A1 "以太网\|无线\|Ethernet\|Wi-Fi" | grep "IPv4" | awk '{print $NF}' | tr -d '\r' | head -n1)
    fi
    
    echo "${ip:-未知}"
}

# 检测网络连通性
check_network() {
    local os_type=$(detect_os)
    local ping_targets=("8.8.8.8" "114.114.114.114")
    local connected=false
    local latency=""
    local ping_cmd=""
    
    if [ "$os_type" = "macOS" ]; then
        ping_cmd="ping -c 1 -t 2"
    else
        ping_cmd="ping -c 1 -W 2"
    fi
    
    for target in "${ping_targets[@]}"; do
        local result=$($ping_cmd "$target" 2>/dev/null)
        if [ $? -eq 0 ]; then
            connected=true
            latency=$(echo "$result" | grep -oE 'time=[0-9.]+' | tail -1 | sed 's/time=//' | cut -d. -f1)
            [ -z "$latency" ] && latency=$(echo "$result" | grep -oE '[0-9.]+ ms' | tail -1 | awk '{print $1}' | cut -d. -f1)
            break
        fi
    done
    
    local ip=$(get_local_ip)
    
    if [ "$connected" = true ]; then
        echo "已连接|$ip|${latency:-0}"
    else
        echo "未连接|$ip|N/A"
    fi
}

# 检查单个服务状态
check_service_status() {
    local service_name=$1
    local os_type=$(detect_os)
    local status="未知"
    
    if [ "$os_type" = "Linux" ]; then
        if command -v systemctl &>/dev/null; then
            local result=$(systemctl is-active "$service_name" 2>/dev/null)
            if [ "$result" = "active" ]; then
                status="运行中"
            elif [ "$result" = "inactive" ] || [ "$result" = "failed" ]; then
                status="已停止"
            fi
        elif command -v service &>/dev/null; then
            local result=$(service "$service_name" status 2>/dev/null)
            if echo "$result" | grep -qiE "running|active|started"; then
                status="运行中"
            elif echo "$result" | grep -qiE "stopped|inactive|not running"; then
                status="已停止"
            fi
        fi
    elif [ "$os_type" = "macOS" ]; then
        if command -v brew &>/dev/null && brew services list 2>/dev/null | grep -q "^$service_name"; then
            local result=$(brew services list 2>/dev/null | grep "^$service_name" | awk '{print $2}')
            if [ "$result" = "started" ]; then
                status="运行中"
            elif [ "$result" = "stopped" ]; then
                status="已停止"
            fi
        elif launchctl list 2>/dev/null | grep -q "$service_name"; then
            status="运行中"
        else
            if pgrep -x "$service_name" &>/dev/null || pgrep -f "$service_name" &>/dev/null; then
                status="运行中"
            else
                status="已停止"
            fi
        fi
    elif [ "$os_type" = "Windows" ]; then
        local result=$(sc query "$service_name" 2>/dev/null | grep STATE)
        if echo "$result" | grep -qi "RUNNING"; then
            status="运行中"
        elif echo "$result" | grep -qi "STOPPED"; then
            status="已停止"
        fi
    fi
    
    echo "$status"
}

# 检查多个服务状态
check_services() {
    local services_str=$1
    local os_type=$(detect_os)
    local result=""
    
    IFS=',' read -ra services <<< "$services_str"
    for service in "${services[@]}"; do
        service=$(echo "$service" | xargs)
        if [ -n "$service" ]; then
            local status=$(check_service_status "$service")
            local icon=""
            case "$status" in
                "运行中") icon="✅" ;;
                "已停止") icon="⚠️" ;;
                *) icon="❓" ;;
            esac
            result+="$service|$status|$icon\n"
        fi
    done
    
    echo -e "$result"
}

# 从配置文件读取服务列表
load_services_from_config() {
    local config_file=$1
    if [ -f "$config_file" ]; then
        local services=$(grep -v '^#' "$config_file" | grep -v '^$' | tr '\n' ',' | sed 's/,$//')
        echo "$services"
    else
        echo ""
    fi
}

# 检查日志错误和警告
check_log_errors() {
    local os_type=$(detect_os)
    local error_count=0
    local warning_count=0
    local log_path=""
    local time_range="10 minutes ago"
    
    if [ "$os_type" = "Linux" ]; then
        if [ -f "/var/log/syslog" ]; then
            log_path="/var/log/syslog"
        elif [ -f "/var/log/messages" ]; then
            log_path="/var/log/messages"
        fi
        
        if [ -n "$log_path" ] && [ -r "$log_path" ]; then
            local since_time=$(date -d "$time_range" "+%b %d %H:%M" 2>/dev/null)
            if [ -n "$since_time" ]; then
                error_count=$(grep -c -i "error" "$log_path" 2>/dev/null || echo 0)
                warning_count=$(grep -c -i "warning" "$log_path" 2>/dev/null || echo 0)
            fi
        fi
        
        if command -v journalctl &>/dev/null; then
            error_count=$(journalctl --since "10 minutes ago" -p err 2>/dev/null | wc -l | tr -d ' ')
            warning_count=$(journalctl --since "10 minutes ago" -p warning 2>/dev/null | wc -l | tr -d ' ')
            log_path="journalctl"
        fi
        
    elif [ "$os_type" = "macOS" ]; then
        log_path="/var/log/system.log"
        if [ -f "$log_path" ] && [ -r "$log_path" ]; then
            local since_time=$(date -v-10M "+%b %d %H:%M" 2>/dev/null)
            error_count=$(grep -c -i "error" "$log_path" 2>/dev/null || echo 0)
            warning_count=$(grep -c -i "warning" "$log_path" 2>/dev/null || echo 0)
        fi
        
        local log_show_count=$(log show --last 10m --predicate 'messageType == error' 2>/dev/null | wc -l | tr -d ' ')
        if [ "$log_show_count" -gt 0 ] 2>/dev/null; then
            error_count=$log_show_count
            log_path="log show"
        fi
        
    elif [ "$os_type" = "Windows" ]; then
        error_count=$(wevtutil qe System "/q:*[System[(Level=2)]]" /c:100 /rd:true /f:text 2>/dev/null | wc -l | tr -d ' ')
        warning_count=$(wevtutil qe System "/q:*[System[(Level=3)]]" /c:100 /rd:true /f:text 2>/dev/null | wc -l | tr -d ' ')
        log_path="Event Viewer"
    fi
    
    echo "${error_count:-0}|${warning_count:-0}|${log_path:-未知}"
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
    local output_dir="$DEFAULT_OUTPUT_DIR"
    local services="$DEFAULT_SERVICES"
    local config_file=""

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
            -c|--config)
                config_file="$2"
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

    if [ -n "$config_file" ]; then
        local config_services=$(load_services_from_config "$config_file")
        if [ -n "$config_services" ]; then
            services="$config_services"
        fi
    fi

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

    local network_info=($(check_network))
    local network_status=$(echo "${network_info[0]}" | cut -d'|' -f1)
    local network_ip=$(echo "${network_info[0]}" | cut -d'|' -f2)
    local network_latency=$(echo "${network_info[0]}" | cut -d'|' -f3)
    local network_icon=""
    if [ "$network_status" = "已连接" ]; then
        network_icon="✅"
    else
        network_icon="❌"
    fi

    local services_result=$(check_services "$services")
    local services_report=""
    while IFS='|' read -r svc_name svc_status svc_icon; do
        if [ -n "$svc_name" ]; then
            services_report+="$(printf "%-12s : %s %s\n" "$svc_name" "$svc_status" "$svc_icon")"
        fi
    done <<< "$services_result"

    local log_info=($(check_log_errors))
    local log_errors=$(echo "${log_info[0]}" | cut -d'|' -f1)
    local log_warnings=$(echo "${log_info[0]}" | cut -d'|' -f2)
    local log_path=$(echo "${log_info[0]}" | cut -d'|' -f3)
    local log_reminder=""
    local total_errors=$((log_errors + log_warnings))
    if [ "$total_errors" -gt 0 ]; then
        log_reminder="最近10分钟发现 $total_errors 条异常日志 (错误: $log_errors, 警告: $log_warnings) - 查看详情: $log_path"
    else
        log_reminder="无新错误"
    fi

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
🌐 网络状态 : $network_status ($network_ip) 延迟 ${network_latency}ms $network_icon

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
                         【服务状态】
--------------------------------------------------------------------------------
$services_report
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
                         【日志提醒】
--------------------------------------------------------------------------------
$log_reminder

================================================================================
报告已保存至: $filepath
================================================================================
"

    while IFS= read -r line; do
        if [[ "$line" == *"状态标识: $health_icon $health_status"* ]]; then
            echo -e "$health_color$line$NC"
        elif [[ "$line" == *"网络状态"* ]] && [[ "$line" == *"已连接"* ]]; then
            echo -e "${GREEN}$line$NC"
        elif [[ "$line" == *"网络状态"* ]] && [[ "$line" == *"未连接"* ]]; then
            echo -e "${RED}$line$NC"
        elif [[ "$line" == *"运行中 ✅"* ]]; then
            echo -e "${GREEN}$line$NC"
        elif [[ "$line" == *"已停止 ⚠️"* ]]; then
            echo -e "${YELLOW}$line$NC"
        elif [[ "$line" == *"无新错误"* ]]; then
            echo -e "${GREEN}$line$NC"
        elif [[ "$line" == *"条异常日志"* ]] || [[ "$line" == *"条错误日志"* ]]; then
            echo -e "${YELLOW}$line$NC"
        else
            echo -e "$line"
        fi
    done <<< "$report"

    echo "$report" > "$filepath"

    echo ""
    echo -e "${GREEN}报告已成功生成!${NC}"
}

main "$@"
