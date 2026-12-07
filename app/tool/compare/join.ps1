# Side-by-side of a mockup PNG and a phone screenshot, with a difference panel.
#   powershell -File tool/compare/join.ps1 -Mockup a.png -Shot b.png -Out out.png
param(
  [Parameter(Mandatory = $true)][string]$Mockup,
  [Parameter(Mandatory = $true)][string]$Shot,
  [Parameter(Mandatory = $true)][string]$Out,
  [int]$Threshold = 24
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @"
using System; using System.Drawing; using System.Drawing.Imaging; using System.Runtime.InteropServices;
public static class SereneJoin {
  static byte[] Px(Bitmap b, out int stride) {
    var d = b.LockBits(new Rectangle(0, 0, b.Width, b.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
    stride = d.Stride; var a = new byte[d.Stride * b.Height]; Marshal.Copy(d.Scan0, a, 0, a.Length); b.UnlockBits(d); return a;
  }
  public static double Run(string ma, string sh, string outp, int thr) {
    var a = new Bitmap(ma); var raw = new Bitmap(sh);
    int w = a.Width; int hb = (int)Math.Round(raw.Height * (double)w / raw.Width);
    var b = new Bitmap(w, hb, PixelFormat.Format32bppArgb);
    using (var g = Graphics.FromImage(b)) { g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic; g.DrawImage(raw, 0, 0, w, hb); }
    int h = Math.Max(a.Height, hb);
    var a32 = new Bitmap(w, a.Height, PixelFormat.Format32bppArgb); using (var g = Graphics.FromImage(a32)) g.DrawImage(a, 0, 0, w, a.Height);
    int sa, sb; var pa = Px(a32, out sa); var pb = Px(b, out sb);
    var diff = new Bitmap(w, h, PixelFormat.Format32bppArgb);
    var dd = diff.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
    var pd = new byte[dd.Stride * h]; long differ = 0;
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
      int o = y * dd.Stride + x * 4; bool inA = y < a.Height, inB = y < hb; int d = 255;
      if (inA && inB) { int ia = y * sa + x * 4, ib = y * sb + x * 4;
        d = Math.Max(Math.Abs(pa[ia] - pb[ib]), Math.Max(Math.Abs(pa[ia + 1] - pb[ib + 1]), Math.Abs(pa[ia + 2] - pb[ib + 2]))); }
      if (d > thr) { differ++; pd[o] = 200; pd[o + 1] = 0; pd[o + 2] = 255; }
      else if (inB) { int ib = y * sb + x * 4; byte gr = (byte)((pb[ib] + pb[ib + 1] + pb[ib + 2]) / 12); pd[o] = gr; pd[o + 1] = gr; pd[o + 2] = gr; }
      pd[o + 3] = 255;
    }
    Marshal.Copy(pd, 0, dd.Scan0, pd.Length); diff.UnlockBits(dd);
    double pct = differ * 100.0 / (w * (double)h);
    int gap = 24, head = 96; var sheet = new Bitmap(w * 3 + gap * 2, h + head);
    using (var g = Graphics.FromImage(sheet)) {
      g.Clear(Color.Black); var f = new Font("Segoe UI", 28, FontStyle.Bold); var br = new SolidBrush(Color.FromArgb(244, 241, 234));
      g.DrawString("Mockup", f, br, 20, 20); g.DrawString("Phone", f, br, w + gap + 20, 20);
      g.DrawString(String.Format("Difference: {0:0.00}% of pixels", pct), f, br, 2 * (w + gap) + 20, 20);
      g.DrawImage(a32, 0, head); g.DrawImage(b, w + gap, head); g.DrawImage(diff, 2 * (w + gap), head);
    }
    System.IO.Directory.CreateDirectory(System.IO.Path.GetDirectoryName(System.IO.Path.GetFullPath(outp)));
    sheet.Save(outp, ImageFormat.Png); return pct;
  }
}
"@
$pct = [SereneJoin]::Run((Resolve-Path $Mockup).Path, (Resolve-Path $Shot).Path, [System.IO.Path]::GetFullPath($Out), $Threshold)
"{0:0.00}% of pixels differ -> {1}" -f $pct, $Out
