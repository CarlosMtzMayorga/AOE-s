$ErrorActionPreference = 'Stop'

$irr = "C:\Users\Carlos Martinez\.gemini\antigravity\brain\94faa9cb-8d4e-45b7-a908-65074148d217\scratch\env3d\irr\files\textures"
$outDir = Join-Path $PSScriptRoot "..\app\assets\images\world"
New-Item -ItemType Directory -Force $outDir | Out-Null

Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @"
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;

public static class PbrTextureBaker {
    /// Creates a seamless 128x128 tile from a photo via mirrored/offset cross-fade so edges wrap cleanly.
    private static Bitmap MakeSeamlessTile(Bitmap src, int size, double rMul, double gMul, double bMul, double contrast) {
        using (var sq = new Bitmap(size, size, PixelFormat.Format32bppArgb)) {
            int s = Math.Min(src.Width, src.Height);
            int ox = (src.Width - s) / 2;
            int oy = (src.Height - s) / 2;
            using (var g = Graphics.FromImage(sq)) {
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.DrawImage(src, new Rectangle(0, 0, size, size), new Rectangle(ox, oy, s, s), GraphicsUnit.Pixel);
            }

            var dst = new Bitmap(size, size, PixelFormat.Format32bppArgb);
            int half = size / 2;
            for (int y = 0; y < size; y++) {
                double wy = Math.Sin(Math.PI * y / (size - 1.0));
                wy = wy * wy;
                for (int x = 0; x < size; x++) {
                    double wx = Math.Sin(Math.PI * x / (size - 1.0));
                    wx = wx * wx;
                    double w = wx * wy; // 1 in center, 0 on edges

                    Color a = sq.GetPixel(x, y);
                    Color b = sq.GetPixel((x + half) % size, (y + half) % size);

                    double r = a.R * w + b.R * (1.0 - w);
                    double gr = a.G * w + b.G * (1.0 - w);
                    double bl = a.B * w + b.B * (1.0 - w);

                    r = ((r - 128.0) * contrast + 128.0) * rMul;
                    gr = ((gr - 128.0) * contrast + 128.0) * gMul;
                    bl = ((bl - 128.0) * contrast + 128.0) * bMul;

                    dst.SetPixel(x, y, Color.FromArgb(
                        255,
                        Math.Max(0, Math.Min(255, (int)Math.Round(r))),
                        Math.Max(0, Math.Min(255, (int)Math.Round(gr))),
                        Math.Max(0, Math.Min(255, (int)Math.Round(bl)))
                    ));
                }
            }
            return dst;
        }
    }

