# Builds the release app and its installer: build\installer\FileMover-Setup-<version>.exe
$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot

$match = Select-String -Path (Join-Path $project 'pubspec.yaml') -Pattern '^version:\s*(\d+\.\d+\.\d+)'
if (-not $match) { throw 'No version found in pubspec.yaml.' }
$version = $match.Matches[0].Groups[1].Value

$compiler = @("$env:ProgramFiles\Inno Setup 7\ISCC.exe", "${env:ProgramFiles(x86)}\Inno Setup 7\ISCC.exe",
    "$env:LOCALAPPDATA\Programs\Inno Setup 7\ISCC.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $compiler) { throw 'Inno Setup 7 was not found. Install it from https://jrsoftware.org/isdl.php' }

# Start clean so the installer never picks up files from an older build.
$release = Join-Path $project 'build\windows\x64\runner\Release'
if (Test-Path $release) { Remove-Item $release -Recurse -Force }

Push-Location $project
try {
    flutter build windows --release
    if ($LASTEXITCODE -ne 0) { throw 'The Flutter build failed.' }
} finally { Pop-Location }

foreach ($file in 'filemover.exe', 'flutter_windows.dll', 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
    if (-not (Test-Path (Join-Path $release $file))) { throw "The release build is missing $file." }
}

& $compiler /Qp "/DAppVersion=$version" (Join-Path $PSScriptRoot 'filemover.iss')
if ($LASTEXITCODE -ne 0) { throw 'The installer build failed.' }
Write-Host "Created $(Join-Path $project "build\installer\FileMover-Setup-$version.exe")"
