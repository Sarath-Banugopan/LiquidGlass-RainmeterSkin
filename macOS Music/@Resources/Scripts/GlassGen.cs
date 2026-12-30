// Port of the plasmoid's liquid-glass pipeline to C# for Rainmeter.
//
// Mirrors contents/ui/components/shaders/{crop,kawase_down,kawase_up,liquidglass}.frag:
//   wallpaper crop -> dual-Kawase blur -> squircle SDF -> Snell refraction
//   + chromatic dispersion + tint + edge/corner specular + AA mask.
//
// Two deliberate fixes vs. the GLSL source:
//   * The shader's SDF fast paths produce NaN whenever one of (qx,qy) is
//     negative and the other positive (it falls into the corner branch and
//     calls pow() on a negative base). The standard rounded-rect SDF is used
//     there instead, so any corner radius renders correctly.
//   * Normals come from central differences of the SDF, which is well defined
//     for every shape.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

public static class GlassGen
{
    // ---------------- image buffers ----------------

    sealed class Img
    {
        public int W, H;
        public float[] R, G, B, A;
        public Img(int w, int h)
        {
            W = w; H = h;
            R = new float[w * h]; G = new float[w * h]; B = new float[w * h]; A = new float[w * h];
        }
        public int Idx(int x, int y) { return y * W + x; }
    }

    static double Clamp(double v, double a, double b) { return v < a ? a : (v > b ? b : v); }

    static double SmoothStep(double a, double b, double x)
    {
        double t = Clamp((x - a) / (b - a), 0.0, 1.0);
        return t * t * (3.0 - 2.0 * t);
    }

    static Img SampleBilinear(Img s, double u, double v)
    {
        double fx = Clamp(u, 0, 1) * s.W - 0.5;
        double fy = Clamp(v, 0, 1) * s.H - 0.5;
        int x0 = (int)Math.Floor(fx), y0 = (int)Math.Floor(fy);
        double tx = fx - x0, ty = fy - y0;
        int x1 = Math.Min(s.W - 1, Math.Max(0, x0 + 1)), y1 = Math.Min(s.H - 1, Math.Max(0, y0 + 1));
        x0 = Math.Min(s.W - 1, Math.Max(0, x0)); y0 = Math.Min(s.H - 1, Math.Max(0, y0));
        var o = new Img(1, 1);
        int i00 = s.Idx(x0, y0), i10 = s.Idx(x1, y0), i01 = s.Idx(x0, y1), i11 = s.Idx(x1, y1);
        o.R[0] = (float)((s.R[i00] * (1 - tx) + s.R[i10] * tx) * (1 - ty) + (s.R[i01] * (1 - tx) + s.R[i11] * tx) * ty);
        o.G[0] = (float)((s.G[i00] * (1 - tx) + s.G[i10] * tx) * (1 - ty) + (s.G[i01] * (1 - tx) + s.G[i11] * tx) * ty);
        o.B[0] = (float)((s.B[i00] * (1 - tx) + s.B[i10] * tx) * (1 - ty) + (s.B[i01] * (1 - tx) + s.B[i11] * tx) * ty);
        return o;
    }

    // ---------------- crop (cover-fit wallpaper at the skin position) ----------------

    static Bitmap LoadBitmap(string path)
    {
        using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
        using (var ms = new MemoryStream())
        {
            fs.CopyTo(ms);
            ms.Position = 0;
            return new Bitmap(ms);
        }
    }

