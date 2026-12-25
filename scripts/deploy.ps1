param(
    [Parameter(Mandatory = $true)][string]$BackendImage,
    [Parameter(Mandatory = $true)][string]$FrontendImage,
    [Parameter(Mandatory = $true)][string]$Tag,
    [Parameter(Mandatory = $true)][string]$PostgresPassword
)

$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Set-Location $root

$deployDir = Join-Path $env:USERPROFILE ".devops-labs-deploy"
if (-not (Test-Path $deployDir)) {
    New-Item -ItemType Directory -Path $deployDir | Out-Null
}

$env:BACKEND_IMAGE = $BackendImage
$env:FRONTEND_IMAGE = $FrontendImage
$env:IMAGE_TAG = $Tag
$env:POSTGRES_PASSWORD = $PostgresPassword

Write-Host "=== Деплой версии $Tag ==="
docker compose -p devops-prod -f docker-compose.deploy.yml pull
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
docker compose -p devops-prod -f docker-compose.deploy.yml up -d
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

@"
BACKEND_IMAGE=$BackendImage
FRONTEND_IMAGE=$FrontendImage
CURRENT_TAG=$Tag
"@ | Set-Content -Path (Join-Path $deployDir "current.env") -Encoding UTF8

Write-Host "Ждём готовности сервиса на http://localhost:8081/api/health ..."
$healthy = $false
for ($i = 1; $i -le 15; $i++) {
    $code = curl.exe -sS -o NUL -w "%{http_code}" http://localhost:8081/api/health 2>$null
    if ($code -eq "200") {
        $healthy = $true
        break
    }
    Start-Sleep -Seconds 2
}

Write-Host "=== Проверка живого сервиса (curl) ==="
curl.exe -sS -i http://localhost:8081/api/health
Write-Host ""
curl.exe -sS http://localhost:8081/api/notes
Write-Host ""

if (-not $healthy) {
    Write-Error "Деплой версии $Tag завершился с ошибкой: /api/health не вернул 200 OK!"
    exit 1
}

$historyFile = Join-Path $deployDir "releases.log"
Add-Content -Path $historyFile -Value $Tag -Encoding UTF8

Write-Host "Деплой версии $Tag успешно завершён!"
