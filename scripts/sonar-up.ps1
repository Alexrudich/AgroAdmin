param(
    [switch]$Scan
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

# Docker Desktop runs on WSL2, where compose `sysctls` are not applied.
# Elasticsearch (inside SonarQube) requires a higher vm.max_map_count.
wsl -d docker-desktop -u root sysctl -w vm.max_map_count=524288 | Out-Null

docker compose -f docker-compose.sonarqube.yml up -d
if ($LASTEXITCODE -ne 0) { throw 'docker compose up failed' }

Write-Host 'Waiting for SonarQube to become ready...'
$deadline = (Get-Date).AddMinutes(4)
do {
    Start-Sleep -Seconds 5
    try {
        $status = (Invoke-RestMethod -Uri 'http://localhost:9000/api/system/status' -TimeoutSec 5).status
    }
    catch {
        $status = 'not-ready'
    }
} while ($status -ne 'UP' -and (Get-Date) -lt $deadline)

if ($status -ne 'UP') {
    docker logs --tail 40 agro_sonarqube
    throw 'SonarQube did not become ready in time.'
}

Write-Host 'SonarQube is ready: http://localhost:9000'

if ($Scan) {
    & "$PSScriptRoot\sonar-scan.ps1"
}
