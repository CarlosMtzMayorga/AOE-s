$ErrorActionPreference = 'Stop'

$scratch = "C:\Users\Carlos Martinez\.gemini\antigravity\brain\94faa9cb-8d4e-45b7-a908-65074148d217\scratch\env3d"
$outDir = Join-Path $PSScriptRoot "..\app\assets\images\world"
New-Item -ItemType Directory -Force $outDir | Out-Null

Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;

public static class WorldSpritePrep {
    /// Crops a 4-angle set of centered Blender renders using ONE unified symmetric bounding box
    /// around the original image center so the building's 3D ground pivot stays 100% locked across all 4 angles!
    public static void CropAngleSetAndSave(string[] srcPaths, string[] dstPaths, int maxDim, int pad) {
        int imgW = 0, imgH = 0;
        int maxHalfW = 1, minY = int.MaxValue, maxY = -1;
        foreach (var sp in srcPaths) {
            using (var src = new Bitmap(sp)) {
                imgW = src.Width;
                imgH = src.Height;
                int cx = imgW / 2;
                for (int y = 0; y < imgH; y++) {
                    for (int x = 0; x < imgW; x++) {
                        if (src.GetPixel(x, y).A > 20) {
                            int dx = Math.Abs(x - cx);
                            if (dx > maxHalfW) maxHalfW = dx;
                            if (y < minY) minY = y;
                            if (y > maxY) maxY = y;
                        }
                    }
                }
            }
        }
        int cxFinal = imgW / 2;
        int left = Math.Max(0, cxFinal - maxHalfW - pad);
        int right = Math.Min(imgW - 1, cxFinal + maxHalfW + pad);
        int top = Math.Max(0, minY - pad);
        int bottom = Math.Min(imgH - 1, maxY + pad);
        int cw = right - left + 1;
        int ch = bottom - top + 1;

        for (int i = 0; i < srcPaths.Length; i++) {
            using (var src = new Bitmap(srcPaths[i]))
            using (var cropped = new Bitmap(cw, ch, PixelFormat.Format32bppArgb)) {
                using (var g = Graphics.FromImage(cropped)) {
                    g.DrawImage(src, new Rectangle(0, 0, cw, ch), new Rectangle(left, top, cw, ch), GraphicsUnit.Pixel);
                }
                SaveResized(cropped, dstPaths[i], maxDim);
            }
        }
    }

    public static void CropAndSave(string srcPath, string dstPath, int maxDim, int pad) {
        using (var src = new Bitmap(srcPath)) {
            var cropped = TightCrop(src, pad);
            using (cropped) {
                SaveResized(cropped, dstPath, maxDim);
            }
        }
    }

    public static void CropRegionAndSave(string srcPath, string dstPath, int rx, int ry, int rw, int rh, int maxDim, int pad) {
        using (var src = new Bitmap(srcPath))
        using (var sub = new Bitmap(rw, rh, PixelFormat.Format32bppArgb)) {
            using (var g = Graphics.FromImage(sub)) {
                g.DrawImage(src, new Rectangle(0, 0, rw, rh), new Rectangle(rx, ry, rw, rh), GraphicsUnit.Pixel);
            }
            using (var cropped = TightCrop(sub, pad)) {
                SaveResized(cropped, dstPath, maxDim);
            }
        }
    }