    static Img CropCover(string wallpaperPath, int screenW, int screenH, double x, double y, int w, int h)
    {
        var img = new Img(w, h);
        using (var bmp = LoadBitmap(wallpaperPath))
        {
            double s = Math.Max((double)screenW / bmp.Width, (double)screenH / bmp.Height);
            double dw = bmp.Width * s, dh = bmp.Height * s;
            double dx = (screenW - dw) / 2.0, dy = (screenH - dh) / 2.0;
            double sx = (x - dx) / s, sy = (y - dy) / s, sw = w / s, sh = h / s;

            using (var dst = new Bitmap(w, h, PixelFormat.Format32bppArgb))
            {
                using (var g = Graphics.FromImage(dst))
                {
                    g.CompositingMode = CompositingMode.SourceCopy;
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    using (var ia = new ImageAttributes())
                    {
                        ia.SetWrapMode(WrapMode.TileFlipXY);
                        g.DrawImage(bmp,
                            new Rectangle(0, 0, w, h),
                            (float)sx, (float)sy, (float)sw, (float)sh,
                            GraphicsUnit.Pixel, ia);
                    }
                }
                ReadInto(dst, img);
            }
        }
        return img;
    }

    static void ReadInto(Bitmap bmp, Img img)
    {
        var rect = new Rectangle(0, 0, img.W, img.H);
        var data = bmp.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        try
        {
            int stride = data.Stride;
            var buf = new byte[stride * img.H];
            Marshal.Copy(data.Scan0, buf, 0, buf.Length);
            for (int yy = 0; yy < img.H; yy++)
            {
                for (int xx = 0; xx < img.W; xx++)
                {
                    int o = yy * stride + xx * 4;
                    int i = img.Idx(xx, yy);
                    img.B[xx + yy * img.W] = buf[o] / 255f;
                    img.G[i] = buf[o + 1] / 255f;
                    img.R[i] = buf[o + 2] / 255f;
                }
            }
        }
        finally { bmp.UnlockBits(data); }
    }

    // ---------------- dual Kawase (5-tap down, 9-tap up) ----------------

