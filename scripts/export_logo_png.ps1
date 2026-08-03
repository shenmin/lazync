param(
    [string]$browser_path = ""
)

$ErrorActionPreference = "Stop"

$root_path = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot ".."))
$source_path = Join-Path $root_path "assets\logo"
$output_path = Join-Path $source_path "png"
$profile_path = Join-Path $root_path "build\tmp\tools\logo-export-profile"

function find_browser
{
    param(
        [string]$preferred_path
    )

    $candidates = @()

    if (-not [string]::IsNullOrWhiteSpace($preferred_path))
    {
        $candidates += $preferred_path
    }

    $candidates += @(
        (Join-Path $env:ProgramFiles "Google\Chrome\Application\chrome.exe"),
        (Join-Path ${env:ProgramFiles(x86)} "Microsoft\Edge\Application\msedge.exe"),
        (Join-Path $env:ProgramFiles "Microsoft\Edge\Application\msedge.exe")
    )

    foreach ($candidate in $candidates)
    {
        if ((-not [string]::IsNullOrWhiteSpace($candidate)) -and
            (Test-Path -LiteralPath $candidate -PathType Leaf))
        {
            return [System.IO.Path]::GetFullPath($candidate)
        }
    }

    throw "Chrome or Edge was not found. Pass -browser_path with a Chromium executable."
}

