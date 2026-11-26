[CmdletBinding()]
param(
    [string]$LazarusDir = $env:LAZARUS_DIR,
    [string]$OpenSslBinDir = $env:OPENSSL_BIN_DIR,
    [string]$OpenSslLicensePath = $env:OPENSSL_LICENSE_PATH,
    [string]$InnoCompiler = $env:INNO_COMPILER,
    [string]$SignToolPath = $env:WINDOWS_SIGNTOOL,
    [string]$CertificateThumbprint = $env:WINDOWS_CERTIFICATE_THUMBPRINT,
    [string]$TimestampUrl = $env:WINDOWS_TIMESTAMP_URL,
    [switch]$AllowDirty,
    [switch]$SkipBuild
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
. (Join-Path $PSScriptRoot "lib\release_common.ps1")

if ([string]::IsNullOrWhiteSpace($LazarusDir)) {
    $LazarusDir = "D:\lazarus"
}

if ([string]::IsNullOrWhiteSpace($InnoCompiler)) {
    $InnoCompiler = "C:\Program Files (x86)\Inno Setup 6\ISCC.exe"
}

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

function Reset-ReleaseDirectory {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$AllowedRoot
    )

    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $fullAllowedRoot = [System.IO.Path]::GetFullPath($AllowedRoot).TrimEnd('\')
    $allowedPrefix = $fullAllowedRoot + '\'

    if (!$fullPath.StartsWith(
        $allowedPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to reset a directory outside $fullAllowedRoot`: $fullPath"
    }

    if (Test-Path -LiteralPath $fullPath) {
        Remove-Item -LiteralPath $fullPath -Recurse -Force
    }

    New-Item -ItemType Directory -Path $fullPath -Force | Out-Null
    return $fullPath
}

function Resolve-OpenSslRuntimeDirectory {
    param([string]$PreferredPath)

    $candidates = if ([string]::IsNullOrWhiteSpace($PreferredPath)) {
        @(
            "C:\Program Files\Git\mingw64\bin",
            "C:\Program Files\OpenSSL-Win64\bin"
        )
    }
    else {
        @($PreferredPath)
    }

    foreach ($candidate in $candidates) {
        if ([string]::IsNullOrWhiteSpace($candidate)) {
            continue
        }

        if ((Test-Path -LiteralPath (Join-Path $candidate "libssl-3-x64.dll") `
                -PathType Leaf) -and
            (Test-Path -LiteralPath (Join-Path $candidate "libcrypto-3-x64.dll") `
                -PathType Leaf)) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }

    throw "OpenSSL 3 Win64 runtime was not found. Set OPENSSL_BIN_DIR or pass -OpenSslBinDir."
}

function Resolve-OpenSslLicense {
    param(
        [string]$PreferredPath,
        [Parameter(Mandatory = $true)][string]$RuntimeDirectory
    )

    $candidates = @()

    if (![string]::IsNullOrWhiteSpace($PreferredPath)) {
        $candidates += $PreferredPath
    }

    $candidates += @(
        (Join-Path $RuntimeDirectory "..\share\licenses\openssl\LICENSE"),
        (Join-Path $RuntimeDirectory "..\LICENSE.txt"),
        (Join-Path $RuntimeDirectory "..\license.txt"),
        (Join-Path $RuntimeDirectory "..\LICENSE")
    )

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }

    throw "The license belonging to the bundled OpenSSL runtime was not found. Pass -OpenSslLicensePath."
}

function Assert-ReleaseFile {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (!(Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Required release file is missing: $Path"
    }
}

function Assert-BuildInfoMatches {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$ReleaseInfo,
        [Parameter(Mandatory = $true)][string]$Platform
    )

    $values = @{}

    foreach ($line in [System.IO.File]::ReadAllLines($Path)) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            continue
        }

        $separator = $line.IndexOf('=')

        if ($separator -lt 1) {
            throw "Malformed BUILD-INFO line in $Path`: $line"
        }

        $key = $line.Substring(0, $separator)
        $value = $line.Substring($separator + 1)

        if ($values.ContainsKey($key)) {
            throw "Duplicate BUILD-INFO key in $Path`: $key"
        }

        $values[$key] = $value
    }

    $expected = @{
        version = $ReleaseInfo.Version
        build_date = $ReleaseInfo.BuildDate
        commit = $ReleaseInfo.Commit
        dirty = $ReleaseInfo.Dirty.ToString().ToLowerInvariant()
        platform = $Platform
    }

    foreach ($key in $expected.Keys) {
        if (!$values.ContainsKey($key) -or $values[$key] -ne $expected[$key]) {
            throw "BUILD-INFO mismatch for $key in $Path`: expected $($expected[$key]), got $($values[$key])."
        }
    }
}

function Invoke-AuthenticodeSign {
    param([Parameter(Mandatory = $true)][string]$Path)

    if ([string]::IsNullOrWhiteSpace($CertificateThumbprint)) {
        return
    }

    $arguments = @(
        "sign", "/sha1", $CertificateThumbprint.Replace(" ", ""),
        "/fd", "SHA256", "/tr", $TimestampUrl, "/td", "SHA256",
        "/d", "Lazync", $Path
    )
    Invoke-Checked $SignToolPath @arguments

    $signature = Get-AuthenticodeSignature -LiteralPath $Path

    if ($signature.Status -ne [System.Management.Automation.SignatureStatus]::Valid) {
        throw "Authenticode verification failed for $Path`: $($signature.StatusMessage)"
    }
}

# A reused build keeps the date it was built with, so its version still
# matches; a new build uses one date for the whole package.
$packageBuildDate = ""
$existingBuildInfo = Join-Path $root "build\release\windows\work\client\BUILD-INFO"

if ($SkipBuild -and (Test-Path -LiteralPath $existingBuildInfo -PathType Leaf)) {
    $dateLine = @([System.IO.File]::ReadAllLines($existingBuildInfo) |
        Where-Object { $_ -like 'build_date=*' })

    if ($dateLine.Count -eq 1) {
        $packageBuildDate = $dateLine[0].Substring('build_date='.Length)
    }
}

$releaseInfo = Get-LazyncReleaseInfo -Root $root `
    -RequireClean:(-not $AllowDirty) -BuildDate $packageBuildDate
$openSslRuntime = Resolve-OpenSslRuntimeDirectory `
    -PreferredPath $OpenSslBinDir
$openSslLicense = Resolve-OpenSslLicense `
    -PreferredPath $OpenSslLicensePath -RuntimeDirectory $openSslRuntime

if (!(Test-Path -LiteralPath $InnoCompiler -PathType Leaf)) {
    throw "Inno Setup compiler was not found: $InnoCompiler"
}

$signingEnabled = ![string]::IsNullOrWhiteSpace($CertificateThumbprint)

if ($signingEnabled) {
    if ([string]::IsNullOrWhiteSpace($SignToolPath) -or
        !(Test-Path -LiteralPath $SignToolPath -PathType Leaf)) {
        throw "A valid -SignToolPath is required when a certificate thumbprint is supplied."
    }

    if ([string]::IsNullOrWhiteSpace($TimestampUrl) -or
        ![Uri]::IsWellFormedUriString($TimestampUrl, [UriKind]::Absolute)) {
        throw "An absolute RFC 3161 -TimestampUrl is required for signed releases."
    }
}
elseif (![string]::IsNullOrWhiteSpace($SignToolPath) -or
    ![string]::IsNullOrWhiteSpace($TimestampUrl)) {
    throw "Signing parameters are incomplete. Supply the tool, certificate thumbprint, and timestamp URL together."
}

$releaseRoot = Join-Path $root "build\release\windows"
$workRoot = Join-Path $releaseRoot "work"
$clientBuild = Join-Path $workRoot "client"
$stageRoot = Join-Path $releaseRoot "stage"
$installerRoot = Join-Path $releaseRoot "installer"
New-Item -ItemType Directory -Path $releaseRoot -Force | Out-Null

if (!$SkipBuild) {
    $workRoot = Reset-ReleaseDirectory -Path $workRoot `
        -AllowedRoot $releaseRoot
    $clientBuild = Join-Path $workRoot "client"
    $buildParameters = @{
        LazarusDir = $LazarusDir
        OpenSslBinDir = $openSslRuntime
        ClientOutputDir = $clientBuild
    }

    if (!$AllowDirty) {
        $buildParameters.RequireClean = $true
    }

    $previousBuildDate = $env:LAZYNC_BUILD_DATE
    $env:LAZYNC_BUILD_DATE = $releaseInfo.BuildDate

    try {
        & (Join-Path $PSScriptRoot "build_windows.ps1") @buildParameters
    }
    finally {
        $env:LAZYNC_BUILD_DATE = $previousBuildDate
    }
}

