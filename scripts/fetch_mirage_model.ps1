$ErrorActionPreference = "Stop"
$env:CACTUS_TELEMETRY = "0"
$env:DO_NOT_TRACK = "1"

$TargetDir = Join-Path $PSScriptRoot "..\mobile\assets\models"
New-Item -ItemType Directory -Force -Path $TargetDir | Out-Null
$TargetFile = Join-Path $TargetDir "mirage.cact"

$ModelUrl = if ($env:MIRAGE_MODEL_URL) { $env:MIRAGE_MODEL_URL } else { "https://huggingface.co/Cactus-Compute/mirage/resolve/main/mirage.cact" }

Write-Host "Downloading mirage.cact (CACTUS_TELEMETRY=0) from $ModelUrl ..."
Invoke-WebRequest -Uri $ModelUrl -OutFile $TargetFile
Write-Host "Saved to $TargetFile"
