[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Set-Location $root

function Wait-ApiHealthy {
    param([int]$TimeoutSec = 30)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        $code = curl.exe -sS -o NUL -w "%{http_code}" http://localhost:8080/api/health 2>$null
        if ($code -eq "200") {
            return $true
        }
        Start-Sleep -Seconds 1
    }
    return $false
}

Write-Host "=== ЧАСТЬ 1: Самовосстановление ==="
$env:BACKEND_MEM_LIMIT = "256m"
$env:BACKEND_CPU_LIMIT = "0.5"
docker compose -f docker-compose.resilient.yml up -d --build
docker compose -f docker-compose.resilient.yml ps

$dbCid = (docker compose -f docker-compose.resilient.yml ps -q db).Trim()
Write-Host "Проверяем API до падения БД:"
curl.exe -sS http://localhost:8080/api/health
Write-Host ""
docker inspect $dbCid --format "db до падения: RestartCount={{.RestartCount}} StartedAt={{.State.StartedAt}}"

Write-Host "Аварийно гасим PostgreSQL (SIGQUIT -> немедленное падение процесса БД)..."
docker compose -f docker-compose.resilient.yml exec -T db sh -c "kill -QUIT 1" 2>$null
Start-Sleep -Seconds 1
$duringCode = curl.exe -sS -o NUL -w "%{http_code}" http://localhost:8080/api/health 2>$null
Write-Host "HTTP код API во время падения/перезапуска БД: $duringCode"

Write-Host "Ждём автоматического восстановления БД и переподключения бэкенда..."
$ok = Wait-ApiHealthy -TimeoutSec 30
docker inspect $dbCid --format "db после восстановления: RestartCount={{.RestartCount}} StartedAt={{.State.StartedAt}} Health={{.State.Health.Status}}"
docker compose -f docker-compose.resilient.yml ps
if ($ok) {
    Write-Host "Успех! Сайт снова отвечает после автоперезапуска БД:"
    curl.exe -sS http://localhost:8080/api/health
    Write-Host ""
} else {
    Write-Error "Сервис не восстановился за 30 секунд"
}

Write-Host ""
Write-Host "=== ЧАСТЬ 2А: Тесные лимиты (32m RAM, 0.1 CPU) — ловим троттлинг и OOM ==="
$env:BACKEND_MEM_LIMIT = "32m"
$env:BACKEND_CPU_LIMIT = "0.1"
docker compose -f docker-compose.resilient.yml up -d
Wait-ApiHealthy -TimeoutSec 20 | Out-Null

$backendCid = (docker compose -f docker-compose.resilient.yml ps -q backend).Trim()
Write-Host "Снимок docker stats до нагрузки:"
docker stats --no-stream --format "table {{.Name}}`t{{.CPUPerc}}`t{{.MemUsage}}`t{{.MemPerc}}"

Write-Host "Даём CPU-нагрузку (/api/load?steps=300000) и снимаем docker stats + cpu.stat:"
$job = Start-Job {
    for ($i = 0; $i -lt 12; $i++) {
        curl.exe -sS "http://localhost:8080/api/load?steps=300000" | Out-Null
    }
}
Start-Sleep -Seconds 1
docker stats --no-stream --format "table {{.Name}}`t{{.CPUPerc}}`t{{.MemUsage}}`t{{.MemPerc}}"
Wait-Job $job | Out-Null
Remove-Job $job
Write-Host "Статистика CPU throttling внутри контейнера (cgroup cpu.stat):"
docker exec $backendCid grep -E "nr_throttled|throttled_usec" /sys/fs/cgroup/cpu.stat

Write-Host "Провоцируем OOM при лимите 32m (/api/load?mb=40):"
$oomStart = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
$oomCode = curl.exe -sS -o NUL -w "%{http_code}" "http://localhost:8080/api/load?mb=40"
Write-Host "HTTP код при OOM: $oomCode"
Start-Sleep -Seconds 2
docker inspect $backendCid --format "RestartCount={{.RestartCount}}"
Write-Host "События Docker (oom / die 137):"
docker events --since $oomStart --until (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ") --filter "container=$backendCid" --format "{{.Action}} {{.Actor.Attributes.exitCode}}"

Write-Host ""
Write-Host "=== ЧАСТЬ 2Б: Подобранные стабильные лимиты (256m RAM, 0.5 CPU) ==="
$env:BACKEND_MEM_LIMIT = "256m"
$env:BACKEND_CPU_LIMIT = "0.5"
docker compose -f docker-compose.resilient.yml up -d
Wait-ApiHealthy -TimeoutSec 20 | Out-Null

$job2 = Start-Job {
    $good = 0
    for ($i = 0; $i -lt 10; $i++) {
        $c = curl.exe -sS -o NUL -w "%{http_code}" "http://localhost:8080/api/load?mb=40&steps=150000"
        if ($c -eq "200") { $good++ }
    }
    return $good
}
Start-Sleep -Seconds 1
Write-Host "docker stats под нагрузкой на стабильных лимитах:"
docker stats --no-stream --format "table {{.Name}}`t{{.CPUPerc}}`t{{.MemUsage}}`t{{.MemPerc}}"
$okCount = Receive-Job -Job $job2 -Wait
Remove-Job $job2

$backendCid2 = (docker compose -f docker-compose.resilient.yml ps -q backend).Trim()
Write-Host "Успешных запросов: $okCount / 10"
docker inspect $backendCid2 --format "OOMKilled={{.State.OOMKilled}} RestartCount={{.RestartCount}}"