    /// Removes the bright-green isometric grass pad + grass-cast shadow from 300x225 tower sprites
    /// using an exact geometric clip around the tower silhouette + outer bright-grass flood fill.
    public static void StripTowerGrassAndSave(string srcPath, string dstPath, int maxDim) {
        using (var src = new Bitmap(srcPath))
        using (var bmp = new Bitmap(src.Width, src.Height, PixelFormat.Format32bppArgb)) {
            using (var g = Graphics.FromImage(bmp)) {
                g.DrawImage(src, 0, 0, src.Width, src.Height);
            }
            int w = bmp.Width, h = bmp.Height;

            // Step 1: Exact geometric clip outside tower silhouette & below bottom stone plinth V-edge
            for (int y = 80; y < h; y++) {
                double leftX = (y < 168) ? 111.0 : (111.0 - (y - 168.0) * 8.0 / 24.0);
                double rightX = (y < 168) ? 187.0 : (187.0 + (y - 168.0) * 7.0 / 24.0);
                // Keep overhanging balcony ledge at y=72..92 and mid-ledge at y=125..138
                if (y < 86 || (y >= 125 && y <= 136)) {
                    leftX = 104.0;
                    rightX = 194.0;
                }

                for (int x = 0; x < w; x++) {
                    Color c = bmp.GetPixel(x, y);
                    if (c.A == 0) continue;

                    double baseLineY = (x <= 149)
                        ? (187.0 + (x - 103.0) * (212.0 - 187.0) / (149.0 - 103.0))
                        : (212.0 - (x - 149.0) * (212.0 - 187.0) / (194.0 - 149.0));

                    if (x < leftX || x > rightX || y > baseLineY) {
                        bmp.SetPixel(x, y, Color.FromArgb(0, 0, 0, 0));
                    }
                }
            }

            // Step 2: Flood-fill ONLY bright sunlit lime-green grass (G > B+50 && G > 105 && B < 55) from transparent border
            // This removes the recessed grass visible under the wooden balcony without touching dark wall moss!
            var visited = new bool[w, h];
            var q = new Queue<Point>();
            for (int y = 78; y < h; y++) {
                for (int x = 0; x < w; x++) {
                    if (bmp.GetPixel(x, y).A == 0) {
                        visited[x, y] = true;
                        q.Enqueue(new Point(x, y));
                    }
                }
            }
            int[] dx = { -1, 1, 0, 0 };
            int[] dy = { 0, 0, -1, 1 };
            while (q.Count > 0) {
                var p = q.Dequeue();
                for (int d = 0; d < 4; d++) {
                    int nx = p.X + dx[d];
                    int ny = p.Y + dy[d];
                    if (nx < 0 || ny < 78 || nx >= w || ny >= h || visited[nx, ny]) continue;
                    Color c = bmp.GetPixel(nx, ny);
                    bool brightLimeGrass = (c.G > c.B + 48 && c.G > c.R - 12 && c.G > 95 && c.B < 62);
                    if (brightLimeGrass) {
                        visited[nx, ny] = true;
                        bmp.SetPixel(nx, ny, Color.FromArgb(0, 0, 0, 0));
                        q.Enqueue(new Point(nx, ny));
                    }
                }
            }

            using (var cropped = TightCrop(bmp, 2)) {
                SaveResized(cropped, dstPath, maxDim);
            }
        }
    }

    /// Composes a realistic 3D gold-bearing boulder cluster from rocks_2.png (384x384, 3x2 grid of 128x192 rocks),
    /// with photorealistic 3D gold ore veins textured directly from the rock's real lighting & micro-relief!
    public static void BuildGoldRockOutcrop(string rocksSheetPath, string dstPath) {
        using (var sheet = new Bitmap(rocksSheetPath))
        using (var canvas = new Bitmap(220, 170, PixelFormat.Format32bppArgb)) {
            using (var g = Graphics.FromImage(canvas)) {
                g.SmoothingMode = SmoothingMode.HighQuality;
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;

                // Back-left boulder (col 0, row 1: 0,192,128,192)
                g.DrawImage(sheet,
                    new Rectangle(14, 38, 94, 110),
                    new Rectangle(0, 192, 128, 192),
                    GraphicsUnit.Pixel);

                // Main heavy central boulder (col 2, row 1: 256,192,128,192)
                g.DrawImage(sheet,
                    new Rectangle(62, 18, 134, 132),
                    new Rectangle(256, 192, 128, 192),
                    GraphicsUnit.Pixel);

                // Foreground low side boulder (col 1, row 0: 128,0,128,192)
                g.DrawImage(sheet,
                    new Rectangle(26, 76, 84, 74),
                    new Rectangle(128, 0, 128, 192),
                    GraphicsUnit.Pixel);
            }

            // Transform textured rocky clusters into gleaming photorealistic 24k gold ore veins
            // preserving the real 3D rock shading, cracks, and micro-facets!
            // Define organic ore vein pockets (cx, cy, rx, ry)
            double[,] veins = {
                { 118, 66, 22, 16 },
                { 146, 88, 24, 18 },
                { 98, 102, 20, 15 },
                { 64, 112, 18, 13 },
                { 132, 124, 22, 14 },
                { 52, 78, 14, 12 },
                { 168, 116, 16, 12 }
            };

            for (int y = 0; y < canvas.Height; y++) {
                for (int x = 0; x < canvas.Width; x++) {
                    Color c = canvas.GetPixel(x, y);
                    if (c.A < 25) continue;

                    // Compute smooth + jagged organic ore mask using trigonometric noise
                    double best = 0.0;
                    double n1 = Math.Sin(x * 0.27 + y * 0.19) * Math.Cos(x * 0.14 - y * 0.31);
                    double n2 = Math.Sin(x * 0.53 - y * 0.41) * 0.5;
                    double jag = (n1 + n2) * 0.38;

                    for (int i = 0; i < veins.GetLength(0); i++) {
                        double dx = (x - veins[i, 0]) / veins[i, 2];
                        double dy = (y - veins[i, 1]) / veins[i, 3];
                        double d = Math.Sqrt(dx * dx + dy * dy) + jag;
                        if (d < 1.0) {
                            double wgt = Math.Min(1.0, (1.0 - d) * 2.4);
                            if (wgt > best) best = wgt;
                        }
                    }

                    // Rock luminance (0..1) from the real 3D sculpted rock!
                    double lum = (0.299 * c.R + 0.587 * c.G + 0.114 * c.B) / 255.0;

                    if (best > 0.05) {
                        // Cool down the grey rock slightly less; boost ore facets into rich gleaming metallic gold!
                        double goldBoost = Math.Min(1.0, best * (0.45 + lum * 1.15));
                        double spec = Math.Pow(Math.Max(0.0, lum - 0.32) / 0.68, 1.35);
                        int gr = (int)Math.Min(255, Math.Round(175 * lum + 95 + spec * 75));
                        int gg = (int)Math.Min(255, Math.Round(135 * lum + 62 + spec * 80));
                        int gb = (int)Math.Min(255, Math.Round(30 * lum + 6 + spec * 65));

                        int nr = (int)Math.Round(c.R * (1 - goldBoost) + gr * goldBoost);
                        int ng = (int)Math.Round(c.G * (1 - goldBoost) + gg * goldBoost);
                        int nb = (int)Math.Round(c.B * (1 - goldBoost) + gb * goldBoost);
                        canvas.SetPixel(x, y, Color.FromArgb(c.A,
                            Math.Max(0, Math.Min(255, nr)),
                            Math.Max(0, Math.Min(255, ng)),
                            Math.Max(0, Math.Min(255, nb))));
                    } else {
                        // Slightly cool/slate-shift non-gold host rock so the golden ore veins POP like AoM!
                        int sr = (int)Math.Round(c.R * 0.86);
                        int sg = (int)Math.Round(c.G * 0.88);
                        int sb = (int)Math.Round(Math.Min(255, c.B * 1.04));
                        canvas.SetPixel(x, y, Color.FromArgb(c.A, sr, sg, sb));
                    }
                }
            }

            using (var cropped = TightCrop(canvas, 2)) {
                SaveResized(cropped, dstPath, 180);
            }
        }
    }

