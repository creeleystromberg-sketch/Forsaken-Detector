# publish.ps1 — commit, push, print a cache-busted loadstring
param([string]$Message = "update")

$ErrorActionPreference = "Continue"
Set-Location -LiteralPath $PSScriptRoot

$owner = "creeleystromberg-sketch"
$repo  = "Forsaken-Detector"
$file  = "GiftDetector.lua"

git add -A
if (git diff --cached --quiet) {
    Write-Host "nothing to commit" -ForegroundColor DarkGray
} else {
    git commit -q -m $Message
    Write-Host "committed: $Message" -ForegroundColor DarkGray
}

git push 2>&1 | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Host "push failed" -ForegroundColor Red
    exit 1
}

$v   = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$raw = "https://raw.githubusercontent.com/$owner/$repo/main/$file"
$pg  = "https://$owner.github.io/$repo/$file"

Write-Host ""
Write-Host "pushed" -ForegroundColor Green
Write-Host ""
Write-Host "raw (no cache):" -ForegroundColor Cyan
Write-Host ('  loadstring(game:HttpGet("{0}?v={1}"))()' -f $raw, $v)
Write-Host ""
Write-Host "pages (no cache):" -ForegroundColor Cyan
Write-Host ('  loadstring(game:HttpGet("{0}?v={1}"))()' -f $pg, $v)