Assert-ReleaseFile (Join-Path $clientBuild "lazync_client.exe")
Assert-ReleaseFile (Join-Path $clientBuild "lazync_overlay.dll")
$clientBuildInfo = Join-Path $clientBuild "BUILD-INFO"
Assert-ReleaseFile $clientBuildInfo
Assert-BuildInfoMatches -Path $clientBuildInfo -ReleaseInfo $releaseInfo `
    -Platform "windows-x64"

$stageRoot = Reset-ReleaseDirectory -Path $stageRoot `
    -AllowedRoot $releaseRoot
$installerRoot = Reset-ReleaseDirectory -Path $installerRoot `
    -AllowedRoot $releaseRoot
Copy-Item -Path (Join-Path $clientBuild "*") `
    -Destination $stageRoot -Recurse -Force

$licensesRoot = Join-Path $stageRoot "licenses"
New-Item -ItemType Directory -Path $licensesRoot -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $root "LICENSE") `
    -Destination (Join-Path $stageRoot "LICENSE") -Force
Copy-Item -LiteralPath (Join-Path $root "README.md") `
    -Destination (Join-Path $stageRoot "README.md") -Force
Copy-Item -LiteralPath (Join-Path $root "README.CN.md") `
    -Destination (Join-Path $stageRoot "README.CN.md") -Force
Copy-Item -LiteralPath `
    (Join-Path $root "packaging\windows\THIRD_PARTY-NOTICES.txt") `
    -Destination (Join-Path $stageRoot "THIRD_PARTY-NOTICES.txt") -Force
Copy-Item -LiteralPath $openSslLicense `
    -Destination (Join-Path $licensesRoot "OpenSSL.txt") -Force
