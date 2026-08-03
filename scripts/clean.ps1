[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [switch]$KeepWindowsClient
)

$ErrorActionPreference = "Stop"

$root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$buildPath = [System.IO.Path]::GetFullPath((Join-Path $root "build"))
$expectedBuildPath = [System.IO.Path]::GetFullPath("$root\build")
$pathComparison = [System.StringComparison]::OrdinalIgnoreCase

if (!$buildPath.Equals($expectedBuildPath, $pathComparison)) {
    throw "Refusing to clean an unexpected path: $buildPath"
}

if (!(Test-Path -LiteralPath $buildPath -PathType Container)) {
    Write-Host "Build directory is already clean: $buildPath"
    exit 0
}

function Test-PathInsideBuild {
    param(
        [Parameter(Mandatory = $true)][string]$Path
    )

    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $prefix = $buildPath.TrimEnd('\') + '\'
    return $fullPath.StartsWith($prefix, $pathComparison)
}

$preservedPaths = [System.Collections.Generic.List[string]]::new()

if ($KeepWindowsClient) {
    $preservedPaths.Add([System.IO.Path]::GetFullPath(
        (Join-Path $buildPath "windows\client")))
}

try {
    $runningClients = Get-CimInstance Win32_Process `
        -Filter "Name = 'lazync_client.exe'" -ErrorAction Stop

    foreach ($process in $runningClients) {
        if ([string]::IsNullOrWhiteSpace($process.ExecutablePath)) {
            continue
        }

        $executablePath = [System.IO.Path]::GetFullPath(
            $process.ExecutablePath)

        if (Test-PathInsideBuild -Path $executablePath) {
            $clientDirectory = Split-Path -Parent $executablePath

            if (!$preservedPaths.Contains($clientDirectory)) {
                $preservedPaths.Add($clientDirectory)
            }

            Write-Host "Preserving running client directory: $clientDirectory"
        }
    }
}
catch {
    Write-Warning "Could not inspect running clients: $($_.Exception.Message)"
}

function Remove-BuildItem {
    param(
        [Parameter(Mandatory = $true)][string]$Path
    )

    $fullPath = [System.IO.Path]::GetFullPath($Path)

    if (!(Test-PathInsideBuild -Path $fullPath)) {
        throw "Refusing to remove a path outside build: $fullPath"
    }

    foreach ($preservedPath in $preservedPaths) {
        if ($fullPath.Equals($preservedPath, $pathComparison)) {
            return
        }

        $childPrefix = $fullPath.TrimEnd('\') + '\'

        if ($preservedPath.StartsWith($childPrefix, $pathComparison)) {
            if (Test-Path -LiteralPath $fullPath -PathType Container) {
                foreach ($child in Get-ChildItem -LiteralPath $fullPath -Force) {
                    Remove-BuildItem -Path $child.FullName
                }
            }

            return
        }
    }

    if ($PSCmdlet.ShouldProcess($fullPath, "Remove generated build output")) {
        Remove-Item -LiteralPath $fullPath -Recurse -Force
    }
}

foreach ($item in Get-ChildItem -LiteralPath $buildPath -Force) {
    Remove-BuildItem -Path $item.FullName
}

Write-Host "Build cleanup completed: $buildPath"