    public static void BakeAll(string stonePath, string castlePath, string woodPath, string outDir) {
        using (var stoneSrc = new Bitmap(stonePath))
        using (var stoneTile = MakeSeamlessTile(stoneSrc, 128, 1.05, 1.02, 0.96, 1.15)) {
            stoneTile.Save(System.IO.Path.Combine(outDir, "tex_stone.png"), ImageFormat.Png);
        }

        using (var castleSrc = new Bitmap(castlePath))
        using (var castleTile = MakeSeamlessTile(castleSrc, 128, 1.24, 1.21, 1.13, 1.10)) {
            castleTile.Save(System.IO.Path.Combine(outDir, "tex_castle.png"), ImageFormat.Png);
        }

        using (var woodSrc = new Bitmap(woodPath))
        using (var woodTile = MakeSeamlessTile(woodSrc, 128, 0.92, 0.84, 0.74, 1.18)) {
            woodTile.Save(System.IO.Path.Combine(outDir, "tex_wood.png"), ImageFormat.Png);

            // Bake weathered medieval roof shingles using real photographed wood grain!
            using (var shingle = new Bitmap(128, 128, PixelFormat.Format32bppArgb)) {
                var rng = new Random(42);
                int rows = 8;
                int cols = 8;
                int rh = 128 / rows;
                int cw = 128 / cols;
                for (int r = 0; r < rows; r++) {
                    int shift = (r % 2 == 1) ? cw / 2 : 0;
                    for (int c = -1; c <= cols; c++) {
                        int x0 = c * cw + shift;
                        int y0 = r * rh;
                        double shade = 0.78 + rng.NextDouble() * 0.34;
                        for (int dy = 0; dy < rh; dy++) {
                            int py = (y0 + dy + 128) % 128;
                            double rowGrad = 0.74 + 0.34 * (1.0 - (double)dy / rh);
                            if (dy == rh - 1) rowGrad *= 0.42; // deep shadow lip under each shingle row
                            for (int dx = 0; dx < cw; dx++) {
                                int px = (x0 + dx + 128) % 128;
                                Color wc = woodTile.GetPixel((px * 2 + r * 17) % 128, (py * 2 + c * 29 + 128) % 128);
                                double edge = (dx == 0) ? 0.52 : 1.0;
                                double f = shade * rowGrad * edge;
                                int rr = Math.Max(0, Math.Min(255, (int)Math.Round(wc.R * f * 0.84)));
                                int gg = Math.Max(0, Math.Min(255, (int)Math.Round(wc.G * f * 0.76)));
                                int bb = Math.Max(0, Math.Min(255, (int)Math.Round(wc.B * f * 0.68)));
                                shingle.SetPixel(px, py, Color.FromArgb(255, rr, gg, bb));
                            }
                        }
                    }
                }
                shingle.Save(System.IO.Path.Combine(outDir, "tex_shingle.png"), ImageFormat.Png);
            }

            // Bake medieval half-timbered plaster wall using real stone micro-grain + photographed dark oak beams!
            using (var stoneSrc2 = new Bitmap(castlePath))
            using (var plasterBase = MakeSeamlessTile(stoneSrc2, 128, 1.32, 1.24, 1.06, 0.55)) {
                using (var g = Graphics.FromImage(plasterBase)) {
                    g.SmoothingMode = SmoothingMode.HighQuality;
                    // Draw real textured dark oak timber beams (horizontal, vertical & diagonal brace!)
                    using (var woodBrush = new TextureBrush(woodTile)) {
                        // Top, middle, bottom horizontal beams
                        g.FillRectangle(woodBrush, 0, 0, 128, 10);
                        g.FillRectangle(woodBrush, 0, 60, 128, 9);
                        g.FillRectangle(woodBrush, 0, 118, 128, 10);
                        // Vertical posts
                        g.FillRectangle(woodBrush, 0, 0, 9, 128);
                        g.FillRectangle(woodBrush, 60, 0, 9, 128);
                        g.FillRectangle(woodBrush, 119, 0, 9, 128);
                        // Classic medieval diagonal X timber braces
                        using (var pen = new Pen(woodBrush, 7.0f)) {
                            g.DrawLine(pen, 8, 68, 60, 118);
                            g.DrawLine(pen, 68, 118, 119, 68);
                        }
                    }
                    // Subtle ambient occlusion shadow beneath beams
                    using (var ao = new Pen(Color.FromArgb(95, 22, 16, 10), 2.0f)) {
                        g.DrawLine(ao, 0, 11, 128, 11);
                        g.DrawLine(ao, 0, 70, 128, 70);
                    }
                }
                plasterBase.Save(System.IO.Path.Combine(outDir, "tex_timber_plaster.png"), ImageFormat.Png);
            }
        }
    }
}
"@

# Clean up old flat 2D building sprites (keeping 3D trees, bush, gold_rock!)
Get-ChildItem $outDir -File | Where-Object {
    $_.Name -notmatch '^tree_\d+\.png$' -and
    $_.Name -ne 'bush.png' -and
    $_.Name -ne 'gold_rock.png' -and
    $_.Name -notmatch '^tex_'
} | Remove-Item -Force

[PbrTextureBaker]::BakeAll(
    "$irr\rockwalls\A_rock_wall_1.jpg",
    "$irr\rockwalls\B_rock_wall_1.jpg",
    "$irr\wood_old_.png",
    $outDir
)

Get-ChildItem $outDir | Select-Object Name, Length | Format-Table -AutoSize
