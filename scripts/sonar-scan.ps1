param(
    [string]$Token = $env:SONAR_TOKEN,
    [string]$HostUrl = 'http://localhost:9000',
    [string]$ProjectKey = 'AgroAdmin',
    [string]$Configuration = 'Debug'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

if (-not $Token) {
    $tokenFile = Join-Path $root '.sonarqube-token'
    if (Test-Path $tokenFile) {
        $Token = (Get-Content $tokenFile -Raw).Trim()
    }
}

if (-not $Token) {
    throw 'No SonarQube token found. Run scripts/sonar-init.ps1 or set the SONAR_TOKEN environment variable.'
}

dotnet sonarscanner begin /k:"$ProjectKey" /n:"AgroAdmin" /s:"$root\SonarQube.Analysis.xml" /d:sonar.host.url="$HostUrl" /d:sonar.token="$Token"
if ($LASTEXITCODE -ne 0) { throw 'sonarscanner begin failed' }

dotnet build AgroAdmin.slnx -c $Configuration --no-incremental
if ($LASTEXITCODE -ne 0) { throw 'dotnet build failed' }

dotnet sonarscanner end /d:sonar.token="$Token"
if ($LASTEXITCODE -ne 0) { throw 'sonarscanner end failed' }

Write-Host "Analysis complete: $HostUrl/dashboard?id=$ProjectKey"
