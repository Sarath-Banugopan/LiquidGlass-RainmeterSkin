// Image helpers for the macOS Music Rainmeter port.
//
// Two jobs:
//   * PrepareArt  — album art, cover-fit and masked to the plasmoid's shapes:
//                   "thumb" = rounded rect (Wide/Tall/Bar art), "card" =
//                   squircle with the baked black gradient the Square layout
//                   paints over the art.
//   * Sample      — the plasmoid's median-cut palette (main.qml onPaint),
//                   which drives the glass tint and the accent colour.
//
// The shapes use the same SDF as the glass shader so a card and the glass
// card under it line up exactly.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;

public static class ImageTools
{
    // ---------------- shape SDF (mirrors GlassGen) ----------------

    static double Clamp(double v, double a, double b) { return v < a ? a : (v > b ? b : v); }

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

    static double SmoothStep(double a, double b, double x)
    {
        double t = Clamp((x - a) / (b - a), 0.0, 1.0);
        return t * t * (3.0 - 2.0 * t);
    }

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

    // Cover-fit: fill w×h, centre-crop the overflow (QML PreserveAspectCrop).
    static Bitmap CoverFit(Bitmap src, int w, int h)
    {
        double s = Math.Max((double)w / src.Width, (double)h / src.Height);
        double sw = w / s, sh = h / s;
        double sx = (src.Width - sw) / 2.0, sy = (src.Height - sh) / 2.0;

        var dst = new Bitmap(w, h, PixelFormat.Format32bppArgb);
        using (var g = Graphics.FromImage(dst))
        {
            g.CompositingMode = CompositingMode.SourceCopy;
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            using (var ia = new ImageAttributes())
            {
                ia.SetWrapMode(WrapMode.TileFlipXY);
                g.DrawImage(src, new Rectangle(0, 0, w, h),
                    (float)sx, (float)sy, (float)sw, (float)sh,
                    GraphicsUnit.Pixel, ia);
            }
        }
        return dst;
    }

    // ---------------- art preparation ----------------

