$ErrorActionPreference = "Stop"
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$certDir = Join-Path $dir "certs"

if (-not (Test-Path $certDir)) {
    New-Item -ItemType Directory -Path $certDir | Out-Null
}

$tmpConf = Join-Path $certDir "openssl_tmp.cnf"
@"
[req]
distinguished_name = req_distinguished_name
x509_extensions = v3_req
prompt = no

[req_distinguished_name]
CN = app.local

[v3_req]
subjectAltName = @alt_names

[alt_names]
DNS.1 = app.local
DNS.2 = other.local
DNS.3 = localhost
IP.1 = 127.0.0.1
"@ | Set-Content -Path $tmpConf -Encoding ASCII

Write-Host "1. Генерация самоподписанного SSL-сертификата..."
openssl req -x509 -nodes -days 365 -newkey rsa:2048 `
    -config $tmpConf `
    -keyout (Join-Path $certDir "server.key") `
    -out (Join-Path $certDir "server.crt")

Remove-Item -Force $tmpConf

Write-Host "2. Создание .htpasswd (логин: admin, пароль: admin123)..."
$hash = openssl passwd -apr1 admin123
Set-Content -Path (Join-Path $dir ".htpasswd") -Value "admin:$hash" -NoNewline -Encoding ASCII

Write-Host "Готово! Файлы созданы:"
Get-ChildItem $certDir | Select-Object Name, Length
Get-Item (Join-Path $dir ".htpasswd") | Select-Object Name, Length
