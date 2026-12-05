<#
.SYNOPSIS
  Compila el archivo .apk instalable de Age of Realms (Android Release)
  y lo copia a dist/AgeOfRealms-v1.0.0.apk para compartirlo facilmente.
.EXAMPLE
  .\scripts\build_apk.ps1
  .\scripts\build_apk.ps1 -ServerUrl "wss://tu-servidor.onrender.com"
#>
param(
    [string]$ServerUrl = "",
    [switch]$SplitPerAbi
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$AppDir = Join-Path $RepoRoot "app"
$DistDir = Join-Path $RepoRoot "dist"

Write-Host "=== Age of Realms: Compilador de APK Android ===" -ForegroundColor Yellow

# Verificar Flutter
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Write-Error "Flutter no esta instalado o no esta en el PATH. Instala Flutter SDK y reintenta."
    exit 1
}

Push-Location $AppDir
try {
    Write-Host "[1/4] Instalando dependencias de Flutter..." -ForegroundColor Cyan
    flutter pub get

    Write-Host "[2/4] Ejecutando pruebas unitarias del motor RTS..." -ForegroundColor Cyan
    flutter test

    Write-Host "[3/4] Compilando APK Release para Android..." -ForegroundColor Cyan
    $buildArgs = @("build", "apk", "--release")
    if ($SplitPerAbi) {
        $buildArgs += "--split-per-abi"
    }
    if ($ServerUrl -ne "") {
        $buildArgs += "--dart-define=DEFAULT_SERVER_URL=$ServerUrl"
    }

    & flutter @buildArgs
    if ($LASTEXITCODE -ne 0) {
        throw "Fallo la compilacion del APK. Ejecuta 'flutter doctor' para verificar Android SDK y JDK 17."
    }

    Write-Host "[4/4] Copiando APK a carpeta dist/..." -ForegroundColor Cyan
    New-Item -ItemType Directory -Force -Path $DistDir | Out-Null

    if ($SplitPerAbi) {
        $apks = Get-ChildItem "build\app\outputs\flutter-apk\app-*-release.apk"
        foreach ($apk in $apks) {
            $dest = Join-Path $DistDir ("AgeOfRealms-" + $apk.Name)
            Copy-Item $apk.FullName $dest -Force
            Write-Host "  -> Generado: $dest" -ForegroundColor Green
        }
    } else {
        $src = "build\app\outputs\flutter-apk\app-release.apk"
        $dest = Join-Path $DistDir "AgeOfRealms-v1.0.0.apk"
        Copy-Item $src $dest -Force
        Write-Host "  -> APK listo para compartir: $dest" -ForegroundColor Green
    }
} finally {
    Pop-Location
}
