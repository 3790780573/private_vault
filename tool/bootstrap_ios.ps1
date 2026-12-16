$ErrorActionPreference = 'Stop'
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    throw '未找到 Flutter，请先安装并打开新的终端。'
}
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$temp = Join-Path ([IO.Path]::GetTempPath()) ('private_vault_scaffold_' + [guid]::NewGuid().ToString('N'))
try {
    & flutter create --platforms=ios --org com.yourname --project-name private_vault $temp
    if ($LASTEXITCODE -ne 0) { throw 'flutter create 失败' }
    $source = Join-Path $temp 'ios'
    $dest = Join-Path $root 'ios'
    $copied = 0
    $kept = 0
    Get-ChildItem $source -Recurse -File -Force | ForEach-Object {
        $relative = $_.FullName.Substring($source.Length).TrimStart('\', '/')
        $target = Join-Path $dest $relative
        if (Test-Path $target) {
            $kept++
            return
        }
        $parent = Split-Path $target
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
        Copy-Item -LiteralPath $_.FullName -Destination $target
        $copied++
    }
    Write-Host "已复制 $copied 个缺失的 iOS 模板文件，保留已有 $kept 个文件。"
    Write-Host '接下来在 Mac 上运行：ruby tool/register_swift_sources.rb'
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
