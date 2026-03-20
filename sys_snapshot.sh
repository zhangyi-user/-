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

# 默认要检查的服务列表（可通过配置文件覆盖）
DEFAULT_SERVICES="ssh docker nginx cron rsyslog"
CONFIG_FILE="$HOME/.sys_snapshot.conf"

# 显示帮助信息
show_help() {
    echo "用法: $0 [选项]"
    echo "选项:"
    echo "  -h, --help          显示帮助信息"
    echo "  -o, --output 目录   指定输出目录（默认: 桌面）"
    echo "  -s, --services      指定要检查的服务列表（逗号分隔，如：ssh,docker,nginx）"
    echo ""
    echo "功能说明:"
    echo "  采集系统状态信息并生成快照报告，包括:"
    echo "  - 基础系统信息（CPU、内存、磁盘、运行时间）"
    echo "  - 网络连通性检测（连接状态、本机IP、延迟）"
    echo "  - 关键系统服务运行状态检查"
    echo "  - 系统日志异常摘要"
    echo "  - CPU占用率最高的5个进程"
    echo "  - 系统健康状态评估"
    echo ""
    echo "配置文件:"
    echo "  $CONFIG_FILE"
    echo "  可在配置文件中设置要检查的服务列表，如："
    echo "  SERVICES=\"ssh docker nginx mysql redis\""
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

# ==================== 新增功能一：网络连通性检测 ====================

# 获取本机内网IP地址
get_local_ip() {
    local os_type=$(detect_os)
    local ip=""
    
    if [ "$os_type" = "Linux" ]; then
        # Linux: 使用hostname或ip命令获取内网IP
        ip=$(hostname -I 2>/dev/null | awk '{print $1}')
        if [ -z "$ip" ]; then
            ip=$(ip route get 1 2>/dev/null | awk '{print $7; exit}')
        fi
        if [ -z "$ip" ]; then
            ip=$(ip addr show 2>/dev/null | grep "inet " | grep -v "127.0.0.1" | head -n1 | awk '{print $2}' | cut -d/ -f1)
        fi
    elif [ "$os_type" = "macOS" ]; then
        # macOS: 使用ifconfig获取内网IP
        ip=$(ifconfig 2>/dev/null | grep "inet " | grep -v "127.0.0.1" | head -n1 | awk '{print $2}')
    fi
    
    echo "${ip:-未知}"
}

# 检测网络连通性和延迟
check_network() {
    local os_type=$(detect_os)
    local ping_target="8.8.8.8"
    local ping_count=3
    local ping_timeout=5
    
    # 尝试ping 8.8.8.8，失败则尝试114.114.114.114
    local ping_result=""
    local avg_latency=""
    local is_connected=false
    
    if [ "$os_type" = "Linux" ]; then
        # Linux ping命令
        ping_result=$(ping -c $ping_count -W $ping_timeout $ping_target 2>/dev/null)
        if [ $? -ne 0 ]; then
            ping_target="114.114.114.114"
            ping_result=$(ping -c $ping_count -W $ping_timeout $ping_target 2>/dev/null)
        fi
    elif [ "$os_type" = "macOS" ]; then
        # macOS ping命令
        ping_result=$(ping -c $ping_count -t $ping_timeout $ping_target 2>/dev/null)
        if [ $? -ne 0 ]; then
            ping_target="114.114.114.114"
            ping_result=$(ping -c $ping_count -t $ping_timeout $ping_target 2>/dev/null)
        fi
    fi
    
    # 解析ping结果
    if [ -n "$ping_result" ] && echo "$ping_result" | grep -q "time="; then
        is_connected=true
        # 提取平均延迟
        if [ "$os_type" = "Linux" ]; then
            avg_latency=$(echo "$ping_result" | grep "avg" | awk -F'/' '{print $5}')
        elif [ "$os_type" = "macOS" ]; then
            avg_latency=$(echo "$ping_result" | grep "avg" | awk -F'/' '{print $4}')
        fi
        # 如果无法解析avg行，尝试从单个ping中提取
        if [ -z "$avg_latency" ]; then
            avg_latency=$(echo "$ping_result" | grep "time=" | tail -n1 | sed 's/.*time=\([0-9.]*\).*/\1/')
        fi
    fi
    
    # 格式化延迟显示
    if [ -n "$avg_latency" ]; then
        avg_latency=$(echo "$avg_latency" | awk '{printf "%.0f", $1}')
        avg_latency="${avg_latency}ms"
    else
        avg_latency="N/A"
    fi
    
    # 获取本机IP
    local local_ip=$(get_local_ip)
    
    # 返回结果格式: 连接状态|本机IP|延迟|目标地址
    if [ "$is_connected" = true ]; then
        echo "已连接|$local_ip|$avg_latency|$ping_target"
    else
        echo "未连接|$local_ip|N/A|N/A"
    fi
}

# ==================== 新增功能二：服务状态检查 ====================

# 从配置文件读取服务列表
load_services_from_config() {
    if [ -f "$CONFIG_FILE" ]; then
        # 从配置文件读取SERVICES变量
        local config_services=$(grep "^SERVICES=" "$CONFIG_FILE" 2>/dev/null | cut -d'=' -f2 | tr -d '"' | tr -d "'")
        if [ -n "$config_services" ]; then
            echo "$config_services"
            return
        fi
    fi
    echo "$DEFAULT_SERVICES"
}

# 检查单个服务状态
check_service_status() {
    local service_name=$1
    local os_type=$(detect_os)
    local status="未知"
    local is_running=false
    
    if [ "$os_type" = "Linux" ]; then
        # 使用systemctl检查服务状态（systemd系统）
        if command -v systemctl &>/dev/null; then
            if systemctl is-active --quiet "$service_name" 2>/dev/null; then
                status="运行中"
                is_running=true
            elif systemctl is-enabled --quiet "$service_name" 2>/dev/null; then
                status="已停止"
            else
                status="未安装"
            fi
        # 使用service命令检查（SysVinit系统）
        elif command -v service &>/dev/null; then
            if service "$service_name" status &>/dev/null 2>&1; then
                status="运行中"
                is_running=true
            else
                status="已停止/未安装"
            fi
        fi
    elif [ "$os_type" = "macOS" ]; then
        # macOS: 使用launchctl检查服务
        if launchctl list 2>/dev/null | grep -q "$service_name"; then
            status="运行中"
            is_running=true
        else
            # 检查进程是否存在
            if pgrep -x "$service_name" &>/dev/null || pgrep -f "$service_name" &>/dev/null; then
                status="运行中"
                is_running=true
            else
                status="已停止"
            fi
        fi
    fi
    
    echo "$status|$is_running"
}

# 检查所有指定服务
check_all_services() {
    local services_list=$1
    local result=""
    
    for service in $services_list; do
        local status_info=$(check_service_status "$service")
        local status=$(echo "$status_info" | cut -d'|' -f1)
        local is_running=$(echo "$status_info" | cut -d'|' -f2)
        
        local icon="⚠️"
        if [ "$is_running" = "true" ]; then
            icon="✅"
        fi
        
        result="${result}${service}|${status}|${icon}\n"
    done
    
    echo -e "$result"
}

# ==================== 新增功能三：日志摘要提醒 ====================

# 检查系统日志中的错误和警告
check_logs_summary() {
    local os_type=$(detect_os)
    local error_count=0
    local warning_count=0
    local log_file=""
    local time_window="10 minutes ago"
    
    if [ "$os_type" = "Linux" ]; then
        # 确定日志文件位置
        if [ -f "/var/log/syslog" ]; then
            log_file="/var/log/syslog"
        elif [ -f "/var/log/messages" ]; then
            log_file="/var/log/messages"
        elif command -v journalctl &>/dev/null; then
            # 使用journalctl
            local since_time=$(date -d "$time_window" "+%Y-%m-%d %H:%M:%S" 2>/dev/null)
            if [ -n "$since_time" ]; then
                error_count=$(journalctl --since "$since_time" --no-pager -q 2>/dev/null | grep -c -i "error" || echo "0")
                warning_count=$(journalctl --since "$since_time" --no-pager -q 2>/dev/null | grep -c -i "warning" || echo "0")
            fi
            log_file="journalctl"
        fi
        
        # 如果找到了日志文件，使用grep检查
        if [ -n "$log_file" ] && [ "$log_file" != "journalctl" ] && [ -r "$log_file" ]; then
            local since_date=$(date -d "$time_window" "+%b %e %H:%M" 2>/dev/null)
            if [ -n "$since_date" ]; then
                error_count=$(grep -c -i "error" "$log_file" 2>/dev/null | tail -n 100 | wc -l || echo "0")
                warning_count=$(grep -c -i "warning" "$log_file" 2>/dev/null | tail -n 100 | wc -l || echo "0")
            fi
        fi
        
        # 检查dmesg
        if [ "$error_count" -eq 0 ] && [ "$warning_count" -eq 0 ]; then
            local dmesg_errors=$(dmesg --level=err,warn --since "$time_window" 2>/dev/null | wc -l || echo "0")
            if [ "$dmesg_errors" -gt 0 ]; then
                error_count=$dmesg_errors
                log_file="dmesg"
            fi
        fi
        
    elif [ "$os_type" = "macOS" ]; then
        # macOS: 使用log命令
        log_file="log"
        local start_time=$(date -v-10M "+%Y-%m-%d %H:%M:%S" 2>/dev/null)
        if [ -n "$start_time" ]; then
            error_count=$(log show --predicate 'eventType == logEvent AND messageType == error' --start "$start_time" --info 2>/dev/null | wc -l || echo "0")
            warning_count=$(log show --predicate 'eventType == logEvent AND messageType == warn' --start "$start_time" --info 2>/dev/null | wc -l || echo "0")
        fi
    fi
    
    # 确保计数是数字
    error_count=$(echo "$error_count" | tr -d '[:space:]')
    warning_count=$(echo "$warning_count" | tr -d '[:space:]')
    error_count=${error_count:-0}
    warning_count=${warning_count:-0}
    
    # 返回结果格式: 错误数|警告数|日志文件
    echo "$error_count|$warning_count|$log_file"
}

# 主函数
main() {
    # 解析命令行参数
    local output_dir="$DEFAULT_OUTPUT_DIR"
    local custom_services=""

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
            -s|--services)
                custom_services="$2"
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

    # ==================== 采集新增功能数据 ====================
    
    # 功能一：网络连通性检测
    local network_info=$(check_network)
    local network_status=$(echo "$network_info" | cut -d'|' -f1)
    local network_ip=$(echo "$network_info" | cut -d'|' -f2)
    local network_latency=$(echo "$network_info" | cut -d'|' -f3)
    local network_target=$(echo "$network_info" | cut -d'|' -f4)
    local network_icon="✅"
    if [ "$network_status" != "已连接" ]; then
        network_icon="❌"
    fi
    
    # 功能二：服务状态检查
    local services_to_check=""
    if [ -n "$custom_services" ]; then
        # 使用命令行参数指定的服务（将逗号替换为空格）
        services_to_check=$(echo "$custom_services" | tr ',' ' ')
    else
        # 从配置文件加载或使用默认列表
        services_to_check=$(load_services_from_config)
    fi
    local services_status=$(check_all_services "$services_to_check")
    
    # 功能三：日志摘要
    local logs_info=$(check_logs_summary)
    local logs_error=$(echo "$logs_info" | cut -d'|' -f1)
    local logs_warning=$(echo "$logs_info" | cut -d'|' -f2)
    local logs_file=$(echo "$logs_info" | cut -d'|' -f3)
    
    # 生成日志提醒文本
    local logs_alert=""
    if [ "$logs_error" -gt 0 ] || [ "$logs_warning" -gt 0 ]; then
        logs_alert="最近10分钟发现 ${logs_error} 条错误, ${logs_warning} 条警告"
        if [ -n "$logs_file" ] && [ "$logs_file" != "journalctl" ] && [ "$logs_file" != "log" ] && [ "$logs_file" != "dmesg" ]; then
            logs_alert="${logs_alert} (查看详情: $logs_file)"
        fi
    else
        logs_alert="无新错误 ✅"
    fi

    # 生成文件名
    local file_timestamp=$(date "+%Y%m%d_%H%M%S")
    local safe_computer_name=$(echo "$computer_name" | sed 's/[^a-zA-Z0-9_-]/_/g')
    local filename="状态快照_${safe_computer_name}_${file_timestamp}.txt"
    local filepath="$output_dir/$filename"

    # 生成功能二的服务状态文本
    local services_text=""
    while IFS='|' read -r svc_name svc_status svc_icon; do
        if [ -n "$svc_name" ]; then
            services_text="${services_text}$(printf '%-10s : %s %s' "$svc_name" "$svc_status" "$svc_icon")\n"
        fi
    done <<< "$services_status"

    # 生成报告内容
    local report="
================================================================================
                         系统状态快照报告
================================================================================

📅 快照时间: $timestamp
🖥️  计算机名: $computer_name
⏱️  运行时间: $uptime
🌐 网络状态: $network_status ($network_ip) 延迟 $network_latency $network_icon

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
                         【服务状态】
--------------------------------------------------------------------------------
$services_text
--------------------------------------------------------------------------------
                         系统健康状态评估
--------------------------------------------------------------------------------
状态标识: $health_icon $health_status
诊断建议: $health_advice

--------------------------------------------------------------------------------
                         【日志提醒】
--------------------------------------------------------------------------------
$logs_alert

================================================================================
报告已保存至: $filepath
================================================================================
"

    # 输出到终端（彩色）
    while IFS= read -r line; do
        if [[ "$line" == *"状态标识: $health_icon $health_status"* ]]; then
            echo -e "$health_color$line$NC"
        elif [[ "$line" == *"🌐 网络状态: 已连接"* ]]; then
            echo -e "${GREEN}$line${NC}"
        elif [[ "$line" == *"🌐 网络状态: 未连接"* ]]; then
            echo -e "${RED}$line${NC}"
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