function export_svg_png
{
    param(
        [Parameter(Mandatory = $true)][string]$renderer_path,
        [Parameter(Mandatory = $true)][string]$source_file,
        [Parameter(Mandatory = $true)][string]$output_file,
        [Parameter(Mandatory = $true)][int]$width,
        [Parameter(Mandatory = $true)][int]$height
    )

    if (($width -lt 1) -or ($height -lt 1) -or
        ($width -gt 4096) -or ($height -gt 4096))
    {
        throw "PNG dimensions are out of range: ${width}x${height}."
    }

    $source_uri = ([System.Uri][System.IO.Path]::GetFullPath($source_file)).AbsoluteUri
    $wrapper_file = Join-Path $profile_path "logo-export.html"
    $wrapper_content = @"
<!doctype html>
<html>
<head>
<meta charset="utf-8">
<style>
html, body {
    width: ${width}px;
    height: ${height}px;
    margin: 0;
    padding: 0;
    overflow: hidden;
    background: transparent;
}
img {
    display: block;
    width: ${width}px;
    height: ${height}px;
}
</style>
</head>
<body><img src="$([System.Net.WebUtility]::HtmlEncode($source_uri))" alt=""></body>
</html>
"@
    $utf8_without_bom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($wrapper_file, $wrapper_content,
        $utf8_without_bom)
    $wrapper_uri = ([System.Uri]$wrapper_file).AbsoluteUri
    $arguments = @(
        "--headless=new",
        "--disable-gpu",
        "--hide-scrollbars",
        "--force-device-scale-factor=1",
        "--default-background-color=00000000",
        "--window-size=${width},${height}",
        "--user-data-dir=`"$profile_path`"",
        "--screenshot=`"$output_file`"",
        $wrapper_uri
    )

    if (Test-Path -LiteralPath $output_file)
    {
        Remove-Item -LiteralPath $output_file -Force
    }

    $process = Start-Process -FilePath $renderer_path `
        -ArgumentList $arguments -WindowStyle Hidden -Wait -PassThru

    if (($process.ExitCode -ne 0) -or
        (-not (Test-Path -LiteralPath $output_file -PathType Leaf)))
    {
        throw "SVG export failed: $source_file"
    }

    Write-Host ("Exported {0} ({1}x{2})" -f
        [System.IO.Path]::GetFileName($output_file), $width, $height)
}

function export_windows_icon
{
    param(
        [Parameter(Mandatory = $true)][string]$png_directory,
        [Parameter(Mandatory = $true)][string]$output_file
    )

    $sizes = @(16, 32, 48, 256)
    $images = @()
    Add-Type -AssemblyName System.Drawing

    foreach ($size in $sizes)
    {
        $png_file = Join-Path $png_directory "lazync-icon-${size}.png"

        if (-not (Test-Path -LiteralPath $png_file -PathType Leaf))
        {
            throw "Icon source PNG does not exist: $png_file"
        }

        $bitmap = New-Object System.Drawing.Bitmap($png_file)
        $image_stream = New-Object System.IO.MemoryStream
        $image_writer = New-Object System.IO.BinaryWriter($image_stream)
        try
        {
            if (($bitmap.Width -ne $size) -or ($bitmap.Height -ne $size))
            {
                throw "Icon source PNG has unexpected dimensions: $png_file"
            }

            $mask_row_bytes = [int]([Math]::Ceiling($size / 32.0) * 4)
            $pixel_bytes = $size * $size * 4
            $image_writer.Write([uint32]40)
            $image_writer.Write([int32]$size)
            $image_writer.Write([int32]($size * 2))
            $image_writer.Write([uint16]1)
            $image_writer.Write([uint16]32)
            $image_writer.Write([uint32]0)
            $image_writer.Write([uint32]$pixel_bytes)
            $image_writer.Write([int32]0)
            $image_writer.Write([int32]0)
            $image_writer.Write([uint32]0)
            $image_writer.Write([uint32]0)

            for ($y = $size - 1; $y -ge 0; $y--)
            {
                for ($x = 0; $x -lt $size; $x++)
                {
                    $color = $bitmap.GetPixel($x, $y)
                    $image_writer.Write([byte]$color.B)
                    $image_writer.Write([byte]$color.G)
                    $image_writer.Write([byte]$color.R)
                    $image_writer.Write([byte]$color.A)
                }
            }

            $image_writer.Write((New-Object byte[] ($mask_row_bytes * $size)))
            $image_writer.Flush()
            $images += ,($image_stream.ToArray())
        }
        finally
        {
            $image_writer.Dispose()
            $image_stream.Dispose()
            $bitmap.Dispose()
        }
    }

    $stream = [System.IO.File]::Open($output_file,
        [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write,
        [System.IO.FileShare]::None)
    $writer = New-Object System.IO.BinaryWriter($stream)
    try
    {
        $writer.Write([uint16]0)
        $writer.Write([uint16]1)
        $writer.Write([uint16]$sizes.Count)
        $offset = 6 + 16 * $sizes.Count

        for ($index = 0; $index -lt $sizes.Count; $index++)
        {
            $dimension = $sizes[$index]
            $dimension_byte = if ($dimension -eq 256) { 0 } else { $dimension }
            $writer.Write([byte]$dimension_byte)
            $writer.Write([byte]$dimension_byte)
            $writer.Write([byte]0)
            $writer.Write([byte]0)
            $writer.Write([uint16]1)
            $writer.Write([uint16]32)
            $writer.Write([uint32]$images[$index].Length)
            $writer.Write([uint32]$offset)
            $offset += $images[$index].Length
        }

        foreach ($image_data in $images)
        {
            $writer.Write([byte[]]$image_data)
        }
    }
    finally
    {
        $writer.Dispose()
        $stream.Dispose()
    }

    Write-Host ("Exported {0} (16, 32, 48, 256)" -f
        [System.IO.Path]::GetFileName($output_file))
}

$renderer_path = find_browser -preferred_path $browser_path
New-Item -ItemType Directory -Force -Path $output_path,$profile_path | Out-Null

$exports = @(
    @("lazync-logo.svg", "lazync-logo.png", 1112, 326),
    @("lazync-logo.svg", "lazync-logo-client.png", 180, 53),
    @("lazync-logo-dark.svg", "lazync-logo-dark.png", 1112, 326),
    @("lazync-mark.svg", "lazync-mark.png", 264, 248),
    @("lazync-mark-mono.svg", "lazync-mark-mono.png", 264, 248)
)

foreach ($export in $exports)
{
    export_svg_png -renderer_path $renderer_path `
        -source_file (Join-Path $source_path $export[0]) `
        -output_file (Join-Path $output_path $export[1]) `
        -width $export[2] -height $export[3]
}

foreach ($size in @(16, 32, 48, 256, 512))
{
    export_svg_png -renderer_path $renderer_path `
        -source_file (Join-Path $source_path "lazync-icon.svg") `
        -output_file (Join-Path $output_path "lazync-icon-${size}.png") `
        -width $size -height $size
}

$icon_file = Join-Path $source_path "lazync-client.ico"
export_windows_icon -png_directory $output_path -output_file $icon_file
Copy-Item -LiteralPath $icon_file `
    -Destination (Join-Path $root_path "client\lazync_client.ico") -Force

Write-Host "Logo PNG export completed: $output_path"
