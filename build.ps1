[CmdletBinding()]
param(
    [ValidateSet('release', 'debug')]
    [string]$Configuration = 'release'
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$engineProject = Join-Path $repoRoot 'windows_engine\windows_engine.csproj'
$flutterProject = Join-Path $repoRoot 'flutter_ui'

Push-Location $repoRoot
try {
    if ($Configuration -eq 'release') {
        dotnet publish $engineProject -c Release
        if ($LASTEXITCODE -ne 0) { throw 'NativeAOT engine publish failed.' }
        $engineBinary = Join-Path $repoRoot 'windows_engine\bin\Release\net10.0\win-x64\publish\windows_engine.exe'
    } else {
        dotnet build $engineProject -c Debug
        if ($LASTEXITCODE -ne 0) { throw 'Engine debug build failed.' }
        $engineBinary = Join-Path $repoRoot 'windows_engine\bin\Debug\net10.0\windows_engine.exe'
    }

    Push-Location $flutterProject
    try {
        flutter pub get
        if ($LASTEXITCODE -ne 0) { throw 'Flutter dependency resolution failed.' }
        flutter build windows "--$Configuration"
        if ($LASTEXITCODE -ne 0) { throw 'Flutter Windows build failed.' }
    } finally {
        Pop-Location
    }

    $configurationFolder = $Configuration.Substring(0,1).ToUpper() + $Configuration.Substring(1)
    $bundle = Join-Path $flutterProject "build\windows\x64\runner\$configurationFolder"
    Copy-Item -LiteralPath $engineBinary -Destination (Join-Path $bundle 'windows_engine.exe') -Force
    Write-Host "Complete bundle: $bundle" -ForegroundColor Green
} finally {
    Pop-Location
}
