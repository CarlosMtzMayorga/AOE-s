<#
.SYNOPSIS
  Extracts crisp transparent RGBA 256x256 PNG isometric sprites from 3D-rendered
  images on flat magenta (#FF00FF) chroma-key backgrounds with border flood-fill
  and anti-aliased edge despill.
#>
param(
    [Parameter(Mandatory=$true)]
    [hashtable]$InputMap
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

$outDir = Join-Path (Split-Path -Parent $PSScriptRoot) "app\assets\images\units"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

# Compile fast C# chroma-key + despill + tight-crop helper in-memory for crisp results in <0.5s
$csharp = @"
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

public static class SpriteExtractor {
    public static void Process(string srcPath, string dstPath, int outSize) {
        using (var orig = new Bitmap(srcPath)) {
            int w = orig.Width;
            int h = orig.Height;
            using (var argb = new Bitmap(w, h, PixelFormat.Format32bppArgb)) {
                using (var g = Graphics.FromImage(argb)) {
                    g.DrawImage(orig, 0, 0, w, h);
                }

                var rect = new Rectangle(0, 0, w, h);
                var data = argb.LockBits(rect, ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
                byte[] buf = new byte[w * h * 4];
                Marshal.Copy(data.Scan0, buf, 0, buf.Length);

                // Sample corner median color as background key (usually ~255,0,255)
                int bgB = buf[0], bgG = buf[1], bgR = buf[2];

                // Compute magenta-ness score for each pixel (dist from background & magenta excess)
                bool[] isBg = new bool[w * h];
                var q = new Queue<int>();

                Func<int, bool> isKeyLike = (idx) => {
                    int o = idx * 4;
                    int b = buf[o], g = buf[o + 1], r = buf[o + 2];
                    int dr = r - bgR, dg = g - bgG, db = b - bgB;
                    double dist = Math.Sqrt(dr * dr + dg * dg + db * db);
                    if (dist < 115) return true;
                    // Also catch shaded magenta near edges where R and B strongly dominate G
                    int rbMin = Math.Min(r, b);
                    return (rbMin - g > 68 && Math.Abs(r - b) < 75);
                };

                // Seed flood-fill from all 4 image borders
                for (int x = 0; x < w; x++) {
                    int top = x;
                    int bot = (h - 1) * w + x;
                    if (isKeyLike(top) && !isBg[top]) { isBg[top] = true; q.Enqueue(top); }
                    if (isKeyLike(bot) && !isBg[bot]) { isBg[bot] = true; q.Enqueue(bot); }
                }
                for (int y = 0; y < h; y++) {
                    int left = y * w;
                    int right = y * w + (w - 1);
                    if (isKeyLike(left) && !isBg[left]) { isBg[left] = true; q.Enqueue(left); }
                    if (isKeyLike(right) && !isBg[right]) { isBg[right] = true; q.Enqueue(right); }
                }

                int[] dx = { 1, -1, 0, 0 };
                int[] dy = { 0, 0, 1, -1 };
                while (q.Count > 0) {
                    int cur = q.Dequeue();
                    int cx = cur % w;
                    int cy = cur / w;
                    for (int k = 0; k < 4; k++) {
                        int nx = cx + dx[k];
                        int ny = cy + dy[k];
                        if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
                        int nIdx = ny * w + nx;
                        if (!isBg[nIdx] && isKeyLike(nIdx)) {
                            isBg[nIdx] = true;
                            q.Enqueue(nIdx);
                        }
                    }
                }

                // Also catch enclosed magenta holes (e.g. between legs/arms/bowstring!)
                for (int i = 0; i < w * h; i++) {
                    if (isBg[i]) continue;
                    int o = i * 4;
                    int b = buf[o], g = buf[o + 1], r = buf[o + 2];
                    int rbMin = Math.Min(r, b);
                    if (rbMin - g > 95 && Math.Abs(r - b) < 60 && r > 140 && b > 140) {
                        isBg[i] = true;
                    }
                }

                // Apply alpha + soft edge feathering + magenta despill on boundary pixels
                int minX = w, maxX = 0, minY = h, maxY = 0;
                for (int y = 0; y < h; y++) {
                    for (int x = 0; x < w; x++) {
                        int idx = y * w + x;
                        int o = idx * 4;
                        if (isBg[idx]) {
                            buf[o + 3] = 0;
                            continue;
                        }
                        // Check if adjacent to background -> despill magenta fringe & soften edge
                        int bgNeighbors = 0;
                        for (int k = 0; k < 4; k++) {
                            int nx = x + dx[k], ny = y + dy[k];
                            if (nx >= 0 && ny >= 0 && nx < w && ny < h && isBg[ny * w + nx]) {
                                bgNeighbors++;
                            }
                        }
                        int b = buf[o], g = buf[o + 1], r = buf[o + 2];
                        int rbMin = Math.Min(r, b);
                        if (bgNeighbors > 0 || (rbMin - g > 38 && Math.Abs(r - b) < 65)) {
                            // Suppress magenta spill cleanly
                            int cap = Math.Min(255, g + 26);
                            if (b > cap && r > cap) {
                                buf[o] = (byte)Math.Min(b, (b + cap) / 2);
                                buf[o + 2] = (byte)Math.Min(r, (r + cap) / 2);
                            }
                            if (bgNeighbors >= 2 && rbMin - g > 30) {
                                buf[o + 3] = 155;
                            }
                        }
                        if (buf[o + 3] > 20) {
                            if (x < minX) minX = x;
                            if (x > maxX) maxX = x;
                            if (y < minY) minY = y;
                            if (y > maxY) maxY = y;
                        }
                    }
                }

                Marshal.Copy(buf, 0, data.Scan0, buf.Length);
                argb.UnlockBits(data);

                if (maxX <= minX || maxY <= minY) {
                    minX = 0; minY = 0; maxX = w - 1; maxY = h - 1;
                }

                int cropW = maxX - minX + 1;
                int cropH = maxY - minY + 1;
                int pad = (int)(Math.Max(cropW, cropH) * 0.04);
                int canvasDim = Math.Max(cropW, cropH) + pad * 2;

                using (var finalBmp = new Bitmap(outSize, outSize, PixelFormat.Format32bppArgb)) {
                    using (var g = Graphics.FromImage(finalBmp)) {
                        g.Clear(Color.Transparent);
                        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                        g.SmoothingMode = SmoothingMode.HighQuality;
                        g.PixelOffsetMode = PixelOffsetMode.HighQuality;

                        float scale = (float)outSize / canvasDim;
                        float drawW = cropW * scale;
                        float drawH = cropH * scale;
                        float drawX = (outSize - drawW) * 0.5f;
                        // Anchor feet cleanly near bottom (96% down) so ground shadows align perfectly!
                        float drawY = (outSize * 0.96f) - drawH;
                        g.DrawImage(argb, new RectangleF(drawX, drawY, drawW, drawH),
                            new Rectangle(minX, minY, cropW, cropH), GraphicsUnit.Pixel);
                    }
                    finalBmp.Save(dstPath, ImageFormat.Png);
                }
            }
        }
    }
}
"@

Add-Type -TypeDefinition $csharp -ReferencedAssemblies System.Drawing

foreach ($kv in $InputMap.GetEnumerator()) {
    $dst = Join-Path $outDir ($kv.Key + ".png")
    [SpriteExtractor]::Process($kv.Value, $dst, 256)
    $info = Get-Item $dst
    Write-Output "Extracted $($kv.Key).png -> $([math]::Round($info.Length / 1KB, 1)) KB"
}
