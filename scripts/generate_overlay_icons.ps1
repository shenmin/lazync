param(
    [Parameter(Mandatory = $true)][string]$OutputDir
)

$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Drawing

Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Runtime.InteropServices;

public static class NcStockFolderIcon
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct ShStockIconInfo
    {
        public uint cbSize;
        public IntPtr hIcon;
        public int systemImageIndex;
        public int iconIndex;

        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
        public string path;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern int SHGetStockIconInfo(
        uint stockIconId,
        uint flags,
        ref ShStockIconInfo info);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern uint PrivateExtractIcons(
        string fileName,
        int iconIndex,
        int width,
        int height,
        IntPtr[] icons,
        uint[] iconIds,
        uint iconCount,
        uint flags);

    [DllImport("user32.dll")]
    private static extern bool DestroyIcon(IntPtr icon);

    public static Icon Get(int size)
    {
        ShStockIconInfo info = new ShStockIconInfo();
        info.cbSize = (uint)Marshal.SizeOf(info);

        int result = SHGetStockIconInfo(3, 0, ref info);
        if (result < 0)
        {
            Marshal.ThrowExceptionForHR(result);
        }

        IntPtr[] icons = new IntPtr[1];
        uint[] iconIds = new uint[1];
        if (PrivateExtractIcons(info.path, info.iconIndex, size, size,
            icons, iconIds, 1, 0) != 1 || icons[0] == IntPtr.Zero)
        {
            throw new InvalidOperationException(
                "Unable to extract the Windows folder icon.");
        }

        try
        {
            return (Icon)Icon.FromHandle(icons[0]).Clone();
        }
        finally
        {
            DestroyIcon(icons[0]);
        }
    }
}
'@