    private static Bitmap TightCrop(Bitmap src, int pad) {
        int minX = src.Width, minY = src.Height, maxX = -1, maxY = -1;
        for (int y = 0; y < src.Height; y++) {
            for (int x = 0; x < src.Width; x++) {
                if (src.GetPixel(x, y).A > 12) {
                    if (x < minX) minX = x;
                    if (y < minY) minY = y;
                    if (x > maxX) maxX = x;
                    if (y > maxY) maxY = y;
                }
            }
        }
        if (maxX < minX) return new Bitmap(src);
        minX = Math.Max(0, minX - pad);
        minY = Math.Max(0, minY - pad);
        maxX = Math.Min(src.Width - 1, maxX + pad);
        maxY = Math.Min(src.Height - 1, maxY + pad);
        int cw = maxX - minX + 1;
        int ch = maxY - minY + 1;
        var dst = new Bitmap(cw, ch, PixelFormat.Format32bppArgb);
        using (var g = Graphics.FromImage(dst)) {
            g.DrawImage(src, new Rectangle(0, 0, cw, ch), new Rectangle(minX, minY, cw, ch), GraphicsUnit.Pixel);
        }
        return dst;
    }

    private static void SaveResized(Bitmap src, string dstPath, int maxDim) {
        int w = src.Width, h = src.Height;
        if (w <= maxDim && h <= maxDim) {
            src.Save(dstPath, ImageFormat.Png);
            return;
        }
        double scale = Math.Min((double)maxDim / w, (double)maxDim / h);
        int nw = Math.Max(1, (int)Math.Round(w * scale));
        int nh = Math.Max(1, (int)Math.Round(h * scale));
        using (var resized = new Bitmap(nw, nh, PixelFormat.Format32bppArgb)) {
            using (var g = Graphics.FromImage(resized)) {
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.SmoothingMode = SmoothingMode.HighQuality;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.DrawImage(src, 0, 0, nw, nh);
            }
            resized.Save(dstPath, ImageFormat.Png);
        }
    }
}
"@

Write-Host "Preparing 3D world sprites into $outDir ..."

# Buildings (4 true 90° isometric rotation angles [q=0:SE, q=1:SW, q=2:NW, q=3:NE] with 100% locked Blender ground pivot!)
# Archaic Town Center (building_2: 01=SE, 00=SW, 03=NW, 02=NE)
$tcArchaicMap = @('01', '00', '03', '02')
$tcArchaicSrc = $tcArchaicMap | ForEach-Object { "$scratch\buildings\building_2\128x64_shaded\building2_128x64_$_.png" }
$tcArchaicDst = 0..3 | ForEach-Object { "$outDir\tc_archaic_$_.png" }
[WorldSpritePrep]::CropAngleSetAndSave([string[]]$tcArchaicSrc, [string[]]$tcArchaicDst, 280, 2)

