# A pre-release VERSION such as 0.1.0-dev builds as 0.1.0-dev.YYYYMMDD with
# the UTC build date, so development builds can be told apart; a release
# version is used unchanged. The date comes from -BuildDate, then from
# LAZYNC_BUILD_DATE (set by the packaging scripts so that one package keeps
# one date), then from the current UTC date.
function Get-LazyncReleaseInfo {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [switch]$RequireClean,
        [string]$BuildDate = ""
    )

    $versionPath = Join-Path $Root "VERSION"

    if (!(Test-Path -LiteralPath $versionPath -PathType Leaf)) {
        throw "Release version file is missing: $versionPath"
    }

    $baseVersion = [System.IO.File]::ReadAllText($versionPath).Trim()
    $versionPattern = `
        '^(?<major>0|[1-9][0-9]*)\.(?<minor>0|[1-9][0-9]*)\.' +
        '(?<patch>0|[1-9][0-9]*)(?:-(?<pre>[0-9A-Za-z.-]+))?' +
        '(?:\+(?<meta>[0-9A-Za-z.-]+))?$'
    $match = [regex]::Match($baseVersion, $versionPattern)

    if (!$match.Success) {
        throw "VERSION is not a supported semantic version: $baseVersion"
    }

    if ([string]::IsNullOrWhiteSpace($BuildDate)) {
        $BuildDate = $env:LAZYNC_BUILD_DATE
    }

    if ([string]::IsNullOrWhiteSpace($BuildDate)) {
        $BuildDate = [DateTime]::UtcNow.ToString('yyyyMMdd',
            [System.Globalization.CultureInfo]::InvariantCulture)
    }

    $parsedDate = [DateTime]::MinValue

    if (($BuildDate -notmatch '^[0-9]{8}$') -or
        !([DateTime]::TryParseExact($BuildDate, 'yyyyMMdd',
            [System.Globalization.CultureInfo]::InvariantCulture,
            [System.Globalization.DateTimeStyles]::None, [ref]$parsedDate))) {
        throw "The build date must be a valid YYYYMMDD date: $BuildDate"
    }

    $version = $baseVersion

    if ($match.Groups['pre'].Success) {
        $version = "{0}.{1}.{2}-{3}.{4}" -f $match.Groups['major'].Value,
            $match.Groups['minor'].Value, $match.Groups['patch'].Value,
            $match.Groups['pre'].Value, $BuildDate

        if ($match.Groups['meta'].Success) {
            $version += "+" + $match.Groups['meta'].Value
        }
    }

    $gitCommand = Get-Command git -ErrorAction SilentlyContinue
    $hasWorkTree = $false
    $commit = "unknown"

    # A source tree without Git (for example a downloaded archive) builds
    # with commit "unknown". Windows PowerShell turns a native command's
    # stderr into a terminating error under "Stop", so the probes run with
    # "Continue" and are judged by their exit codes.
    $previousErrorAction = $ErrorActionPreference
    $ErrorActionPreference = "Continue"

    try {
        if ($null -ne $gitCommand) {
            $insideWorkTree = (& $gitCommand.Source -C $Root rev-parse `
                --is-inside-work-tree 2>$null)
            $hasWorkTree = ($LASTEXITCODE -eq 0) -and
                ($insideWorkTree -eq "true")
        }

        if ($hasWorkTree) {
            $commitOutput = (& $gitCommand.Source -C $Root rev-parse `
                --verify HEAD 2>$null)

            if (($LASTEXITCODE -eq 0) -and ($null -ne $commitOutput)) {
                $commit = ([string]$commitOutput).Trim()
            }
        }
    }
    finally {
        $ErrorActionPreference = $previousErrorAction
    }

    if ($commit -match '^[0-9a-fA-F]{40}$') {
        $commit = $commit.ToLowerInvariant()
    }
    else {
        $commit = "unknown"
    }

    if ($hasWorkTree) {
        $status = @(& $gitCommand.Source -C $Root status --porcelain `
            --untracked-files=normal)

        if ($LASTEXITCODE -ne 0) {
            throw "Unable to inspect the Git working tree."
        }

        $dirty = $status.Count -gt 0
    }
    else {
        $dirty = $false
    }

    if ($RequireClean -and (!$hasWorkTree -or $dirty)) {
        throw "A release package requires a clean Git working tree with a verifiable commit."
    }

    return [pscustomobject]@{
        Version = $version
        BaseVersion = $baseVersion
        BuildDate = $BuildDate
        Major = [int]$match.Groups['major'].Value
        Minor = [int]$match.Groups['minor'].Value
        Patch = [int]$match.Groups['patch'].Value
        NumericVersion = (
            "{0}.{1}.{2}.0" -f $match.Groups['major'].Value,
            $match.Groups['minor'].Value, $match.Groups['patch'].Value)
        Commit = $commit
        ShortCommit = if ($commit -eq "unknown") {
            "unknown"
        }
        else {
            $commit.Substring(0, 12)
        }
        Dirty = $dirty
    }
}

