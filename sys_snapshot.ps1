param(
    [string]$Output = "$env:USERPROFILE\Desktop",
    [string]$Services = "sshd,Docker,nginx",
    [string]$Config = "",
    [switch]$Help
)

$DEFAULT_SERVICES = "sshd,Docker,nginx"

function Show-Help {
    $helpText = @"
Usage: .\sys_snapshot.ps1 [Options]
Options:
  -Help              Show help
  -Output directory  Output directory (default: Desktop)
  -Services list     Services to check (comma-separated, default: sshd,Docker,nginx)
  -Config file       Load services from config file
"@
    Write-Host $helpText
}

function Get-CPUUsage {
    try {
        $cpu = Get-WmiObject Win32_Processor | Select-Object -First 1
        if ($cpu) {
            return [math]::Round($cpu.LoadPercentage, 0)
        }
    } catch {}
    return 0
}

function Get-MemoryInfo {
    try {
        $os = Get-WmiObject Win32_OperatingSystem
        $total = [math]::Round($os.TotalVisibleMemorySize / 1MB, 0)
        $free = [math]::Round($os.FreePhysicalMemory / 1MB, 0)
        $used = $total - $free
        $usage = [math]::Round(($used / $total) * 100, 1)
        return @{ Total = $total; Used = $used; Usage = $usage }
    } catch {}
    return @{ Total = 0; Used = 0; Usage = 0 }
}

function Get-DiskInfo {
    try {
        $disk = Get-WmiObject Win32_LogicalDisk -Filter "DeviceID='C:'"
        $total = [math]::Round($disk.Size / 1GB, 1)
        $used = [math]::Round(($disk.Size - $disk.FreeSpace) / 1GB, 1)
        $usage = [math]::Round(($disk.Size - $disk.FreeSpace) / $disk.Size * 100, 0)
        return @{ Total = "$total GB"; Used = "$used GB"; Usage = $usage }
    } catch {}
    return @{ Total = "0 GB"; Used = "0 GB"; Usage = 0 }
}

function Get-SystemUptime {
    try {
        $os = Get-WmiObject Win32_OperatingSystem
        $uptime = (Get-Date) - ($os.ConvertToDateTime($os.LastBootUpTime))
        $days = $uptime.Days
        $hours = $uptime.Hours
        $minutes = $uptime.Minutes
        if ($days -gt 0) { return "$days days $hours hours $minutes minutes" }
        elseif ($hours -gt 0) { return "$hours hours $minutes minutes" }
        else { return "$minutes minutes" }
    } catch {}
    return "Unknown"
}

function Get-LocalIP {
    try {
        $ip = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.InterfaceAlias -notlike "*Loopback*" -and $_.IPAddress -notlike "127.*" } | Select-Object -First 1).IPAddress
        if ($ip) { return $ip }
    } catch {}
    try {
        $ip = (Get-WmiObject Win32_NetworkAdapterConfiguration | Where-Object { $_.IPAddress -and $_.IPEnabled } | Select-Object -First 1).IPAddress[0]
        if ($ip) { return $ip }
    } catch {}
    return "Unknown"
}

function Test-NetworkConnectivity {
    $pingTargets = @("8.8.8.8", "114.114.114.114")
    $connected = $false
    $latency = "N/A"
    
    foreach ($target in $pingTargets) {
        try {
            $result = Test-Connection -ComputerName $target -Count 1 -ErrorAction Stop
            if ($result) {
                $connected = $true
                $latency = [math]::Round($result.ResponseTime, 0)
                break
            }
        } catch { continue }
    }
    
    $ip = Get-LocalIP
    $status = if ($connected) { "Connected" } else { "Disconnected" }
    $icon = if ($connected) { "[OK]" } else { "[X]" }
    
    return @{ Status = $status; IP = $ip; Latency = $latency; Icon = $icon }
}

function Get-ServiceStatus {
    param([string]$ServiceName)
    try {
        $service = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
        if ($service) {
            if ($service.Status -eq "Running") { return @{ Status = "Running"; Icon = "[OK]" } }
            elseif ($service.Status -eq "Stopped") { return @{ Status = "Stopped"; Icon = "[!]" } }
            return @{ Status = $service.Status.ToString(); Icon = "[?]" }
        }
    } catch {}
    return @{ Status = "Not Installed"; Icon = "[?]" }
}

function Get-ServicesReport {
    param([string]$ServicesList)
    $services = $ServicesList -split ","
    $report = @()
    foreach ($svc in $services) {
        $svc = $svc.Trim()
        if ($svc) {
            $status = Get-ServiceStatus -ServiceName $svc
            $report += @{ Name = $svc; Status = $status.Status; Icon = $status.Icon }
        }
    }
    return $report
}

function Load-ServicesFromConfig {
    param([string]$ConfigFile)
    if (Test-Path $ConfigFile) {
        $services = Get-Content $ConfigFile | Where-Object { $_ -notmatch "^#" -and $_.Trim() -ne "" } | ForEach-Object { $_.Trim() }
        return ($services -join ",")
    }
    return ""
}

function Get-LogErrors {
    $errorCount = 0
    $warningCount = 0
    $logPath = "Event Viewer"
    try {
        $startTime = (Get-Date).AddMinutes(-10)
        $errors = Get-WinEvent -FilterHashtable @{ LogName = "System"; Level = 2; StartTime = $startTime } -ErrorAction SilentlyContinue
        $warnings = Get-WinEvent -FilterHashtable @{ LogName = "System"; Level = 3; StartTime = $startTime } -ErrorAction SilentlyContinue
        if ($errors) { $errorCount = @($errors).Count }
        if ($warnings) { $warningCount = @($warnings).Count }
    } catch {}
    return @{ Errors = $errorCount; Warnings = $warningCount; Path = $logPath }
}