Copy-Item -LiteralPath (Join-Path $root "third_party\synapse\README.md") `
    -Destination (Join-Path $licensesRoot "Synapse.txt") -Force

$requiredStageFiles = @(
    "lazync_client.exe",
    "lazync_overlay.dll",
    "libssl-3-x64.dll",
    "libcrypto-3-x64.dll",
    "register_shell_overlays.ps1",
    "unregister_shell_overlays.ps1",
    "BUILD-INFO",
    "LICENSE",
    "THIRD_PARTY-NOTICES.txt",
    "licenses\OpenSSL.txt",
    "licenses\Synapse.txt"
)

foreach ($relativePath in $requiredStageFiles) {
    Assert-ReleaseFile (Join-Path $stageRoot $relativePath)
}

$clientExe = Join-Path $stageRoot "lazync_client.exe"
$overlayDll = Join-Path $stageRoot "lazync_overlay.dll"

foreach ($versionedFile in @($clientExe, $overlayDll)) {
    $versionInfo = (Get-Item -LiteralPath $versionedFile).VersionInfo

    if ($versionInfo.ProductVersion -ne $releaseInfo.Version) {
        throw "Version metadata mismatch in $versionedFile`: expected $($releaseInfo.Version), got $($versionInfo.ProductVersion)."
    }
}

Invoke-AuthenticodeSign -Path $clientExe
Invoke-AuthenticodeSign -Path $overlayDll

$portableName = "lazync-client-$($releaseInfo.Version)-windows-x64-portable.zip"
$portablePath = Join-Path $releaseRoot $portableName

# Dated pre-release versions give each build its own name, so remove the
# packages of earlier builds instead of letting them accumulate beside it.
Get-ChildItem -LiteralPath $releaseRoot -File `
    -Filter "lazync-client-*-windows-x64-portable.zip" |
    Remove-Item -Force

Compress-Archive -Path (Join-Path $stageRoot "*") `
    -DestinationPath $portablePath -CompressionLevel Optimal