    static Img Down(Img src)
    {
        int w = Math.Max(1, src.W / 2), h = Math.Max(1, src.H / 2);
        var dst = new Img(w, h);
        double hx = 0.5 / src.W, hy = 0.5 / src.H;
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++)
            {
                double u = (x + 0.5) / w, v = (y + 0.5) / h;
                double r = 0, g = 0, b = 0;
                Action<double, double, double> tap = (du, dv, wgt) =>
                {
                    var s = SampleBilinear(src, u + du, v + dv);
                    r += s.R[0] * wgt; g += s.G[0] * wgt; b += s.B[0] * wgt;
                };
                tap(0, 0, 4);
                tap(-hx, 0, 1); tap(hx, 0, 1);
                tap(hx, -hy, 1); tap(-hx, -hy, 1);
                int i = dst.Idx(x, y);
                dst.R[i] = (float)(r / 8.0); dst.G[i] = (float)(g / 8.0); dst.B[i] = (float)(b / 8.0);
            }
        return dst;
    }

    static Img Up(Img src, int w, int h)
    {
        var dst = new Img(w, h);
        double hx = 0.5 / w, hy = 0.5 / h;
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++)
            {
                double u = (x + 0.5) / w, v = (y + 0.5) / h;
                double r = 0, g = 0, b = 0;
                Action<double, double, double> tap = (du, dv, wgt) =>
                {
                    var s = SampleBilinear(src, u + du, v + dv);
                    r += s.R[0] * wgt; g += s.G[0] * wgt; b += s.B[0] * wgt;
                };
                tap(-hx * 2, 0, 1);
                tap(-hx, hy, 2);
                tap(0, hy * 2, 1);
                tap(hx, hy, 2);
                tap(hx * 2, 0, 1);
                tap(hx, -hy, 2);
                tap(0, -hy * 2, 1);
                tap(-hx, -hy, 2);
                int i = dst.Idx(x, y);
                dst.R[i] = (float)(r / 12.0); dst.G[i] = (float)(g / 12.0); dst.B[i] = (float)(b / 12.0);
            }
        return dst;
    }

    static int BlurIters(double radius)
    {
        if (radius <= 0) return 0;
        if (radius <= 2) return 1;
        if (radius <= 4) return 2;
        if (radius <= 8) return 3;
        if (radius <= 16) return 4;
        if (radius <= 32) return 5;
        return 6;
    }

    static Img Kawase(Img crop, double radius)
    {
        int iters = BlurIters(radius);
        if (iters == 0) return crop;
        var levels = new List<Img> { crop };
        var cur = crop;
        for (int i = 0; i < iters; i++)
        {
            cur = Down(cur);
            levels.Add(cur);
        }
        for (int i = levels.Count - 2; i >= 0; i--)
            cur = Up(cur, levels[i].W, levels[i].H);
        return cur;
    }

    // ---------------- squircle SDF ----------------

    static double Sdf(double px, double py, double hw, double hh, double radius, double roundness)
    {
        double n = Math.Max(roundness, 2.0);
        double r = Clamp(radius, 0, Math.Min(hw, hh));
        double qx = Math.Abs(px) - hw + r;
        double qy = Math.Abs(py) - hh + r;
        if (qx > 0 && qy > 0)
        {
            double arc = Math.Pow(Math.Pow(qx, n) + Math.Pow(qy, n), 1.0 / n);
            double gx = Math.Pow(qx / arc, n - 1.0), gy = Math.Pow(qy / arc, n - 1.0);
            double gl = Math.Sqrt(gx * gx + gy * gy);
            return (arc - r) / Math.Max(gl, 1e-3);
        }
        double mx = Math.Max(qx, 0), my = Math.Max(qy, 0);
        return Math.Sqrt(mx * mx + my * my) + Math.Min(Math.Max(qx, qy), 0) - r;
    }

    static double SdfNormal(double px, double py, double hw, double hh, double radius, double roundness,
                            out double nx, out double ny)
    {
        double d = Sdf(px, py, hw, hh, radius, roundness);
        double e = 0.35;
        double dx = Sdf(px + e, py, hw, hh, radius, roundness) - Sdf(px - e, py, hw, hh, radius, roundness);
        double dy = Sdf(px, py + e, hw, hh, radius, roundness) - Sdf(px, py - e, hw, hh, radius, roundness);
        double len = Math.Sqrt(dx * dx + dy * dy);
        if (len < 1e-6) { nx = 0; ny = 0; } else { nx = dx / len; ny = dy / len; }
        return d;
    }

    // ---------------- main ----------------

    // "#rrggbb" -> (r,g,b) in 0..1; returns the fallbacks when empty or invalid.
    static Tuple<double, double, double> ParseHex(string hex, double dfR, double dfG, double dfB)
    {
        if (string.IsNullOrWhiteSpace(hex)) return Tuple.Create(dfR, dfG, dfB);
        try
        {
            var c = ColorTranslator.FromHtml(hex.StartsWith("#") ? hex : "#" + hex);
            return Tuple.Create(c.R / 255.0, c.G / 255.0, c.B / 255.0);
        }
        catch { return Tuple.Create(dfR, dfG, dfB); }
    }

    public static void Render(
        string wallpaperPath, int screenW, int screenH, double skinX, double skinY,
        int w, int h, double radius, double roundness, double refractThickness, double refractIOR,
        double refractScale, double chromaStrength,
        string tintHex, string tintBottomHex, double tintAlpha, double specStrength,
        double blurRadius, bool solidMode,
        string overlayHex, double overlayAlpha, string outPath)
    {
        const int SS = 2; // supersample for anti-aliased silhouette + specs

        Img backdrop = null;
        if (!solidMode && !string.IsNullOrEmpty(wallpaperPath) && File.Exists(wallpaperPath))
        {
            try { backdrop = Kawase(CropCover(wallpaperPath, screenW, screenH, skinX, skinY, w, h), blurRadius); }
            catch { backdrop = null; }
        }

        // Tint: glass uses the album-art colour at tintAlpha; solid mode is the
        // same colour fully opaque. A bottom colour turns the fill into a
        // vertical gradient, mirroring the shader's tint / tintBottom pair.
        var tintTop = ParseHex(tintHex, 0, 0, 0);
        var tintBot = ParseHex(tintBottomHex, double.NaN, double.NaN, double.NaN);
        bool hasTintBottom = !double.IsNaN(tintBot.Item1);
        var overlay = ParseHex(overlayHex, 0, 0, 0);
        bool hasOverlay = !double.IsNaN(overlay.Item1) && overlayAlpha > 0;
        double tintA = solidMode ? 1.0 : tintAlpha;

        var outImg = new Img(w * SS, h * SS);
        double hw = w * SS / 2.0, hh = h * SS / 2.0;
        double sizeW = w * SS, sizeH = h * SS;
        // scale the shader's pixel-space parameters with the supersample factor
        double refr = refractThickness * SS;
        double refrScale = refractScale * SS;
        double specPx = 3.0 * SS, specFeather = 2.0 * SS;

        double bx = hw, by = hh;
        double lightX = -bx * 1.2, lightY = by * 1.2;
        double taper = Math.Max(sizeW, sizeH) * 0.7;

        double bR = hasTintBottom ? tintBot.Item1 : tintTop.Item1;
        double bG = hasTintBottom ? tintBot.Item2 : tintTop.Item2;
        double bB = hasTintBottom ? tintBot.Item3 : tintTop.Item3;

        for (int y = 0; y < outImg.H; y++)
        {
            for (int x = 0; x < outImg.W; x++)
            {
                double px = x + 0.5 - hw, py = y + 0.5 - hh;
                double nx, ny;
                double d = SdfNormal(px, py, hw, hh, radius * SS, roundness, out nx, out ny);
                if (d > 1.5 * SS) continue;

                double depthPx = -d;
                double u = (x + 0.5) / sizeW, v = (y + 0.5) / sizeH;
                double r, g, b;

                // tint gradient down the card (shader: mix(tint, tintBottom, uv.y))
                double tv = hasTintBottom ? v : 0.0;
                double tintR = tintTop.Item1 * (1 - tv) + bR * tv;
                double tintG = tintTop.Item2 * (1 - tv) + bG * tv;
                double tintB = tintTop.Item3 * (1 - tv) + bB * tv;

                if (solidMode)
                {
                    r = tintR; g = tintG; b = tintB;
                }
                else if (backdrop == null)
                {
                    // no wallpaper available: the QML fallback translucent plate
                    r = g = b = 0.0;
                    tintA = 0.55;
                }
                else if (refr <= 0 || depthPx >= refr)
                {
                    var s = SampleBilinear(backdrop, u, v);
                    r = s.R[0]; g = s.G[0]; b = s.B[0];
                    r = r * (1 - tintA) + tintR * tintA;
                    g = g * (1 - tintA) + tintG * tintA;
                    b = b * (1 - tintA) + tintB * tintA;
                }
                else
                {
                    double t = Clamp(depthPx / refr, 0, 1);
                    double sinI = (1 - t) * (1 - t);
                    double thI = Math.Asin(Clamp(sinI, 0, 1));
                    double thT = Math.Asin(Clamp(sinI / refractIOR, 0, 1));
                    double mag = Math.Tan(thI - thT);
                    double disX = -nx * mag * refrScale / sizeW;
                    double disY = -ny * mag * refrScale / sizeH;
                    double edgeWeight = 1 - t;
                    double chromaPx = chromaStrength * refr * 0.35 * edgeWeight;
                    double cX = -nx * chromaPx / sizeW, cY = -ny * chromaPx / sizeH;

                    var sr = SampleBilinear(backdrop, u + disX + cX, v + disY + cY);
                    var sg = SampleBilinear(backdrop, u + disX, v + disY);
                    var sb = SampleBilinear(backdrop, u + disX - cX, v + disY - cY);
                    r = sr.R[0]; g = sg.G[0]; b = sb.B[0];
                    r = r * (1 - tintA) + tintR * tintA;
                    g = g * (1 - tintA) + tintG * tintA;
                    b = b * (1 - tintA) + tintB * tintA;
                }

                // lyrics mode: bottom-weighted darkening toward the sampled colour
                if (hasOverlay)
                {
                    double darkenT = SmoothStep(1.0 - overlayAlpha, 1.0, v);
                    r = r * (1 - darkenT) + overlay.Item1 * darkenT;
                    g = g * (1 - darkenT) + overlay.Item2 * darkenT;
                    b = b * (1 - darkenT) + overlay.Item3 * darkenT;
                }

                // edge lip specular (directional)
                double lip = 1 - SmoothStep(0, 3 * SS, Math.Max(depthPx, 0));
                double lx = -0.45, ly = 0.90, ll = Math.Sqrt(lx * lx + ly * ly);
                double dot = (nx * lx + ny * ly) / ll;
                double facing = 0.35 + 0.65 * Clamp(dot * 0.5 + 0.5, 0, 1);
                double edgeI = lip * facing * specStrength * 0.10;

                // free-following corner specular, resting at bottom-left
                double primary = Math.Exp(-Math.Sqrt((px - lightX) * (px - lightX) + (py - lightY) * (py - lightY)) / taper);
                double secondary = Math.Exp(-Math.Sqrt((px + lightX) * (px + lightX) + (py + lightY) * (py + lightY)) / taper) * 0.65;
                double strokeW = Math.Max(primary, secondary) * specPx;
                double stroke = 1 - SmoothStep(strokeW - specFeather, strokeW, Math.Max(depthPx, 0));
                double cornerI = stroke * specStrength * 0.55;

                double spec = edgeI + cornerI;
                r += spec; g += spec * 0.98; b += spec * 0.94;

                double mask = 1 - SmoothStep(-0.5 * SS, 0.5 * SS, d);
                int i = outImg.Idx(x, y);
                outImg.R[i] = (float)(r * mask);
                outImg.G[i] = (float)(g * mask);
                outImg.B[i] = (float)(b * mask);
                outImg.A[i] = (float)mask;
            }
        }

        // box-downsample SS -> final, write PNG
        using (var bmp = new Bitmap(w, h, PixelFormat.Format32bppArgb))
        {
            var rect = new Rectangle(0, 0, w, h);
            var data = bmp.LockBits(rect, ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
            try
            {
                var buf = new byte[data.Stride * h];
                for (int y = 0; y < h; y++)
                {
                    for (int x = 0; x < w; x++)
                    {
                        double r = 0, g = 0, b = 0, a = 0;
                        for (int sy = 0; sy < SS; sy++)
                            for (int sx = 0; sx < SS; sx++)
                            {
                                int i = (y * SS + sy) * outImg.W + (x * SS + sx);
                                r += outImg.R[i]; g += outImg.G[i]; b += outImg.B[i]; a += outImg.A[i];
                            }
                        double n = SS * SS;
                        r /= n; g /= n; b /= n; a /= n;
                        int o = y * data.Stride + x * 4;
                        // premultiplied -> straight alpha for PNG
                        double ia = a > 1e-6 ? 1.0 / a : 0.0;
                        buf[o] = (byte)Clamp(Math.Round(b * ia * 255), 0, 255);
                        buf[o + 1] = (byte)Clamp(Math.Round(g * ia * 255), 0, 255);
                        buf[o + 2] = (byte)Clamp(Math.Round(r * ia * 255), 0, 255);
                        buf[o + 3] = (byte)Clamp(Math.Round(a * 255), 0, 255);
                    }
                }
                Marshal.Copy(buf, 0, data.Scan0, buf.Length);
            }
            finally { bmp.UnlockBits(data); }

            var dir = Path.GetDirectoryName(outPath);
            if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir)) Directory.CreateDirectory(dir);
            bmp.Save(outPath, ImageFormat.Png);
        }
    }
}
