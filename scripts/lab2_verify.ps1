[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Set-Location $root

Write-Host "=== 1. Сборка плохого и хорошего образов ==="
docker build -f backend/Dockerfile.bad -t devops-backend:bad backend
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
docker build -f backend/Dockerfile -t devops-backend:good backend
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host ""
Write-Host "=== 2. Сравнение размеров образов ==="
docker images --format "table {{.Repository}}:{{.Tag}}`t{{.Size}}" | Select-String "devops-backend|REPOSITORY"

Write-Host ""
Write-Host "=== 3. Проверка пользователя (whoami) ==="
$badUser = docker run --rm --entrypoint whoami devops-backend:bad
$goodUser = docker run --rm --entrypoint whoami devops-backend:good
Write-Host "Плохой образ:  $badUser"
Write-Host "Хороший образ: $goodUser"

Write-Host ""
Write-Host "=== 4. Замер времени пересборки после правки 1 строки кода ==="
$mainPy = Join-Path $root "backend\main.py"
$origContent = Get-Content -Raw -Encoding UTF8 $mainPy
try {
    Add-Content -Path $mainPy -Value "`nBENCHMARK_TAG = '$(Get-Date -Format 'HHmmss')'" -Encoding UTF8

    $tBad = (Measure-Command {
        docker build -f backend/Dockerfile.bad -t devops-backend:bad backend | Out-Null
    }).TotalSeconds

    $tGood = (Measure-Command {
        docker build -f backend/Dockerfile -t devops-backend:good backend | Out-Null
    }).TotalSeconds

    Write-Host ("Пересборка плохого образа:  {0:N2} сек" -f $tBad)
    Write-Host ("Пересборка хорошего образа: {0:N2} сек" -f $tGood)
} finally {
    [System.IO.File]::WriteAllText($mainPy, $origContent, [System.Text.UTF8Encoding]::new($false))
}

Write-Host ""
Write-Host "=== 5. Запуск docker compose ==="
docker compose up -d --build
Start-Sleep -Seconds 5
docker compose ps

Write-Host ""
Write-Host "=== 6. Проверка работы приложения и персистентности тома БД ==="
$body = '{"title":"Тест тома БД","text":"Должно сохраниться после docker rm"}'
$createResp = $body | curl.exe -sS -X POST http://localhost:8080/api/notes `
    -H "Content-Type: application/json" `
    --data-binary "@-"
Write-Host "Создана запись: $createResp"

$dbContainer = (docker compose ps -q db).Trim()
Write-Host "Удаляем контейнер БД ($dbContainer)..."
docker rm -f $dbContainer | Out-Null
Write-Host "Поднимаем стек заново..."
docker compose up -d
Start-Sleep -Seconds 5

$notesAfter = curl.exe -sS http://localhost:8080/api/notes
Write-Host "Записи после пересоздания БД: $notesAfter"

Write-Host ""
Write-Host "=== 7. Проверка сетевой изоляции (frontend не видит db:5432) ==="
Write-Host "Попытка подключения frontend -> db:5432 (должна завершиться ошибкой):"
docker compose exec -T frontend sh -c "nc -zv -w 2 db 5432" 2>&1 | ForEach-Object { Write-Host "  $_" }
Write-Host "Попытка подключения backend -> db:5432 (должна быть успешной):"
docker compose exec -T backend python -c "import socket; s=socket.create_connection(('db', 5432), 2); print('OK: connected to db:5432'); s.close()"