$innoSourceRoot = Join-Path $workRoot "inno-source"
$innoSourcePath = Join-Path $innoSourceRoot "lazync.iss"
$innoRepositorySource = Join-Path $root "packaging\windows\lazync.iss"
$chineseLanguageFile = (Resolve-Path -LiteralPath `
    (Join-Path $root "packaging\windows\languages\ChineseSimplified.isl")).Path
New-Item -ItemType Directory -Path $innoSourceRoot -Force | Out-Null
$innoContent = [System.IO.File]::ReadAllText(
    $innoRepositorySource,
    [System.Text.UTF8Encoding]::new($false))
# ISCC uses the active ANSI code page for a source file without a BOM.
[System.IO.File]::WriteAllText(
    $innoSourcePath,
    $innoContent,
    [System.Text.UTF8Encoding]::new($true))

$innoArguments = @(
    "/DAppVersion=$($releaseInfo.Version)",
    "/DAppNumericVersion=$($releaseInfo.NumericVersion)",
    "/DStageDir=$stageRoot",
    "/DRepositoryRoot=$root",
    "/DInstallerOutputDir=$installerRoot",
    "/DChineseLanguageFile=$chineseLanguageFile"
)

if ($signingEnabled) {
    $cleanThumbprint = $CertificateThumbprint.Replace(" ", "")
    $innoSignCommand = '$q' + $SignToolPath + '$q sign /sha1 ' +
        $cleanThumbprint + ' /fd SHA256 /tr $q' + $TimestampUrl +
        '$q /td SHA256 /d $qLazync$q $f'
    $innoArguments += "/Slazync=$innoSignCommand"
    $innoArguments += "/DSignToolName=lazync"
}

$innoArguments += $innoSourcePath
Invoke-Checked $InnoCompiler @innoArguments

$installerName = "lazync-client-$($releaseInfo.Version)-windows-x64-setup.exe"
$installerPath = Join-Path $installerRoot $installerName
Assert-ReleaseFile $installerPath
$installerVersionInfo = (Get-Item -LiteralPath $installerPath).VersionInfo
$installerFileVersion = $installerVersionInfo.FileVersionRaw.ToString()
$installerProductVersion = $installerVersionInfo.ProductVersion.Trim()

if (($installerFileVersion -ne $releaseInfo.NumericVersion) -or
    ($installerProductVersion -ne $releaseInfo.Version)) {
    throw "Installer version metadata mismatch: expected $($releaseInfo.NumericVersion) / $($releaseInfo.Version), got $installerFileVersion / $installerProductVersion."
}

if ($signingEnabled) {
    $installerSignature = Get-AuthenticodeSignature -LiteralPath $installerPath

    if ($installerSignature.Status -ne
        [System.Management.Automation.SignatureStatus]::Valid) {
        throw "Installer signature verification failed: $($installerSignature.StatusMessage)"
    }
}

$checksumPath = Join-Path $releaseRoot "SHA256SUMS.txt"
$checksumArtifacts = @(
    [pscustomobject]@{
        Path = $portablePath
        RelativePath = $portableName
    },
    [pscustomobject]@{
        Path = $installerPath
        RelativePath = "installer/$installerName"
    }
)
$checksumLines = foreach ($artifact in $checksumArtifacts) {
    $hash = Get-FileHash -LiteralPath $artifact.Path -Algorithm SHA256
    "{0}  {1}" -f $hash.Hash.ToLowerInvariant(),
        $artifact.RelativePath
}
[System.IO.File]::WriteAllText(
    $checksumPath,
    (($checksumLines -join "`n") + "`n"),
    [System.Text.UTF8Encoding]::new($false))

Write-Host "Windows release package completed."
Write-Host "Version: $($releaseInfo.Version) ($($releaseInfo.ShortCommit))"
Write-Host "Portable: $portablePath"
Write-Host "Installer: $installerPath"
Write-Host "Checksums: $checksumPath"

if (!$signingEnabled) {
    Write-Warning "The Windows binaries and installer are unsigned development artifacts."
}
