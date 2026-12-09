param(
    [string]$HostUrl = 'http://localhost:9000',
    [string]$AdminLogin = 'admin',
    [Parameter(Mandatory = $true)][string]$AdminPassword,
    [string]$TokenName = 'agroadmin-local'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$pair = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("${AdminLogin}:${AdminPassword}"))
$headers = @{ Authorization = "Basic $pair" }

$valid = (Invoke-RestMethod -Uri "$HostUrl/api/authentication/validate" -Headers $headers).valid
if (-not $valid) { throw 'Invalid SonarQube admin credentials.' }

try {
    Invoke-RestMethod -Method Post -Uri "$HostUrl/api/user_tokens/revoke?name=$TokenName" -Headers $headers | Out-Null
    Write-Host "Revoked existing token '$TokenName'."
}
catch {
    # Nothing to revoke on a fresh instance.
}

$token = (Invoke-RestMethod -Method Post -Uri "$HostUrl/api/user_tokens/generate?name=$TokenName" -Headers $headers).token
Set-Content -Path (Join-Path $root '.sonarqube-token') -Value $token -NoNewline

Write-Host "Token saved to .sonarqube-token (starts with $($token.Substring(0, 8))...)."
