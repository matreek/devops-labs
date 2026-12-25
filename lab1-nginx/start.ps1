$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $dir

if (-not (Test-Path (Join-Path $dir "certs\server.crt"))) {
    & (Join-Path $dir "setup.ps1")
}

docker rm -f lab1-nginx 2>$null | Out-Null

docker run -d --name lab1-nginx `
    --add-host=host.docker.internal:host-gateway `
    -p 80:80 `
    -p 443:443 `
    -v "${dir}\nginx.conf:/etc/nginx/nginx.conf:ro" `
    -v "${dir}\certs:/etc/nginx/certs:ro" `
    -v "${dir}\.htpasswd:/etc/nginx/.htpasswd:ro" `
    -v "${root}\frontend:/var/www/frontend:ro" `
    -v "${dir}\docs:/var/www/docs:ro" `
    -v "${dir}\admin:/var/www/admin:ro" `
    -v "${dir}\vhost2:/var/www/vhost2:ro" `
    -v "${dir}\error_pages:/var/www/error_pages:ro" `
    nginx:1.27.4-alpine

Write-Host "nginx запущен (контейнер lab1-nginx, порты 80 и 443)."
