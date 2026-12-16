$ErrorActionPreference = 'Continue'
$missing = [System.Collections.Generic.List[string]]::new()
$tools = @(
    @{ Name = 'Flutter'; Command = 'flutter'; Args = @('--version') },
    @{ Name = 'Git'; Command = 'git'; Args = @('--version') },
    @{ Name = 'VS Code'; Command = 'code'; Args = @('--version') },
    @{ Name = 'JDK'; Command = 'java'; Args = @('-version') },
    @{ Name = 'Android SDK 工具'; Command = 'adb'; Args = @('version') },
    @{ Name = 'Node'; Command = 'node'; Args = @('--version') },
    @{ Name = 'GitHub CLI'; Command = 'gh'; Args = @('--version') },
    @{ Name = '7-Zip 命令行'; Command = '7z'; Args = @() }
)
foreach ($tool in $tools) {
    $command = Get-Command $tool.Command -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        Write-Host "[缺失] $($tool.Name)"
        $missing.Add($tool.Name)
        continue
    }
    if ($tool.Args.Count -eq 0) {
        Write-Host "[已安装] $($tool.Name): $($command.Source)"
        continue
    }
    $output = & $tool.Command @($tool.Args) 2>&1 | Select-Object -First 2
    $text = ($output | Out-String).Trim() -replace '\s+', ' '
    Write-Host "[已安装] $($tool.Name): $text"
}
$startApps = @(Get-StartApps -ErrorAction SilentlyContinue)
foreach ($name in @('Sideloadly', 'Apple Devices', 'iTunes', 'Android Studio', 'Visual Studio Code', '7-Zip')) {
    $found = @($startApps | Where-Object { $_.Name -like "*$name*" })
    if ($found.Count -gt 0) {
        Write-Host "[开始菜单] $name: 已发现"
    } else {
        Write-Host "[开始菜单] $name: 未发现（可能未安装、名称不同或不在开始菜单）"
    }
}
if (Get-Command flutter -ErrorAction SilentlyContinue) {
    Write-Host "`n===== flutter doctor -v ====="
    flutter doctor -v
}
if ($missing.Count -gt 0) {
    Write-Host "`n缺少命令行工具: $($missing -join ', ')"
    exit 1
}
Write-Host "`n命令行工具检查通过；图形应用请以上方开始菜单结果为准。"
exit 0
