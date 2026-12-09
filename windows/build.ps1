# Builds Reelmark for Windows into windows\out\x64.
#
#   .\build.ps1                    build
#   .\build.ps1 -Version 1.2.0     build with that version number
#   .\build.ps1 -Zip               also make dist\Reelmark-<version>-windows-x64.zip
#   .\build.ps1 -Run               build, then start it
#
# Needs the .NET SDK (any recent version; it builds the .NET Framework 4.8 app) and, for bundling the
# Visual C++ runtime, Visual Studio or the Visual Studio Build Tools with the C++ workload.

param(
    [string]$Version = "",
    [switch]$Zip,
    [switch]$Run
)

$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
$project = Join-Path $root "Reelmark\Reelmark.csproj"
$out = Join-Path $root "out\x64"

if (-not $Version) {
    $Version = ([xml](Get-Content $project)).Project.PropertyGroup.Version | Where-Object { $_ } | Select-Object -First 1
}
Write-Host "-> Building Reelmark $Version (x64)"

if (Test-Path $out) { Remove-Item $out -Recurse -Force }
dotnet build $project -c Release -p:Platform=x64 "-p:Version=$Version" -o $out --nologo
if ($LASTEXITCODE -ne 0) { throw "Build failed" }

# ScreenRecorderLib is a mixed C++/.NET library: it needs the Visual C++ runtime. Ship a private copy next to
# Reelmark.exe (Microsoft allows this "app-local" deployment) so people don't have to install anything.
$vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
$crt = $null
if (Test-Path $vswhere) {
    $crt = & $vswhere -latest -products * -find "VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT" |
        Where-Object { $_ -notmatch "onecore|debug" } | Sort-Object | Select-Object -Last 1
}
if ($crt) {
    Write-Host "-> Bundling the Visual C++ runtime from $crt"
    Copy-Item (Join-Path $crt "*.dll") $out
} else {
    Write-Warning "Visual C++ runtime not found; this build needs it installed on the PC (aka.ms/vs/17/release/vc_redist.x64.exe)."
}

# Tidy the output: no debug symbols or XML docs in what users download.
Get-ChildItem $out -Include *.pdb, *.xml -Recurse | Remove-Item -Force

# The licences travel with the app.
$repo = Split-Path $root -Parent
Copy-Item (Join-Path $repo "LICENSE") (Join-Path $out "LICENSE.txt")
Copy-Item (Join-Path $repo "THIRD_PARTY_NOTICES.md") (Join-Path $out "THIRD_PARTY_NOTICES.txt")

Write-Host "OK Built $out\Reelmark.exe"

if ($Zip) {
    $dist = Join-Path (Split-Path $root -Parent) "dist"
    New-Item -ItemType Directory -Force -Path $dist | Out-Null
    $staging = Join-Path $env:TEMP "Reelmark-zip\Reelmark"
    if (Test-Path (Split-Path $staging -Parent)) { Remove-Item (Split-Path $staging -Parent) -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $staging | Out-Null
    Copy-Item (Join-Path $out "*") $staging -Recurse
    $zipPath = Join-Path $dist "Reelmark-$Version-windows-x64.zip"
    if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
    Compress-Archive -Path $staging -DestinationPath $zipPath
    Write-Host "OK Packaged $zipPath"
}

if ($Run) { Start-Process (Join-Path $out "Reelmark.exe") }