function Get-TopProcesses {
    $processes = Get-Process | Sort-Object CPU -Descending | Select-Object -First 5
    $result = @()
    foreach ($proc in $processes) {
        $cpu = if ($proc.CPU) { [math]::Round($proc.CPU, 1) } else { 0 }
        $mem = [math]::Round($proc.WorkingSet64 / 1MB, 1)
        $result += @{ PID = $proc.Id; Name = $proc.ProcessName; CPU = $cpu; Memory = $mem }
    }
    return $result
}

function Get-HealthEvaluation {
    param([int]$CPUUsage, [int]$MemUsage, [int]$DiskUsage)
    $status = "Normal"; $icon = "[OK]"; $advice = "System is running normally"
    if ($CPUUsage -gt 85 -or $MemUsage -gt 85 -or $DiskUsage -gt 85) {
        $status = "Critical"; $icon = "[!!]"; $advice = "System resources severely insufficient"
    } elseif ($CPUUsage -ge 70 -or $MemUsage -ge 70 -or $DiskUsage -ge 70) {
        $status = "Warning"; $icon = "[!]"
        if ($CPUUsage -ge 70) { $advice = "High CPU usage, close unnecessary programs" }
        elseif ($MemUsage -ge 70) { $advice = "High memory usage, clean up memory" }
        else { $advice = "Disk space low, clean up files" }
    }
    return @{ Status = $status; Icon = $icon; Advice = $advice }
}

if ($Help) {
    Show-Help
    exit 0
}

$servicesList = if ($Services) { $Services } else { $DEFAULT_SERVICES }

if ($Config -and (Test-Path $Config)) {
    $configServices = Load-ServicesFromConfig -ConfigFile $Config
    if ($configServices) { $servicesList = $configServices }
}

if (-not (Test-Path $Output)) { New-Item -ItemType Directory -Path $Output -Force | Out-Null }

$timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
$computerName = $env:COMPUTERNAME
$cpuUsage = Get-CPUUsage
$memInfo = Get-MemoryInfo
$diskInfo = Get-DiskInfo
$uptime = Get-SystemUptime
$topProcesses = Get-TopProcesses
$health = Get-HealthEvaluation -CPUUsage $cpuUsage -MemUsage $memInfo.Usage -DiskUsage $diskInfo.Usage
$network = Test-NetworkConnectivity
$servicesReport = Get-ServicesReport -ServicesList $servicesList
$logInfo = Get-LogErrors

$totalErrors = $logInfo.Errors + $logInfo.Warnings
$logReminder = if ($totalErrors -gt 0) {
    "Found $totalErrors log events in last 10 min (Errors: $($logInfo.Errors), Warnings: $($logInfo.Warnings)) - Details: $($logInfo.Path)"
} else {
    "No new errors"
}

$fileTimestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$filename = "Status_${computerName}_${fileTimestamp}.txt"
$filepath = Join-Path $Output $filename

$servicesText = ""
foreach ($svc in $servicesReport) {
    $servicesText += "{0,-12} : {1} {2}`r`n" -f $svc.Name, $svc.Status, $svc.Icon
}

$processesText = ""
foreach ($proc in $topProcesses) {
    $processesText += "{0,-8} {1,-20} {2,-8} {3,-8}`r`n" -f $proc.PID, $proc.Name, $proc.CPU, $proc.Memory
}

$sep = "-" * 80
$dsep = "=" * 80

$report = @"
$dsep
                    System Status Snapshot Report
$dsep

Timestamp:   $timestamp
Computer:    $computerName
Uptime:      $uptime
Network:     $($network.Status) ($($network.IP)) Latency: $($network.Latency)ms $($network.Icon)

$sep
                         Basic System Info
$sep
CPU Usage:       $cpuUsage%
Memory Total:    $($memInfo.Total) GB
Memory Used:     $($memInfo.Used) GB
Memory Usage:    $($memInfo.Usage)%
Disk Total:      $($diskInfo.Total)
Disk Used:       $($diskInfo.Used)
Disk Usage:      $($diskInfo.Usage)%

$sep
                         [Service Status]
$sep
$servicesText
$sep
                         TOP 5 Processes (by CPU)
$sep
PID      Process                CPU%     MEM(MB)
-------- -------------------- -------- --------
$processesText
$sep
                         Health Evaluation
$sep
Status:    $($health.Icon) $($health.Status)
Advice:    $($health.Advice)

$sep
                         [Log Alert]
$sep
$logReminder

$dsep
Report saved to: $filepath
$dsep
"@

Write-Host ""
$lines = $report -split "`n"
foreach ($line in $lines) {
    if ($line -match "Status:.*Normal") { Write-Host $line -ForegroundColor Green }
    elseif ($line -match "Status:.*Warning") { Write-Host $line -ForegroundColor Yellow }
    elseif ($line -match "Status:.*Critical") { Write-Host $line -ForegroundColor Red }
    elseif ($line -match "Network.*Connected") { Write-Host $line -ForegroundColor Green }
    elseif ($line -match "Network.*Disconnected") { Write-Host $line -ForegroundColor Red }
    elseif ($line -match "Running \[OK\]") { Write-Host $line -ForegroundColor Green }
    elseif ($line -match "Stopped \[!\]") { Write-Host $line -ForegroundColor Yellow }
    elseif ($line -match "No new errors") { Write-Host $line -ForegroundColor Green }
    elseif ($line -match "Found.*log events") { Write-Host $line -ForegroundColor Yellow }
    else { Write-Host $line }
}

$report | Out-File -FilePath $filepath -Encoding UTF8

Write-Host ""
Write-Host "Report generated successfully!" -ForegroundColor Green
