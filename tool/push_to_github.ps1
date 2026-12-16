param(
    [string]$RepoUrl = ''
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
Push-Location $root
try {
    $git = (Get-Command git -ErrorAction SilentlyContinue).Source
    if (-not $git) {
        $fallback = 'C:\Program Files\Git\cmd\git.exe'
        if (Test-Path $fallback) { $git = $fallback }
        else { throw 'Git not found. Reopen PowerShell after installing Git.' }
    }

    if (-not (Test-Path '.git')) {
        & $git init -b main
        if ($LASTEXITCODE -ne 0) { throw 'git init failed' }
    }

    $remote = & $git remote get-url origin 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $remote) {
        if (-not $RepoUrl) {
            $RepoUrl = Read-Host 'GitHub empty repository URL (https://github.com/USER/REPO.git)'
        }
        if (-not $RepoUrl) { throw 'Repository URL is required for the first push.' }
        & $git remote add origin $RepoUrl
        if ($LASTEXITCODE -ne 0) { throw 'git remote add failed' }
    } elseif ($RepoUrl) {
        & $git remote set-url origin $RepoUrl
        if ($LASTEXITCODE -ne 0) { throw 'git remote set-url failed' }
    }

    $name = & $git config user.name
    if (-not $name) {
        & $git config user.name 'Private Vault Builder'
    }
    $email = & $git config user.email
    if (-not $email) {
        & $git config user.email 'private-vault-builder@users.noreply.github.com'
    }

    & $git add -A
    if ($LASTEXITCODE -ne 0) { throw 'git add failed' }
    & $git diff --cached --quiet
    if ($LASTEXITCODE -ne 0) {
        & $git commit -m 'chore: prepare unsigned iOS IPA build'
        if ($LASTEXITCODE -ne 0) { throw 'git commit failed' }
    } else {
        Write-Host 'No changes to commit.'
    }

    & $git push -u origin HEAD
    if ($LASTEXITCODE -ne 0) { throw 'git push failed' }
    $remoteUrl = (& $git remote get-url origin).Trim()
    $web = $remoteUrl -replace '^git@github\.com:', 'https://github.com/'
    $web = $web -replace '\.git$', ''
    if ($web -match '^https://github\.com/') {
        $actions = "$web/actions/workflows/ios-unsigned.yml"
        Write-Host "Pushed. Actions page: $actions"
        Start-Process $actions
    } else {
        Write-Host 'Pushed. Open GitHub Actions -> ios-unsigned-ipa -> Run workflow.'
    }
} finally {
    Pop-Location
}