function Write-LazyncPascalVersionInclude {
    param(
        [Parameter(Mandatory = $true)]$ReleaseInfo,
        [Parameter(Mandatory = $true)][string]$OutputPath
    )

    $dirtyText = if ($ReleaseInfo.Dirty) { "true" } else { "false" }
    $content = @(
        "    nc_version_text = '$($ReleaseInfo.Version)';"
        "    nc_build_commit = '$($ReleaseInfo.Commit)';"
        "    nc_build_dirty = $dirtyText;"
        ""
    ) -join "`r`n"
    $parent = Split-Path -Parent $OutputPath
    [System.IO.Directory]::CreateDirectory($parent) | Out-Null
    [System.IO.File]::WriteAllText(
        $OutputPath,
        $content,
        [System.Text.UTF8Encoding]::new($false))
}

function Write-LazyncWindowsVersionResource {
    param(
        [Parameter(Mandatory = $true)]$ReleaseInfo,
        [Parameter(Mandatory = $true)][ValidateSet("Application", "Dll")]
        [string]$FileType,
        [Parameter(Mandatory = $true)][string]$OriginalFileName,
        [Parameter(Mandatory = $true)][string]$Description,
        [Parameter(Mandatory = $true)][string]$ResourcePath,
        [Parameter(Mandatory = $true)][string]$WindresPath
    )

    if (!(Test-Path -LiteralPath $WindresPath -PathType Leaf)) {
        throw "windres was not found: $WindresPath"
    }

    $parent = Split-Path -Parent $ResourcePath
    [System.IO.Directory]::CreateDirectory($parent) | Out-Null
    $resourceType = if ($FileType -eq "Dll") { "0x2L" } else { "0x1L" }
    $internalName = [System.IO.Path]::GetFileNameWithoutExtension(
        $OriginalFileName)
    $rcPath = [System.IO.Path]::ChangeExtension($ResourcePath, ".rc")
    $rc = @"
1 VERSIONINFO
FILEVERSION $($ReleaseInfo.Major),$($ReleaseInfo.Minor),$($ReleaseInfo.Patch),0
PRODUCTVERSION $($ReleaseInfo.Major),$($ReleaseInfo.Minor),$($ReleaseInfo.Patch),0
FILEFLAGSMASK 0x3fL
FILEFLAGS 0x0L
FILEOS 0x00040004L
FILETYPE $resourceType
FILESUBTYPE 0x0L
BEGIN
    BLOCK "StringFileInfo"
    BEGIN
        BLOCK "040904E4"
        BEGIN
            VALUE "CompanyName", "Lazync Project\0"
            VALUE "FileDescription", "$Description\0"
            VALUE "FileVersion", "$($ReleaseInfo.Version)\0"
            VALUE "InternalName", "$internalName\0"
            VALUE "LegalCopyright", "Copyright (C) Lazync contributors\0"
            VALUE "OriginalFilename", "$OriginalFileName\0"
            VALUE "ProductName", "Lazync\0"
            VALUE "ProductVersion", "$($ReleaseInfo.Version)\0"
        END
    END
    BLOCK "VarFileInfo"
    BEGIN
        VALUE "Translation", 0x0409, 1252
    END
END
"@
    [System.IO.File]::WriteAllText(
        $rcPath,
        $rc,
        [System.Text.Encoding]::ASCII)
    $oldPath = $env:PATH
    try {
        $env:PATH = (Split-Path -Parent $WindresPath) + ";" + $oldPath
        & $WindresPath --input-format=rc --output-format=res `
            --input $rcPath --output $ResourcePath
    }
    finally {
        $env:PATH = $oldPath
    }

    if ($LASTEXITCODE -ne 0 -or
        !(Test-Path -LiteralPath $ResourcePath -PathType Leaf)) {
        throw "windres failed to generate: $ResourcePath"
    }
}

function Write-LazyncPascalResourceInclude {
    param(
        [Parameter(Mandatory = $true)][string]$ResourcePath,
        [Parameter(Mandatory = $true)][string]$OutputPath
    )

    $absoluteResourcePath = [System.IO.Path]::GetFullPath($ResourcePath)
    $escapedResourcePath = $absoluteResourcePath.Replace("'", "''")
    $parent = Split-Path -Parent $OutputPath
    [System.IO.Directory]::CreateDirectory($parent) | Out-Null
    [System.IO.File]::WriteAllText(
        $OutputPath,
        "{`$R '$escapedResourcePath'}`r`n",
        [System.Text.Encoding]::ASCII)
}

function Write-LazyncBuildInfo {
    param(
        [Parameter(Mandatory = $true)]$ReleaseInfo,
        [Parameter(Mandatory = $true)][string]$OutputPath,
        [Parameter(Mandatory = $true)][string]$Platform
    )

    $content = @(
        "version=$($ReleaseInfo.Version)"
        "build_date=$($ReleaseInfo.BuildDate)"
        "commit=$($ReleaseInfo.Commit)"
        "dirty=$($ReleaseInfo.Dirty.ToString().ToLowerInvariant())"
        "platform=$Platform"
        ""
    ) -join "`r`n"
    $parent = Split-Path -Parent $OutputPath
    [System.IO.Directory]::CreateDirectory($parent) | Out-Null
    [System.IO.File]::WriteAllText(
        $OutputPath,
        $content,
        [System.Text.UTF8Encoding]::new($false))
}
