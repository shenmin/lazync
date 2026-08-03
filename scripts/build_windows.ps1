param(
    [string]$LazarusDir = $env:LAZARUS_DIR,
    [string]$OpenSslBinDir = $env:OPENSSL_BIN_DIR,
    [string]$ClientOutputDir = ""
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($LazarusDir)) {
    foreach ($candidate in @("C:\lazarus", "D:\lazarus")) {
        if (Test-Path -LiteralPath (Join-Path $candidate "lazbuild.exe")) {
            $LazarusDir = $candidate
            break
        }
    }
}

if ([string]::IsNullOrWhiteSpace($LazarusDir)) {
    throw "Lazarus was not found. Set LAZARUS_DIR or pass -LazarusDir."
}

$root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$lazbuild = Join-Path $LazarusDir "lazbuild.exe"
$fpcRoot = Join-Path $LazarusDir "fpc"
$fpc = Get-ChildItem -Path $fpcRoot -Filter "fpc.exe" -Recurse `
    -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -like "*x86_64-win64*" } |
    Sort-Object FullName -Descending |
    Select-Object -First 1 -ExpandProperty FullName

if ([string]::IsNullOrWhiteSpace($fpc) -or
    !(Test-Path -LiteralPath $fpc -PathType Leaf)) {
    throw "The Win64 FPC compiler was not found under $fpcRoot."
}

if (!(Test-Path -LiteralPath $lazbuild -PathType Leaf)) {
    throw "lazbuild was not found: $lazbuild"
}

$buildRoot = Join-Path $root "build\windows"
$buildOverlay = Join-Path $buildRoot "overlay"
$overlayUnits = Join-Path $buildOverlay "units"
$defaultClientOutputDir = Join-Path $buildRoot "client"

if ([string]::IsNullOrWhiteSpace($ClientOutputDir)) {
    $clientOutputDir = $defaultClientOutputDir
}
elseif ([System.IO.Path]::IsPathRooted($ClientOutputDir)) {
    $clientOutputDir = [System.IO.Path]::GetFullPath($ClientOutputDir)
}
else {
    $clientOutputDir = [System.IO.Path]::GetFullPath(
        (Join-Path $root $ClientOutputDir))
}

$clientOutputExe = Join-Path $clientOutputDir "lazync_client.exe"
$overlayDll = Join-Path $buildOverlay "lazync_overlay.dll"

function Invoke-Checked {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments
    )

    & $FilePath @Arguments

    if ($LASTEXITCODE -ne 0) {
        throw "Command failed with exit code ${LASTEXITCODE}: $FilePath $Arguments"
    }
}

function Resolve-OpenSslBinDir {
    param([string]$PreferredPath)

    if (![string]::IsNullOrWhiteSpace($PreferredPath)) {
        $candidates = @($PreferredPath)
    }
    else {
        $candidates = @(
            "C:\Program Files\Git\mingw64\bin",
            "C:\Program Files\OpenSSL-Win64\bin"
        )
    }

    foreach ($candidate in $candidates) {
        if ([string]::IsNullOrWhiteSpace($candidate)) {
            continue
        }

        if ((Test-Path -LiteralPath (Join-Path $candidate "libssl-3-x64.dll")) -and
            (Test-Path -LiteralPath (Join-Path $candidate "libcrypto-3-x64.dll"))) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }

    throw "OpenSSL 3 Win64 was not found. Set OPENSSL_BIN_DIR or pass " +
        "-OpenSslBinDir with libssl-3-x64.dll and libcrypto-3-x64.dll."
}

function Copy-OpenSslRuntime {
    param(
        [Parameter(Mandatory = $true)][string]$SourceDirectory,
        [Parameter(Mandatory = $true)][string]$DestinationDirectory
    )

    foreach ($fileName in @("libssl-3-x64.dll", "libcrypto-3-x64.dll")) {
        Copy-Item -LiteralPath (Join-Path $SourceDirectory $fileName) `
            -Destination (Join-Path $DestinationDirectory $fileName) -Force
    }
}

$openSslRuntimeDir = Resolve-OpenSslBinDir -PreferredPath $OpenSslBinDir
New-Item -ItemType Directory -Force -Path $buildOverlay, $overlayUnits,
    $clientOutputDir | Out-Null

Invoke-Checked "powershell.exe" "-ExecutionPolicy" "Bypass" "-File" `
    "$root\scripts\generate_overlay_icons.ps1" "-OutputDir" $buildOverlay

Invoke-Checked $fpc "-B" "-Fu$root\client\overlay" `
    "-Fu$root\client\src" "-FU$overlayUnits" "-FE$buildOverlay" `
    "$root\client\overlay\lazync_overlay.lpr"

Invoke-Checked $lazbuild "-B" "--no-write-project" `
    "--opt=-o$clientOutputExe" "$root\client\lazync_client.lpi"

Copy-OpenSslRuntime -SourceDirectory $openSslRuntimeDir `
    -DestinationDirectory $clientOutputDir
Copy-Item -LiteralPath "$root\assets\logo\png\lazync-logo-client.png" `
    -Destination (Join-Path $clientOutputDir "lazync-client-logo.png") -Force
Copy-Item -LiteralPath (Join-Path $buildOverlay "lazync-folder.ico") `
    -Destination $clientOutputDir -Force
Copy-Item -LiteralPath $overlayDll -Destination $clientOutputDir -Force

foreach ($name in @(
    "lazync-overlay-synced.ico",
    "lazync-overlay-uploading.ico",
    "lazync-overlay-error.ico"
)) {
    Copy-Item -LiteralPath (Join-Path $buildOverlay $name) `
        -Destination $clientOutputDir -Force
}

foreach ($name in @(
    "register_shell_overlays.ps1",
    "unregister_shell_overlays.ps1"
)) {
    Copy-Item -LiteralPath (Join-Path $root "packaging\windows\$name") `
        -Destination $clientOutputDir -Force
}

Write-Host "Windows client build completed: $clientOutputExe"
