param(
    [string]$SourceDirectory = $PSScriptRoot,
    [switch]$Elevated,
    [string]$ResultFile = ""
)

$ErrorActionPreference = "Stop"

trap {
    if ($Elevated -and ![string]::IsNullOrWhiteSpace($ResultFile)) {
        ($_ | Out-String).Trim() | Set-Content -LiteralPath $ResultFile
    }
    else {
        Write-Error -ErrorRecord $_
    }

    exit 1
}

function Test-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    return $principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Copy-FileIfChanged {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination
    )

    if (Test-Path -LiteralPath $Destination -PathType Leaf) {
        $sourceHash = (Get-FileHash -LiteralPath $Source -Algorithm SHA256).Hash
        $destinationHash = (Get-FileHash -LiteralPath $Destination `
            -Algorithm SHA256).Hash

        if ($sourceHash -eq $destinationHash) {
            return
        }
    }

    Copy-Item -LiteralPath $Source -Destination $Destination -Force
}

$resolvedSource = [System.IO.Path]::GetFullPath($SourceDirectory)

if (!(Test-Administrator)) {
    if ($Elevated) {
        throw "Administrator privileges are required to register Explorer overlays."
    }

    $resultPath = Join-Path ([System.IO.Path]::GetTempPath()) `
        ("lazync-overlay-register-{0}.txt" -f [Guid]::NewGuid().ToString("N"))
    $argumentList = @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-File", ('"{0}"' -f $PSCommandPath),
        "-SourceDirectory", ('"{0}"' -f $resolvedSource),
        "-ResultFile", ('"{0}"' -f $resultPath),
        "-Elevated"
    )
    $process = Start-Process -FilePath "powershell.exe" `
        -ArgumentList $argumentList -Verb RunAs -Wait -PassThru `
        -WindowStyle Hidden

    if ($process.ExitCode -ne 0) {
        $failureDetail = ""
        if (Test-Path -LiteralPath $resultPath -PathType Leaf) {
            $failureDetail = (Get-Content -LiteralPath $resultPath -Raw).Trim()
        }
        Remove-Item -LiteralPath $resultPath -Force -ErrorAction SilentlyContinue

        if (![string]::IsNullOrWhiteSpace($failureDetail)) {
            throw "Explorer overlay registration failed: $failureDetail"
        }

        throw "Explorer overlay registration failed with exit code $($process.ExitCode)."
    }

    Remove-Item -LiteralPath $resultPath -Force -ErrorAction SilentlyContinue

    Write-Host "Lazync Explorer overlays were registered."
    Write-Host "Sign out and back in if the badges do not appear immediately."
    exit 0
}

$requiredFiles = @(
    "lazync_overlay.dll",
    "lazync-overlay-synced.ico",
    "lazync-overlay-uploading.ico",
    "lazync-overlay-error.ico"
)

foreach ($fileName in $requiredFiles) {
    $sourcePath = Join-Path $resolvedSource $fileName

    if (!(Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
        throw "Required shell overlay file is missing: $sourcePath"
    }
}

$sourceDll = Join-Path $resolvedSource "lazync_overlay.dll"
$payloadFingerprint = ($requiredFiles | ForEach-Object {
    $payloadPath = Join-Path $resolvedSource $_
    $payloadHash = (Get-FileHash -LiteralPath $payloadPath `
        -Algorithm SHA256).Hash
    "$_=$payloadHash"
}) -join "`n"
$sha256 = [System.Security.Cryptography.SHA256]::Create()
try {
    $versionBytes = $sha256.ComputeHash(
        [System.Text.Encoding]::UTF8.GetBytes($payloadFingerprint))
    $versionHash = ($versionBytes | ForEach-Object {
        $_.ToString("x2")
    }) -join ""
}
finally {
    $sha256.Dispose()
}
$versionId = $versionHash.Substring(0, 16)
$installRoot = Join-Path $env:ProgramFiles "Lazync\ShellExtension"
$installDirectory = Join-Path $installRoot $versionId
[System.IO.Directory]::CreateDirectory($installDirectory) | Out-Null

foreach ($fileName in $requiredFiles) {
    Copy-FileIfChanged -Source (Join-Path $resolvedSource $fileName) `
        -Destination (Join-Path $installDirectory $fileName)
}

# Explorer can retain the previously registered DLL until the Windows session
# ends. Refresh only the icon resources in older Lazync-owned directories so
# that the loaded handler adopts the new artwork without replacing its DLL.
$iconFiles = $requiredFiles | Where-Object { $_ -like "*.ico" }
$installedVersions = Get-ChildItem -LiteralPath $installRoot -Directory `
    -ErrorAction SilentlyContinue
foreach ($installedVersion in $installedVersions) {
    if ($installedVersion.FullName -eq $installDirectory) {
        continue
    }

    foreach ($fileName in $iconFiles) {
        $existingIcon = Join-Path $installedVersion.FullName $fileName

        if (Test-Path -LiteralPath $existingIcon -PathType Leaf) {
            Copy-FileIfChanged -Source (Join-Path $resolvedSource $fileName) `
                -Destination $existingIcon
        }
    }
}

$installedDll = Join-Path $installDirectory "lazync_overlay.dll"
$regsvr32 = Join-Path $env:SystemRoot "System32\regsvr32.exe"
$registrationArguments = @(
    "/s",
    ('"{0}"' -f $installedDll)
)
$registrationProcess = Start-Process -FilePath $regsvr32 `
    -ArgumentList $registrationArguments -Wait -PassThru `
    -WindowStyle Hidden

if ($registrationProcess.ExitCode -ne 0) {
    throw "regsvr32 failed with exit code $($registrationProcess.ExitCode)."
}

Write-Host "Lazync Explorer overlays were registered from: $installedDll"
Write-Host "Sign out and back in if the badges do not appear immediately."

if ($Elevated -and ![string]::IsNullOrWhiteSpace($ResultFile)) {
    "OK" | Set-Content -LiteralPath $ResultFile
}
