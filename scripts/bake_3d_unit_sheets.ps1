<#
.SYNOPSIS
  Composites Clint Bellanger's Blender 3D-rendered 8-direction isometric sprite sheets
  into compact, unified 16x8 animated RGBA PNG sprite sheets (96x96 per frame = 1536x768)
  for Age of Realms (Villager, Hoplite/Infantry, Archer, Mythic Minotaur).

  Unified output columns (16 cols x 8 direction rows):
    0..3  : Idle / Stance (4 frames)
    4..9  : Walk / Run    (6 frames)
    10..13: Attack/Action (4 frames)
    14..15: Death fall    (2 frames)
  Direction rows (standard Flare 8-dir isometric order):
    0=W, 1=NW, 2=N, 3=NE, 4=E, 5=SE, 6=S, 7=SW
#>
param(
    [Parameter(Mandatory=$true)][string]$HeroDir,
    [Parameter(Mandatory=$true)][string]$MinotaurPng
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

$outDir = Join-Path (Split-Path -Parent $PSScriptRoot) "app\assets\images\units"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

$csharp = @"
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;

public static class SheetBaker {
    public static void BakeUnifiedSheet(
        string[] layerPaths,
        int[] srcCols,
        string dstPath,
        int frameOutSize,
        int cropInset
    ) {
        int cols = srcCols.Length;
        int rows = 8;
        int srcCrop = 128 - cropInset * 2;
        Bitmap[] layers = new Bitmap[layerPaths.Length];
        try {
            for (int i = 0; i < layerPaths.Length; i++) {
                layers[i] = new Bitmap(layerPaths[i]);
            }
            using (var dst = new Bitmap(cols * frameOutSize, rows * frameOutSize, PixelFormat.Format32bppArgb)) {
                using (var g = Graphics.FromImage(dst)) {
                    g.Clear(Color.Transparent);
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.SmoothingMode = SmoothingMode.HighQuality;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;

                    for (int r = 0; r < rows; r++) {
                        for (int c = 0; c < cols; c++) {
                            int sc = srcCols[c];
                            var srcRect = new Rectangle(sc * 128 + cropInset, r * 128 + cropInset, srcCrop, srcCrop);
                            var dstRect = new Rectangle(c * frameOutSize, r * frameOutSize, frameOutSize, frameOutSize);
                            foreach (var layer in layers) {
                                g.DrawImage(layer, dstRect, srcRect, GraphicsUnit.Pixel);
                            }
                        }
                    }
                }
                dst.Save(dstPath, ImageFormat.Png);
            }
        } finally {
            foreach (var l in layers) {
                if (l != null) l.Dispose();
            }
        }
    }
}
"@

Add-Type -TypeDefinition $csharp -ReferencedAssemblies System.Drawing

# Unified 16 columns (verified visually!):
# Hero melee (Villager & Infantry): Idle 0..3, Walk 4,5,6,8,9,10, Melee 12..15, Die 20,23
$meleeCols  = [int[]]@(0,1,2,3, 4,5,6,8,9,10, 12,13,14,15, 20,23)
# Hero archer: Idle 0..3, Walk 4,5,6,8,9,10, Bow Shoot 28..31, Die 20,23
$archerCols = [int[]]@(0,1,2,3, 4,5,6,8,9,10, 28,29,30,31, 20,23)
# Minotaur (24 cols): Idle 0..3, Walk 4,5,6,8,9,10, Axe Swing 12..15, Die 19,23
$minCols    = [int[]]@(0,1,2,3, 4,5,6,8,9,10, 12,13,14,15, 19,23)

[SheetBaker]::BakeUnifiedSheet(
    [string[]]@(
        (Join-Path $HeroDir "clothes.png"),
        (Join-Path $HeroDir "male_head1.png"),
        (Join-Path $HeroDir "staff.png")
    ),
    $meleeCols,
    (Join-Path $outDir "villager_sheet.png"),
    96,
    22
)
Write-Output "Baked villager_sheet.png"

[SheetBaker]::BakeUnifiedSheet(
    [string[]]@(
        (Join-Path $HeroDir "steel_armor.png"),
        (Join-Path $HeroDir "male_head2.png"),
        (Join-Path $HeroDir "shield.png"),
        (Join-Path $HeroDir "longsword.png")
    ),
    $meleeCols,
    (Join-Path $outDir "infantry_sheet.png"),
    96,
    22
)
Write-Output "Baked infantry_sheet.png"

[SheetBaker]::BakeUnifiedSheet(
    [string[]]@(
        (Join-Path $HeroDir "leather_armor.png"),
        (Join-Path $HeroDir "male_head3.png"),
        (Join-Path $HeroDir "greatbow.png")
    ),
    $archerCols,
    (Join-Path $outDir "archer_sheet.png"),
    96,
    22
)
Write-Output "Baked archer_sheet.png"

[SheetBaker]::BakeUnifiedSheet(
    [string[]]@($MinotaurPng),
    $minCols,
    (Join-Path $outDir "mythic_sheet.png"),
    96,
    8
)
Write-Output "Baked mythic_sheet.png"

Get-ChildItem $outDir | Select-Object Name, @{N='KB';E={[math]::Round($_.Length/1KB,1)}}