    // gradientSpec: "pos:alpha,pos:alpha,..." black stops (Square layout overlay).
    public static string PrepareArt(string src, string dest, int w, int h,
        double radius, double roundness, string mode, string gradientSpec)
    {
        if (!File.Exists(src)) return "";
        if (w <= 0 || h <= 0) return "";

        Bitmap baseBmp = null;
        try
        {
            using (var loaded = LoadBitmap(src)) baseBmp = CoverFit(loaded, w, h);

            var stops = ParseStops(gradientSpec);
            bool card = string.Equals(mode, "card", StringComparison.OrdinalIgnoreCase);
            double hw = w / 2.0, hh = h / 2.0;
            double r = Clamp(radius, 0, Math.Min(hw, hh));

            using (var outBmp = new Bitmap(w, h, PixelFormat.Format32bppArgb))
            {
                var rect = new Rectangle(0, 0, w, h);
                var data = outBmp.LockBits(rect, ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
                try
                {
                    var dst = new byte[data.Stride * h];
                    var srcData = baseBmp.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
                    var sbuf = new byte[srcData.Stride * h];
                    Marshal.Copy(srcData.Scan0, sbuf, 0, sbuf.Length);
                    baseBmp.UnlockBits(srcData);
                    int sstride = srcData.Stride;

                    for (int y = 0; y < h; y++)
                    {
                        double v = (y + 0.5) / h;
                        double dark = 0.0;
                        if (card && stops.Count > 0) dark = StopAt(stops, v);

                        for (int x = 0; x < w; x++)
                        {
                            double px = x + 0.5 - hw, py = y + 0.5 - hh;
                            double d = Sdf(px, py, hw, hh, r, card ? roundness : 2.0);
                            // ~1px feather, matching the shader's AA mask
                            double mask = 1.0 - SmoothStep(-0.5, 0.5, d);

                            int so = y * sstride + x * 4;
                            double b = sbuf[so] / 255.0, gg = sbuf[so + 1] / 255.0, rr = sbuf[so + 2] / 255.0;
                            if (card)
                            {
                                rr *= (1 - dark); gg *= (1 - dark); b *= (1 - dark);
                            }
                            rr *= mask; gg *= mask; b *= mask;

                            int o = y * data.Stride + x * 4;
                            dst[o] = (byte)Clamp(Math.Round(b * 255), 0, 255);
                            dst[o + 1] = (byte)Clamp(Math.Round(gg * 255), 0, 255);
                            dst[o + 2] = (byte)Clamp(Math.Round(rr * 255), 0, 255);
                            dst[o + 3] = (byte)Clamp(Math.Round(mask * 255), 0, 255);
                        }
                    }

                    Marshal.Copy(dst, 0, data.Scan0, dst.Length);
                }
                finally { outBmp.UnlockBits(data); }

                var dir = Path.GetDirectoryName(dest);
                if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir)) Directory.CreateDirectory(dir);
                outBmp.Save(dest, ImageFormat.Png);
            }
            return dest;
        }
        catch { return ""; }
        finally { if (baseBmp != null) baseBmp.Dispose(); }
    }

    static List<KeyValuePair<double, double>> ParseStops(string spec)
    {
        var list = new List<KeyValuePair<double, double>>();
        if (string.IsNullOrEmpty(spec)) return list;
        foreach (var part in spec.Split(','))
        {
            var bits = part.Split(':');
            if (bits.Length != 2) continue;
            double p, a;
            if (!double.TryParse(bits[0], NumberStyles.Float, CultureInfo.InvariantCulture, out p)) continue;
            if (!double.TryParse(bits[1], NumberStyles.Float, CultureInfo.InvariantCulture, out a)) continue;
            list.Add(new KeyValuePair<double, double>(p, a));
        }
        list.Sort((a, b) => a.Key.CompareTo(b.Key));
        return list;
    }

    static double StopAt(List<KeyValuePair<double, double>> stops, double t)
    {
        if (t <= stops[0].Key) return stops[0].Value;
        for (int i = 1; i < stops.Count; i++)
        {
            if (t <= stops[i].Key)
            {
                var a = stops[i - 1];
                var b = stops[i];
                double span = Math.Max(1e-6, b.Key - a.Key);
                double f = (t - a.Key) / span;
                return a.Value + (b.Value - a.Value) * f;
            }
        }
        return stops[stops.Count - 1].Value;
    }

    // ---------------- palette (main.qml onPaint) ----------------

    sealed class Bucket
    {
        public double R, G, B, H, S, L, Lum;
        public int Count;
    }

    static double Hue(double r, double g, double b, double mx, double mn)
    {
        double dd = mx - mn;
        if (dd <= 1e-9) return 0;
        double h;
        if (Math.Abs(mx - r) < 1e-9) h = ((g - b) / dd + (g < b ? 6 : 0)) / 6;
        else if (Math.Abs(mx - g) < 1e-9) h = ((b - r) / dd + 2) / 6;
        else h = ((r - g) / dd + 4) / 6;
        return h;
    }

    static double Sat(double mx, double mn, double l)
    {
        if (mx - mn <= 1e-9) return 0;
        double dd = mx - mn;
        return l > 0.5 ? dd / (2 - mx - mn) : dd / (mx + mn);
    }

    static void HslToRgb(double h, double s, double l, out double r, out double g, out double b)
    {
        double c = (1 - Math.Abs(2 * l - 1)) * s;
        double x = c * (1 - Math.Abs((h * 6) % 2 - 1));
        double m = l - c / 2;
        int sector = (int)Math.Floor(h * 6) % 6;
        if (sector < 0) sector += 6;
        switch (sector)
        {
            case 0: r = c; g = x; b = 0; break;
            case 1: r = x; g = c; b = 0; break;
            case 2: r = 0; g = c; b = x; break;
            case 3: r = 0; g = x; b = c; break;
            case 4: r = x; g = 0; b = c; break;
            default: r = c; g = 0; b = x; break;
        }
        r += m; g += m; b += m;
    }

    // Median cut, same recursion depth (3 -> 8 buckets) as the QML.
    static List<Bucket> MedianCut(List<double[]> px, int depth)
    {
        if (depth == 0 || px.Count == 0)
        {
            double rs = 0, gs = 0, bs = 0;
            foreach (var p in px) { rs += p[0]; gs += p[1]; bs += p[2]; }
            int n = Math.Max(1, px.Count);
            var b = new Bucket { R = rs / n / 255.0, G = gs / n / 255.0, B = bs / n / 255.0, Count = px.Count };
            return new List<Bucket> { b };
        }

        double rMin = 255, rMax = 0, gMin = 255, gMax = 0, bMin = 255, bMax = 0;
        foreach (var p in px)
        {
            if (p[0] < rMin) rMin = p[0]; if (p[0] > rMax) rMax = p[0];
            if (p[1] < gMin) gMin = p[1]; if (p[1] > gMax) gMax = p[1];
            if (p[2] < bMin) bMin = p[2]; if (p[2] > bMax) bMax = p[2];
        }
        double rR = rMax - rMin, gR = gMax - gMin, bR = bMax - bMin;
        int ch = (rR >= gR && rR >= bR) ? 0 : (gR >= bR ? 1 : 2);

        px.Sort((a, b) => a[ch].CompareTo(b[ch]));
        int mid = px.Count / 2;
        if (mid <= 0 || mid >= px.Count) mid = Math.Max(1, px.Count / 2);

        var left = px.GetRange(0, mid);
        var right = px.GetRange(mid, px.Count - mid);
        var result = MedianCut(left, depth - 1);
        result.AddRange(MedianCut(right, depth - 1));
        return result;
    }

    static string Hex(double r, double g, double b)
    {
        int R = (int)Clamp(Math.Round(r * 255), 0, 255);
        int G = (int)Clamp(Math.Round(g * 255), 0, 255);
        int B = (int)Clamp(Math.Round(b * 255), 0, 255);
        return string.Format("#{0:x2}{1:x2}{2:x2}", R, G, B);
    }

    // Returns "tint|gradTop|gradBottom|primary|0/1(isDark)"
    public static string Sample(string path)
    {
        if (!File.Exists(path)) return "#000000|#1a1b1e|#0e0f11|#ffffff|1";

        var px = new List<double[]>();
        try
        {
            using (var loaded = LoadBitmap(path))
            using (var small = CoverFit(loaded, 64, 64))
            {
                var rect = new Rectangle(0, 0, 64, 64);
                var data = small.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
                try
                {
                    var buf = new byte[data.Stride * 64];
                    Marshal.Copy(data.Scan0, buf, 0, buf.Length);
                    for (int y = 0; y < 64; y++)
                        for (int x = 0; x < 64; x++)
                        {
                            int o = y * data.Stride + x * 4;
                            if (buf[o + 3] < 128) continue;
                            px.Add(new double[] { buf[o + 2], buf[o + 1], buf[o] });
                        }
                }
                finally { small.UnlockBits(data); }
            }
        }
        catch { }

        if (px.Count == 0) return "#000000|#1a1b1e|#0e0f11|#ffffff|1";

        var buckets = MedianCut(px, 3);

        int accentIdx = 0;
        double maxScore = -1;
        double satSum = 0;
        for (int i = 0; i < buckets.Count; i++)
        {
            var b = buckets[i];
            double mx = Math.Max(b.R, Math.Max(b.G, b.B));
            double mn = Math.Min(b.R, Math.Min(b.G, b.B));
            b.L = (mx + mn) / 2;
            b.S = Sat(mx, mn, b.L);
            b.H = Hue(b.R, b.G, b.B, mx, mn);
            b.Lum = 0.299 * b.R + 0.587 * b.G + 0.114 * b.B;
            double score = b.S * (0.3 + 0.7 * (1 - Math.Abs(2 * b.L - 1)));
            if (score > maxScore) { maxScore = score; accentIdx = i; }
            satSum += b.S;
        }

        var byCount = new List<Bucket>(buckets);
        byCount.Sort((a, b) => b.Count.CompareTo(a.Count));
        var dominant = byCount[0];
        var secondary = byCount.Count > 1 ? byCount[1] : byCount[0];
        var accent = buckets[accentIdx];

        bool isMono = (satSum / buckets.Count) < 0.12;
        double r, g, b2;

        string tint, gradTop, gradBottom, primary;
        if (isMono)
        {
            HslToRgb(0, 0, Math.Min(dominant.L, 0.30), out r, out g, out b2);
            tint = Hex(r, g, b2);
            HslToRgb(0, 0, 0.15 + dominant.L * 0.35, out r, out g, out b2); gradTop = Hex(r, g, b2);
            HslToRgb(0, 0, 0.06 + dominant.L * 0.20, out r, out g, out b2); gradBottom = Hex(r, g, b2);
            primary = "#ffffff";
        }
        else
        {
            HslToRgb(accent.H, Math.Min(accent.S, 0.5), Math.Min(accent.L, 0.30), out r, out g, out b2);
            tint = Hex(r, g, b2);
            HslToRgb(dominant.H, Math.Max(dominant.S, 0.30), 0.15 + dominant.L * 0.35, out r, out g, out b2);
            gradTop = Hex(r, g, b2);
            HslToRgb(secondary.H, Math.Max(secondary.S, 0.25), 0.06 + secondary.L * 0.20, out r, out g, out b2);
            gradBottom = Hex(r, g, b2);
            HslToRgb(accent.H, Math.Max(accent.S, 0.55), Math.Max(accent.L, 0.75), out r, out g, out b2);
            primary = Hex(r, g, b2);
        }

        string isDark = dominant.Lum < 0.5 ? "1" : "0";
        return string.Join("|", new[] { tint, gradTop, gradBottom, primary, isDark });
    }
}