function New-StatusBitmap {
    param(
        [Parameter(Mandatory = $true)][int]$Size,
        [Parameter(Mandatory = $true)][ValidateSet("synced", "uploading", "error")]
        [string]$Kind
    )

    $bitmap = [System.Drawing.Bitmap]::new(
        $Size,
        $Size,
        [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.CompositingQuality = `
        [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
    $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $graphics.Clear([System.Drawing.Color]::Transparent)

    # Explorer uses the complete image as an overlay canvas. Keep the badge in
    # the lower-left corner so it remains subordinate to the file icon.
    $badgeSize = [single]([Math]::Max(9.0, [Math]::Round($Size * 0.44)))
    $badgeInset = [single]([Math]::Max(0.5, $Size * 0.02))
    $badgeLeft = $badgeInset
    $badgeTop = [single]($Size - $badgeInset - $badgeSize)
    $borderWidth = [single]([Math]::Max(0.8, $badgeSize * 0.075))

    switch ($Kind) {
        "synced" { $fillColor = [System.Drawing.ColorTranslator]::FromHtml("#1E9E52") }
        "uploading" { $fillColor = [System.Drawing.ColorTranslator]::FromHtml("#1976D2") }
        "error" { $fillColor = [System.Drawing.ColorTranslator]::FromHtml("#D93025") }
    }

    $circle = [System.Drawing.RectangleF]::new(
        [single]($badgeLeft + ($borderWidth / 2.0)),
        [single]($badgeTop + ($borderWidth / 2.0)),
        [single]($badgeSize - $borderWidth),
        [single]($badgeSize - $borderWidth))
    $fillBrush = [System.Drawing.SolidBrush]::new($fillColor)
    $borderPen = [System.Drawing.Pen]::new(
        [System.Drawing.Color]::White,
        $borderWidth)
    $graphics.FillEllipse($fillBrush, $circle)
    $graphics.DrawEllipse($borderPen, $circle)

    $glyphPen = [System.Drawing.Pen]::new(
        [System.Drawing.Color]::White,
        [single]([Math]::Max(1.1, $badgeSize * 0.11)))
    $glyphPen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $glyphPen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $glyphPen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round

    if ($Kind -eq "synced") {
        $points = [System.Drawing.PointF[]]@(
            [System.Drawing.PointF]::new(
                [single]($badgeLeft + ($badgeSize * 0.24)),
                [single]($badgeTop + ($badgeSize * 0.52))),
            [System.Drawing.PointF]::new(
                [single]($badgeLeft + ($badgeSize * 0.42)),
                [single]($badgeTop + ($badgeSize * 0.69))),
            [System.Drawing.PointF]::new(
                [single]($badgeLeft + ($badgeSize * 0.76)),
                [single]($badgeTop + ($badgeSize * 0.33)))
        )
        $graphics.DrawLines($glyphPen, $points)
    }
    elseif ($Kind -eq "uploading") {
        $arc = [System.Drawing.RectangleF]::new(
            [single]($badgeLeft + ($badgeSize * 0.25)),
            [single]($badgeTop + ($badgeSize * 0.25)),
            [single]($badgeSize * 0.5),
            [single]($badgeSize * 0.5))
        $glyphPen.EndCap = [System.Drawing.Drawing2D.LineCap]::ArrowAnchor
        $graphics.DrawArc($glyphPen, $arc, 205, 120)
        $graphics.DrawArc($glyphPen, $arc, 25, 120)
    }
    else {
        $graphics.DrawLine(
            $glyphPen,
            [single]($badgeLeft + ($badgeSize * 0.5)),
            [single]($badgeTop + ($badgeSize * 0.25)),
            [single]($badgeLeft + ($badgeSize * 0.5)),
            [single]($badgeTop + ($badgeSize * 0.56)))
        $dotBrush = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::White)
        $graphics.FillEllipse(
            $dotBrush,
            [single]($badgeLeft + ($badgeSize * 0.43)),
            [single]($badgeTop + ($badgeSize * 0.7)),
            [single]($badgeSize * 0.14),
            [single]($badgeSize * 0.14))
        $dotBrush.Dispose()
    }

    $glyphPen.Dispose()
    $borderPen.Dispose()
    $fillBrush.Dispose()
    $graphics.Dispose()
    return $bitmap
}

function Get-ProductIconSourcePath {
    param(
        [Parameter(Mandatory = $true)][int]$TargetSize,
        [Parameter(Mandatory = $true)][string]$ProductIconDirectory
    )

    foreach ($sourceSize in @(16, 32, 48, 256)) {
        if ($sourceSize -lt $TargetSize) {
            continue
        }

        $sourcePath = Join-Path $ProductIconDirectory `
            "lazync-icon-${sourceSize}.png"
        if (!(Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
            throw "The Lazync ${sourceSize}px product icon is missing: $sourcePath"
        }

        return $sourcePath
    }

    throw "No Lazync product icon is large enough for ${TargetSize}px output."
}

function New-FolderBitmap {
    param(
        [Parameter(Mandatory = $true)][int]$Size,
        [Parameter(Mandatory = $true)][string]$ProductIconDirectory
    )

    $bitmap = [System.Drawing.Bitmap]::new(
        $Size,
        $Size,
        [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.Clear([System.Drawing.Color]::Transparent)
    $graphics.CompositingQuality = `
        [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
    $graphics.InterpolationMode = `
        [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias

    $folderIcon = [NcStockFolderIcon]::Get($Size)
    $folderBitmap = $folderIcon.ToBitmap()
    try {
        $graphics.DrawImage($folderBitmap, 0, 0, $Size, $Size)
    }
    finally {
        $folderBitmap.Dispose()
        $folderIcon.Dispose()
    }

    # Use the same dark product icon as the executable. Keep it on the
    # lower-right so Explorer can still render sync state on the lower-left.
    $badgeSize = [int]([Math]::Max(7, [Math]::Round($Size * 0.44)))
    $badgeInset = [int]([Math]::Max(1, [Math]::Round($Size * 0.015)))
    $badge = [System.Drawing.Rectangle]::new(
        $Size - $badgeInset - $badgeSize,
        $Size - $badgeInset - $badgeSize,
        $badgeSize,
        $badgeSize)
    $productIconSourcePath = Get-ProductIconSourcePath `
        -TargetSize $badgeSize `
        -ProductIconDirectory $ProductIconDirectory
    $productBitmap = [System.Drawing.Bitmap]::new($productIconSourcePath)
    try {
        if (($productBitmap.Width -lt $badgeSize) -or
            ($productBitmap.Height -lt $badgeSize)) {
            throw "The product icon cannot be enlarged for folder artwork: " +
                "$productIconSourcePath"
        }

        $graphics.DrawImage($productBitmap, $badge)
    }
    finally {
        $productBitmap.Dispose()
    }

    $graphics.Dispose()
    return $bitmap
}

function Write-MultiSizeIcon {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][ValidateSet(
            "synced", "uploading", "error", "folder")]
        [string]$Kind,
        [string]$ProductIconDirectory = ""
    )

    $sizes = @(16, 20, 24, 32, 40, 48, 64, 96, 128, 256)
    $images = [System.Collections.Generic.List[byte[]]]::new()

    foreach ($size in $sizes) {
        if ($Kind -eq "folder") {
            if ([string]::IsNullOrWhiteSpace($ProductIconDirectory)) {
                throw "The Lazync product icon directory is required for the folder icon."
            }

            $bitmap = New-FolderBitmap `
                -Size $size `
                -ProductIconDirectory $ProductIconDirectory
        }
        else {
            $bitmap = New-StatusBitmap -Size $size -Kind $Kind
        }
        $stream = [System.IO.MemoryStream]::new()
        $imageWriter = [System.IO.BinaryWriter]::new($stream)
        $rectangle = [System.Drawing.Rectangle]::new(0, 0, $size, $size)
        $bitmapData = $bitmap.LockBits(
            $rectangle,
            [System.Drawing.Imaging.ImageLockMode]::ReadOnly,
            [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        try {
            $pixelBytes = $size * 4
            $maskStride = [int]([Math]::Ceiling($size / 32.0) * 4)
            $imageSize = ($pixelBytes * $size) + ($maskStride * $size)
            $imageWriter.Write([uint32]40)
            $imageWriter.Write([int32]$size)
            $imageWriter.Write([int32]($size * 2))
            $imageWriter.Write([uint16]1)
            $imageWriter.Write([uint16]32)
            $imageWriter.Write([uint32]0)
            $imageWriter.Write([uint32]$imageSize)
            $imageWriter.Write([int32]0)
            $imageWriter.Write([int32]0)
            $imageWriter.Write([uint32]0)
            $imageWriter.Write([uint32]0)
            $row = [byte[]]::new($pixelBytes)

            for ($rowIndex = $size - 1; $rowIndex -ge 0; $rowIndex--) {
                $rowPointer = [IntPtr]::Add(
                    $bitmapData.Scan0,
                    $rowIndex * $bitmapData.Stride)
                [System.Runtime.InteropServices.Marshal]::Copy(
                    $rowPointer,
                    $row,
                    0,
                    $pixelBytes)
                $imageWriter.Write($row)
            }

            $imageWriter.Write([byte[]]::new($maskStride * $size))
            $imageWriter.Flush()
            $images.Add($stream.ToArray())
        }
        finally {
            $bitmap.UnlockBits($bitmapData)
            $imageWriter.Dispose()
            $stream.Dispose()
            $bitmap.Dispose()
        }
    }

    $fileStream = [System.IO.File]::Create($Path)
    $writer = [System.IO.BinaryWriter]::new($fileStream)
    try {
        $writer.Write([uint16]0)
        $writer.Write([uint16]1)
        $writer.Write([uint16]$sizes.Count)
        $offset = 6 + (16 * $sizes.Count)

        for ($index = 0; $index -lt $sizes.Count; $index++) {
            $sizeByte = if ($sizes[$index] -eq 256) { 0 } else { $sizes[$index] }
            $writer.Write([byte]$sizeByte)
            $writer.Write([byte]$sizeByte)
            $writer.Write([byte]0)
            $writer.Write([byte]0)
            $writer.Write([uint16]1)
            $writer.Write([uint16]32)
            $writer.Write([uint32]$images[$index].Length)
            $writer.Write([uint32]$offset)
            $offset += $images[$index].Length
        }

        foreach ($image in $images) {
            $writer.Write($image)
        }
    }
    finally {
        $writer.Dispose()
        $fileStream.Dispose()
    }
}

$resolvedOutputDir = [System.IO.Path]::GetFullPath($OutputDir)
[System.IO.Directory]::CreateDirectory($resolvedOutputDir) | Out-Null

foreach ($kind in @("synced", "uploading", "error")) {
    Write-MultiSizeIcon `
        -Path (Join-Path $resolvedOutputDir "lazync-overlay-$kind.ico") `
        -Kind $kind
}

$productIconDirectory = Join-Path $PSScriptRoot "..\assets\logo\png"
if (!(Test-Path -LiteralPath $productIconDirectory -PathType Container)) {
    throw "The Lazync product icon directory is missing: $productIconDirectory"
}

Write-MultiSizeIcon `
    -Path (Join-Path $resolvedOutputDir "lazync-folder.ico") `
    -Kind "folder" `
    -ProductIconDirectory $productIconDirectory