# Classical Town Center Manor with Keep & Stone Steps (bp3/building_2: 02=SE, 01=SW, 00=NW, 03=NE)
$tcClassicalMap = @('02', '01', '00', '03')
$tcClassicalSrc = $tcClassicalMap | ForEach-Object { "$scratch\bp3\files\building_2\128x64_shaded\b2_128x64_shaded_$_.png" }
$tcClassicalDst = 0..3 | ForEach-Object { "$outDir\tc_classical_$_.png" }
[WorldSpritePrep]::CropAngleSetAndSave([string[]]$tcClassicalSrc, [string[]]$tcClassicalDst, 290, 2)

# Mythic Town Center Stone Castle
[WorldSpritePrep]::CropAndSave("$scratch\rts\castle.png", "$outDir\tc_castle.png", 290, 2)

# Archaic Houses (building_1: 00=SE, 03=SW, 02=NW, 01=NE)
$houseMap = @('00', '03', '02', '01')
$houseSrc = $houseMap | ForEach-Object { "$scratch\buildings\building_1\128x64_shaded\building1_128x64_$_.png" }
$houseDst = 0..3 | ForEach-Object { "$outDir\house_$_.png" }
[WorldSpritePrep]::CropAngleSetAndSave([string[]]$houseSrc, [string[]]$houseDst, 220, 2)

# Classical/Mythic Upgraded 2-Story Houses (bp3/building_1: 00=SE, 03=SW, 02=NW, 01=NE)
$houseUpgMap = @('00', '03', '02', '01')
$houseUpgSrc = $houseUpgMap | ForEach-Object { "$scratch\bp3\files\building_1\128x64_shaded\b1_128x64_shaded_$_.png" }
$houseUpgDst = 0..3 | ForEach-Object { "$outDir\house_upg_$_.png" }
[WorldSpritePrep]::CropAngleSetAndSave([string[]]$houseUpgSrc, [string[]]$houseUpgDst, 226, 2)

# Remove legacy single-angle tc_archaic / house files so assets stay clean
foreach ($old in @('tc_archaic.png', 'house.png', 'house_upg.png')) {
    $oldPath = Join-Path $outDir $old
    if (Test-Path $oldPath) { Remove-Item $oldPath -Force }
}

[WorldSpritePrep]::CropAndSave("$scratch\rts\barracks.png", "$outDir\barracks.png", 264, 2)
[WorldSpritePrep]::CropAndSave("$scratch\rts\archery.png", "$outDir\archery.png", 264, 2)
[WorldSpritePrep]::CropAndSave("$scratch\rts\blacksmith.png", "$outDir\blacksmith.png", 256, 2)
[WorldSpritePrep]::StripTowerGrassAndSave("$scratch\rts\tower_wood.png", "$outDir\tower_wood.png", 220)
[WorldSpritePrep]::StripTowerGrassAndSave("$scratch\rts\tower_stone.png", "$outDir\tower_stone.png", 220)

# Trees (4 photorealistic 3D oaks & pines with baked shadows)
[WorldSpritePrep]::CropAndSave("$scratch\trees\single\trees_128x64_shaded\trees_128x64_shaded-83.png", "$outDir\tree_0.png", 220, 2)
[WorldSpritePrep]::CropAndSave("$scratch\trees\single\trees_128x64_shaded\trees_128x64_shaded-24.png", "$outDir\tree_1.png", 220, 2)
[WorldSpritePrep]::CropAndSave("$scratch\trees\single\trees_128x64_shaded\trees_128x64_shaded-19.png", "$outDir\tree_2.png", 200, 2)
[WorldSpritePrep]::CropAndSave("$scratch\trees\single\trees_128x64_shaded\trees_128x64_shaded-27.png", "$outDir\tree_3.png", 220, 2)

# Berry bush (central lush green bush in rts/bush.png, zero watermark text!)
[WorldSpritePrep]::CropRegionAndSave("$scratch\rts\bush.png", "$outDir\bush.png", 332, 268, 120, 92, 140, 2)

# Gold rock outcrop (composed from CC-BY davidbv 3D sculpted rocks + metallic gold veins)
[WorldSpritePrep]::BuildGoldRockOutcrop("$scratch\uh\rocks_2.png", "$outDir\gold_rock.png")

Get-ChildItem $outDir | ForEach-Object {
    $b = [System.Drawing.Bitmap]::FromFile($_.FullName)
    Write-Host ("{0,-18} {1,4}x{2,-4} {3,7} KB" -f $_.Name, $b.Width, $b.Height, [Math]::Round($_.Length/1024, 1))
    $b.Dispose()
}
