param(
    [string]$TargetTag = "",
    [string]$BackendImage = "",
    [string]$FrontendImage = "",
    [string]$PostgresPassword = ""
)

$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Set-Location $root

$deployDir = Join-Path $env:USERPROFILE ".devops-labs-deploy"
$historyFile = Join-Path $deployDir "releases.log"
$currentEnvFile = Join-Path $deployDir "current.env"

if (-not (Test-Path $currentEnvFile)) {
    Write-Error "Файл $currentEnvFile не найден — сначала выполните хотя бы один деплой."
    exit 1
}

$cfg = @{}
foreach ($line in Get-Content $currentEnvFile) {
    if ($line -match "^([^=]+)=(.*)$") {
        $cfg[$matches[1]] = $matches[2]
    }
}

if (-not $BackendImage) { $BackendImage = $cfg["BACKEND_IMAGE"] }
if (-not $FrontendImage) { $FrontendImage = $cfg["FRONTEND_IMAGE"] }
if (-not $PostgresPassword) { $PostgresPassword = $env:POSTGRES_PASSWORD }
if (-not $PostgresPassword) {
    Write-Error "Не задан POSTGRES_PASSWORD (передайте параметром или переменной окружения)."
    exit 1
}

$currentTag = $cfg["CURRENT_TAG"]
if (-not $TargetTag) {
    if (-not (Test-Path $historyFile)) {
        Write-Error "Нет истории рабочих релизов в $historyFile"
        exit 1
    }
    $tags = @(Get-Content $historyFile | Where-Object { $_ -and $_.Trim() -ne $currentTag })
    if ($tags.Count -eq 0) {
        Write-Error "Нет предыдущей рабочей версии для отката (текущая: $currentTag)."
        exit 1
    }
    $TargetTag = $tags[-1].Trim()
}

Write-Host "=== Откат с версии $currentTag на версию $TargetTag ==="
$sw = [System.Diagnostics.Stopwatch]::StartNew()

$env:BACKEND_IMAGE = $BackendImage
$env:FRONTEND_IMAGE = $FrontendImage
$env:IMAGE_TAG = $TargetTag
$env:POSTGRES_PASSWORD = $PostgresPassword

docker compose -p devops-prod -f docker-compose.deploy.yml up -d --no-build --pull missing

$healthy = $false
for ($i = 1; $i -le 20; $i++) {
    $code = curl.exe -sS -o NUL -w "%{http_code}" http://localhost:8081/api/health 2>$null
    if ($code -eq "200") {
        $healthy = $true
        break
    }
    Start-Sleep -Seconds 1
}

$sw.Stop()

@"
BACKEND_IMAGE=$BackendImage
FRONTEND_IMAGE=$FrontendImage
CURRENT_TAG=$TargetTag
"@ | Set-Content -Path $currentEnvFile -Encoding UTF8

Write-Host ""
Write-Host "=== Проверка сервиса после отката (curl) ==="
curl.exe -sS -i http://localhost:8081/api/health
Write-Host ""
curl.exe -sS http://localhost:8081/api/notes
Write-Host ""

if (-not $healthy) {
    Write-Error "Сервис не поднялся после отката на $TargetTag!"
    exit 1
}

Write-Host ("Успешный откат на версию {0} занял {1:N2} сек." -f $TargetTag, $sw.Elapsed.TotalSeconds)
