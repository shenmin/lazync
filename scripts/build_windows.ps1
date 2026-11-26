param(
    [string]$LazarusDir = $env:LAZARUS_DIR,
    [string]$OpenSslBinDir = $env:OPENSSL_BIN_DIR,
    [string]$ClientOutputDir = "",
    [switch]$RequireClean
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
. (Join-Path $PSScriptRoot "lib\release_common.ps1")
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
$generatedRoot = Join-Path $buildRoot "generated"
$generatedWindows = Join-Path $generatedRoot "windows"
$versionInclude = Join-Path $generatedRoot "nc_build_version.inc"
$clientVersionResource = Join-Path $generatedWindows `
    "lazync_client_version.res"
$overlayVersionResource = Join-Path $generatedWindows `
    "lazync_overlay_version.res"
$windres = Join-Path (Split-Path -Parent $fpc) "windres.exe"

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

# Version metadata comes from VERSION and the Git commit, as in official
# releases; scripts/package_windows.ps1 checks it before packaging.
$releaseInfo = Get-LazyncReleaseInfo -Root $root -RequireClean:$RequireClean
Write-LazyncPascalVersionInclude -ReleaseInfo $releaseInfo `
    -OutputPath $versionInclude
Write-LazyncWindowsVersionResource -ReleaseInfo $releaseInfo `
    -FileType Application -OriginalFileName "lazync_client.exe" `
    -Description "Lazync Windows Client" `
    -ResourcePath $clientVersionResource -WindresPath $windres
Write-LazyncWindowsVersionResource -ReleaseInfo $releaseInfo `
    -FileType Dll -OriginalFileName "lazync_overlay.dll" `
    -Description "Lazync Explorer Status Overlay" `
    -ResourcePath $overlayVersionResource -WindresPath $windres
Write-LazyncPascalResourceInclude -ResourcePath $clientVersionResource `
    -OutputPath (Join-Path $generatedWindows "lazync_client_version_resource.inc")
Write-LazyncPascalResourceInclude -ResourcePath $overlayVersionResource `
    -OutputPath (Join-Path $generatedWindows "lazync_overlay_version_resource.inc")
Write-LazyncBuildInfo -ReleaseInfo $releaseInfo `
    -OutputPath (Join-Path $generatedRoot "BUILD-INFO") `
    -Platform "windows-x64"

New-Item -ItemType Directory -Force -Path $buildOverlay, $overlayUnits,
    $clientOutputDir | Out-Null
$releaseOptions = @("-dNC_RELEASE_BUILD", "-Fi$generatedRoot",
    "-Fi$generatedWindows")

Invoke-Checked "powershell.exe" "-NoLogo" "-NoProfile" "-NonInteractive" "-WindowStyle" "Hidden" "-ExecutionPolicy" "Bypass" "-File" `
    "$root\scripts\generate_overlay_icons.ps1" "-OutputDir" $buildOverlay

Invoke-Checked $fpc "-B" "-O2" "-Xs" @releaseOptions `
    "-Fu$root\client\overlay" `
    "-Fu$root\client\src" "-FU$overlayUnits" "-FE$buildOverlay" `
    "$root\client\overlay\lazync_overlay.lpr"

# Name the Lazarus tree and compiler explicitly: a fresh build machine has
# no Lazarus user configuration yet.
$lazbuildArguments = @("-B", "--no-write-project",
    "--lazarusdir=$LazarusDir", "--compiler=$fpc", "--opt=-O2",
    "--opt=-Xs") + @($releaseOptions | ForEach-Object { "--opt=$_" }) +
    @("--opt=-o$clientOutputExe", "$root\client\lazync_client.lpi")
Invoke-Checked $lazbuild @lazbuildArguments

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

Copy-Item -LiteralPath (Join-Path $generatedRoot "BUILD-INFO") `
    -Destination $clientOutputDir -Force

Write-Host "Windows client build completed: $clientOutputExe"
Write-Host "Version: $($releaseInfo.Version) ($($releaseInfo.ShortCommit))"
