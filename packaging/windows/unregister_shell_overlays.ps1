param(
    [switch]$Elevated
)

$ErrorActionPreference = "Stop"

function Test-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    return $principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (!(Test-Administrator)) {
    if ($Elevated) {
        throw "Administrator privileges are required to unregister Explorer overlays."
    }

    $argumentList = @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-File", ('"{0}"' -f $PSCommandPath),
        "-Elevated"
    )
    $process = Start-Process -FilePath "powershell.exe" `
        -ArgumentList $argumentList -Verb RunAs -Wait -PassThru `
        -WindowStyle Hidden

    if ($process.ExitCode -ne 0) {
        throw "Explorer overlay removal failed with exit code $($process.ExitCode)."
    }

    Write-Host "Lazync Explorer overlays were unregistered."
    Write-Host "Sign out and back in if cached badges remain visible."
    exit 0
}

$classId = "{6A7F5A2B-07D7-4B3D-9D0D-9D9A4C9B3E11}"
$classPath = "Registry::HKEY_LOCAL_MACHINE\Software\Classes\CLSID\$classId\InprocServer32"

if (!(Test-Path -LiteralPath $classPath)) {
    Write-Host "Lazync Explorer overlays are not registered."
    exit 0
}

$registeredDll = (Get-Item -LiteralPath $classPath).GetValue("")

if ([string]::IsNullOrWhiteSpace($registeredDll) -or
    !(Test-Path -LiteralPath $registeredDll -PathType Leaf)) {
    throw "The registered Lazync overlay DLL is missing: $registeredDll"
}

$regsvr32 = Join-Path $env:SystemRoot "System32\regsvr32.exe"
$unregistrationArguments = @(
    "/u",
    "/s",
    ('"{0}"' -f $registeredDll)
)
$unregistrationProcess = Start-Process -FilePath $regsvr32 `
    -ArgumentList $unregistrationArguments -Wait -PassThru `
    -WindowStyle Hidden

if ($unregistrationProcess.ExitCode -ne 0) {
    throw "regsvr32 failed with exit code $($unregistrationProcess.ExitCode)."
}

Write-Host "Lazync Explorer overlays were unregistered."
Write-Host "Sign out and back in if cached badges remain visible."
