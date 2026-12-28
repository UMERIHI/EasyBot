using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

namespace GhostBotWin
{
    // =========================================================================
    // Win32 Native Interop (Layered Window + True Taskbar-Hiding Vault)
    // =========================================================================
    internal static class NativeMethods
    {
        public const int WS_EX_LAYERED = 0x00080000;
        public const int WS_EX_TOPMOST = 0x00000008;
        public const int WS_EX_TOOLWINDOW = 0x00000080;
        public const int WS_EX_TRANSPARENT = 0x00000020;
        public const int WS_EX_NOACTIVATE = 0x08000000;

        public const int GWL_EXSTYLE = -20;

        public const byte AC_SRC_OVER = 0x00;
        public const byte AC_SRC_ALPHA = 0x01;
        public const int ULW_ALPHA = 0x02;

        public const int SW_HIDE = 0;
        public const int SW_SHOW = 5;
        public const int SW_RESTORE = 9;

        [StructLayout(LayoutKind.Sequential)]
        public struct POINT
        {
            public int x;
            public int y;
            public POINT(int x, int y) { this.x = x; this.y = y; }
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct SIZE
        {
            public int cx;
            public int cy;
            public SIZE(int cx, int cy) { this.cx = cx; this.cy = cy; }
        }

        [StructLayout(LayoutKind.Sequential, Pack = 1)]
        public struct BLENDFUNCTION
        {
            public byte BlendOp;
            public byte BlendFlags;
            public byte SourceConstantAlpha;
            public byte AlphaFormat;
        }

        public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool UpdateLayeredWindow(
            IntPtr hwnd, IntPtr hdcDst, ref POINT pptDst, ref SIZE psize,
            IntPtr hdcSrc, ref POINT pptSrc, int crKey, ref BLENDFUNCTION pblend, int dwFlags);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern IntPtr GetDC(IntPtr hWnd);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);

        [DllImport("gdi32.dll", SetLastError = true)]
        public static extern IntPtr CreateCompatibleDC(IntPtr hDC);

        [DllImport("gdi32.dll", SetLastError = true)]
        public static extern bool DeleteDC(IntPtr hdc);

        [DllImport("gdi32.dll", SetLastError = true)]
        public static extern IntPtr SelectObject(IntPtr hDC, IntPtr hObject);

        [DllImport("gdi32.dll", SetLastError = true)]
        public static extern bool DeleteObject(IntPtr hObject);

        [DllImport("user32.dll")]
        public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

        [DllImport("user32.dll")]
        public static extern bool IsWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetWindowTextLength(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll")]
        public static extern int GetWindowLong(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll")]
        public static extern IntPtr GetShellWindow();

        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool DestroyIcon(IntPtr hIcon);

        public static void ApplyLayeredBitmap(IntPtr hwnd, Bitmap bmp, int screenX, int screenY)
        {
            IntPtr screenDc = GetDC(IntPtr.Zero);
            IntPtr memDc = CreateCompatibleDC(screenDc);
            IntPtr hBitmap = IntPtr.Zero;
            IntPtr oldBitmap = IntPtr.Zero;
            try
            {
                hBitmap = bmp.GetHbitmap(Color.FromArgb(0));
                oldBitmap = SelectObject(memDc, hBitmap);
                SIZE size = new SIZE(bmp.Width, bmp.Height);
                POINT pointSource = new POINT(0, 0);
                POINT topPos = new POINT(screenX, screenY);
                BLENDFUNCTION blend = new BLENDFUNCTION();
                blend.BlendOp = AC_SRC_OVER;
                blend.BlendFlags = 0;
                blend.SourceConstantAlpha = 255;
                blend.AlphaFormat = AC_SRC_ALPHA;
                UpdateLayeredWindow(hwnd, screenDc, ref topPos, ref size, memDc, ref pointSource, 0, ref blend, ULW_ALPHA);
            }
            finally
            {
                ReleaseDC(IntPtr.Zero, screenDc);
                if (hBitmap != IntPtr.Zero)
                {
                    SelectObject(memDc, oldBitmap);
                    DeleteObject(hBitmap);
                }
                DeleteDC(memDc);
            }
        }
    }

    // =========================================================================
    // Settings Persistence (%APPDATA%\GhostBot\settings.ini)
    // =========================================================================
    public class GhostSettings
    {
        public bool PatrolEnabled = true;
        public bool CursorTrackEnabled = true;
        public bool RandomShootEnabled = true;
        public bool DragCrashEnabled = true;
        public bool AutoHideMinimizedVault = true;
        public float Scale = 1.0f;
        public float WalkSpeed = 72.0f;
        public int TargetFps = 60;
        public string BotTarget = "https://grok.com";
        public List<string> VaultProcesses = new List<string>();

        public static string SettingsPath
        {
            get
            {
                string dir = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
                    "GhostBot");
                if (!Directory.Exists(dir)) Directory.CreateDirectory(dir);
                return Path.Combine(dir, "settings.ini");
            }
        }

        public static GhostSettings Load()
        {
            GhostSettings s = new GhostSettings();
            try
            {
                string path = SettingsPath;
                if (!File.Exists(path)) return s;
                string[] lines = File.ReadAllLines(path, Encoding.UTF8);
                for (int i = 0; i < lines.Length; i++)
                {
                    string line = lines[i].Trim();
                    int eq = line.IndexOf('=');
                    if (eq <= 0) continue;
                    string k = line.Substring(0, eq).Trim();
                    string v = line.Substring(eq + 1).Trim();
                    if (k == "PatrolEnabled") bool.TryParse(v, out s.PatrolEnabled);
                    else if (k == "CursorTrackEnabled") bool.TryParse(v, out s.CursorTrackEnabled);
                    else if (k == "RandomShootEnabled") bool.TryParse(v, out s.RandomShootEnabled);
                    else if (k == "DragCrashEnabled") bool.TryParse(v, out s.DragCrashEnabled);
                    else if (k == "AutoHideMinimizedVault") bool.TryParse(v, out s.AutoHideMinimizedVault);
                    else if (k == "Scale") float.TryParse(v, out s.Scale);
                    else if (k == "WalkSpeed") float.TryParse(v, out s.WalkSpeed);
                    else if (k == "TargetFps") int.TryParse(v, out s.TargetFps);
                    else if (k == "BotTarget") s.BotTarget = v;
                    else if (k == "VaultProcesses")
                    {
                        s.VaultProcesses.Clear();
                        if (!string.IsNullOrEmpty(v))
                        {
                            string[] parts = v.Split(new char[] { '|' }, StringSplitOptions.RemoveEmptyEntries);
                            for (int j = 0; j < parts.Length; j++)
                            {
                                string p = parts[j].Trim().ToLowerInvariant();
                                if (p.Length > 0 && !s.VaultProcesses.Contains(p))
                                    s.VaultProcesses.Add(p);
                            }
                        }
                    }
                }
            }
            catch { }
            if (s.Scale < 0.6f) s.Scale = 0.6f;
            if (s.Scale > 1.5f) s.Scale = 1.5f;
            if (s.WalkSpeed < 30f) s.WalkSpeed = 30f;
            if (s.WalkSpeed > 180f) s.WalkSpeed = 180f;
            if (s.TargetFps != 30 && s.TargetFps != 60) s.TargetFps = 60;
            return s;
        }

        public void Save()
        {
            try
            {
                StringBuilder sb = new StringBuilder();
                sb.AppendLine("PatrolEnabled=" + PatrolEnabled);
                sb.AppendLine("CursorTrackEnabled=" + CursorTrackEnabled);
                sb.AppendLine("RandomShootEnabled=" + RandomShootEnabled);
                sb.AppendLine("DragCrashEnabled=" + DragCrashEnabled);
                sb.AppendLine("AutoHideMinimizedVault=" + AutoHideMinimizedVault);
                sb.AppendLine("Scale=" + Scale.ToString("0.00"));
                sb.AppendLine("WalkSpeed=" + WalkSpeed.ToString("0"));
                sb.AppendLine("TargetFps=" + TargetFps);
                sb.AppendLine("BotTarget=" + (BotTarget ?? ""));
                sb.AppendLine("VaultProcesses=" + string.Join("|", VaultProcesses.ToArray()));
                File.WriteAllText(SettingsPath, sb.ToString(), Encoding.UTF8);
            }
            catch { }
        }
    }

    // =========================================================================
    // TRUE Windows Hidden-Apps Vault Manager (SW_HIDE -> off screen & taskbar!)
    // =========================================================================
    public class WindowEntry
    {
        public IntPtr Hwnd;
        public string ProcessName;
        public string Title;
        public override string ToString()
        {
            return string.Format("{0} — {1}", ProcessName, Title);
        }
    }

    public class VaultManager
    {
        private readonly GhostSettings _settings;
        private readonly Dictionary<IntPtr, WindowEntry> _hiddenWindows = new Dictionary<IntPtr, WindowEntry>();
        private readonly Dictionary<IntPtr, DateTime> _restoreGrace = new Dictionary<IntPtr, DateTime>();
        private readonly uint _ownPid;

        public VaultManager(GhostSettings settings)
        {
            _settings = settings;
            _ownPid = (uint)Process.GetCurrentProcess().Id;
        }

        public List<WindowEntry> GetHiddenWindows()
        {
            List<IntPtr> dead = new List<IntPtr>();
            List<WindowEntry> result = new List<WindowEntry>();
            foreach (KeyValuePair<IntPtr, WindowEntry> kv in _hiddenWindows)
            {
                if (!NativeMethods.IsWindow(kv.Key))
                {
                    dead.Add(kv.Key);
                }
                else
                {
                    result.Add(kv.Value);
                }
            }
            for (int i = 0; i < dead.Count; i++) _hiddenWindows.Remove(dead[i]);
            return result;
        }

        public int HiddenCount
        {
            get { return GetHiddenWindows().Count; }
        }

        public List<WindowEntry> EnumerateOpenAppWindows()
        {
            List<WindowEntry> list = new List<WindowEntry>();
            IntPtr shellWnd = NativeMethods.GetShellWindow();

            NativeMethods.EnumWindows(delegate(IntPtr hWnd, IntPtr lParam)
            {
                if (hWnd == shellWnd) return true;
                if (!NativeMethods.IsWindowVisible(hWnd)) return true;

                int exStyle = NativeMethods.GetWindowLong(hWnd, NativeMethods.GWL_EXSTYLE);
                if ((exStyle & NativeMethods.WS_EX_TOOLWINDOW) != 0) return true;

                int len = NativeMethods.GetWindowTextLength(hWnd);
                if (len <= 0) return true;

                uint pid;
                NativeMethods.GetWindowThreadProcessId(hWnd, out pid);
                if (pid == 0 || pid == _ownPid) return true;

                string procName = GetProcessNameSafe(pid);
                if (string.IsNullOrEmpty(procName)) return true;

                string lower = procName.ToLowerInvariant();
                if (lower == "explorer" || lower == "applicationframehost" || lower == "textinputhost" || lower == "shellexperiencehost" || lower == "searchhost")
                    return true;

                StringBuilder sb = new StringBuilder(len + 1);
                NativeMethods.GetWindowText(hWnd, sb, sb.Capacity);
                string title = sb.ToString().Trim();
                if (title.Length == 0) return true;

                WindowEntry we = new WindowEntry();
                we.Hwnd = hWnd;
                we.ProcessName = procName;
                we.Title = title;
                list.Add(we);
                return true;
            }, IntPtr.Zero);

            return list;
        }

        private string GetProcessNameSafe(uint pid)
        {
            try
            {
                Process p = Process.GetProcessById((int)pid);
                return p.ProcessName;
            }
            catch
            {
                return "";
            }
        }

        private bool IsVaultProcess(string procName)
        {
            if (string.IsNullOrEmpty(procName)) return false;
            string lower = procName.ToLowerInvariant();
            for (int i = 0; i < _settings.VaultProcesses.Count; i++)
            {
                if (_settings.VaultProcesses[i] == lower) return true;
            }
            return false;
        }

        /// <summary>
        /// Hides every currently visible window belonging to a Vault app (off-screen AND off-taskbar!).
        /// </summary>
        public int HideAllVaultWindows()
        {
            if (_settings.VaultProcesses.Count == 0) return 0;
            int count = 0;
            List<WindowEntry> open = EnumerateOpenAppWindows();
            for (int i = 0; i < open.Count; i++)
            {
                WindowEntry we = open[i];
                if (IsVaultProcess(we.ProcessName))
                {
                    NativeMethods.ShowWindow(we.Hwnd, NativeMethods.SW_HIDE);
                    _hiddenWindows[we.Hwnd] = we;
                    count++;
                }
            }
            return count;
        }

        /// <summary>
        /// Background check: if any Vault app window was minimized (IsIconic), immediately SW_HIDE it
        /// so it vanishes from the Windows Taskbar into Ghost's Vault!
        /// </summary>
        public int PollAutoHideMinimized()
        {
            if (!_settings.AutoHideMinimizedVault || _settings.VaultProcesses.Count == 0) return 0;
            int count = 0;
            DateTime now = DateTime.UtcNow;
            List<WindowEntry> open = EnumerateOpenAppWindows();
            for (int i = 0; i < open.Count; i++)
            {
                WindowEntry we = open[i];
                if (!IsVaultProcess(we.ProcessName)) continue;

                DateTime graceUntil;
                if (_restoreGrace.TryGetValue(we.Hwnd, out graceUntil) && now < graceUntil)
                    continue;

                if (NativeMethods.IsIconic(we.Hwnd))
                {
                    NativeMethods.ShowWindow(we.Hwnd, NativeMethods.SW_HIDE);
                    _hiddenWindows[we.Hwnd] = we;
                    count++;
                }
            }
            return count;
        }

        public void RestoreWindow(IntPtr hwnd)
        {
            if (NativeMethods.IsWindow(hwnd))
            {
                _restoreGrace[hwnd] = DateTime.UtcNow.AddSeconds(3.0);
                NativeMethods.ShowWindow(hwnd, NativeMethods.SW_SHOW);
                NativeMethods.ShowWindow(hwnd, NativeMethods.SW_RESTORE);
                NativeMethods.SetForegroundWindow(hwnd);
            }
            _hiddenWindows.Remove(hwnd);
        }

        /// <summary>
        /// Safety net: restores every hidden window so the user NEVER loses any window!
        /// </summary>
        public void RestoreAllHiddenWindows()
        {
            List<IntPtr> keys = new List<IntPtr>(_hiddenWindows.Keys);
            for (int i = 0; i < keys.Count; i++)
            {
                IntPtr hwnd = keys[i];
                if (NativeMethods.IsWindow(hwnd))
                {
                    _restoreGrace[hwnd] = DateTime.UtcNow.AddSeconds(3.0);
                    NativeMethods.ShowWindow(hwnd, NativeMethods.SW_SHOW);
                    NativeMethods.ShowWindow(hwnd, NativeMethods.SW_RESTORE);
                }
            }
            _hiddenWindows.Clear();
        }
    }

    // =========================================================================
    // Shooting FX (Tracers, Sparks, Smoke) on Click-Through Full-Screen Overlay
    // =========================================================================
    public class TracerBolt
    {
        public float X0, Y0, X1, Y1, Elapsed, Duration;
    }

    public class ImpactSpark
    {
        public float X, Y, Life, MaxLife;
        public float[] Angles;
        public float[] Speeds;
    }

    public class SmokePuff
    {
        public float X, Y, Vx, Vy, Radius, Life, MaxLife;
    }

    public class FxOverlayForm : Form
    {
        public readonly List<TracerBolt> Tracers = new List<TracerBolt>();
        public readonly List<ImpactSpark> Sparks = new List<ImpactSpark>();
        public readonly List<SmokePuff> Smokes = new List<SmokePuff>();
        private Bitmap _surface;
        private Rectangle _bounds;
        private bool _hasDrawnClear = true;

        public FxOverlayForm()
        {
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            TopMost = true;
            StartPosition = FormStartPosition.Manual;
            _bounds = Screen.PrimaryScreen.Bounds;
            Location = new Point(_bounds.X, _bounds.Y);
            Size = new Size(_bounds.Width, _bounds.Height);
            _surface = new Bitmap(_bounds.Width, _bounds.Height, PixelFormat.Format32bppPArgb);
        }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= NativeMethods.WS_EX_LAYERED
                            | NativeMethods.WS_EX_TOPMOST
                            | NativeMethods.WS_EX_TOOLWINDOW
                            | NativeMethods.WS_EX_TRANSPARENT
                            | NativeMethods.WS_EX_NOACTIVATE;
                return cp;
            }
        }

        protected override bool ShowWithoutActivation { get { return true; } }

        public bool HasActiveFx
        {
            get { return Tracers.Count > 0 || Sparks.Count > 0 || Smokes.Count > 0; }
        }

        public void StepAndRender(float dt, Random rng)
        {
            if (!HasActiveFx)
            {
                if (!_hasDrawnClear && Visible)
                {
                    using (Graphics g = Graphics.FromImage(_surface))
                    {
                        g.Clear(Color.Transparent);
                    }
                    NativeMethods.ApplyLayeredBitmap(Handle, _surface, _bounds.X, _bounds.Y);
                    _hasDrawnClear = true;
                    Hide();
                }
                return;
            }

            if (!Visible) Show();
            _hasDrawnClear = false;

            for (int i = Tracers.Count - 1; i >= 0; i--)
            {
                TracerBolt t = Tracers[i];
                t.Elapsed += dt;
                if (t.Elapsed >= t.Duration)
                {
                    ImpactSpark sp = new ImpactSpark();
                    sp.X = t.X1;
                    sp.Y = t.Y1;
                    sp.MaxLife = 0.42f;
                    sp.Life = sp.MaxLife;
                    sp.Angles = new float[8];
                    sp.Speeds = new float[8];
                    for (int k = 0; k < 8; k++)
                    {
                        sp.Angles[k] = (float)(k * Math.PI * 0.25 + (rng.NextDouble() - 0.5) * 0.4);
                        sp.Speeds[k] = 35f + (float)(rng.NextDouble() * 55.0);
                    }
                    Sparks.Add(sp);
                    Tracers.RemoveAt(i);
                }
            }

            for (int i = Sparks.Count - 1; i >= 0; i--)
            {
                Sparks[i].Life -= dt;
                if (Sparks[i].Life <= 0) Sparks.RemoveAt(i);
            }

            for (int i = Smokes.Count - 1; i >= 0; i--)
            {
                SmokePuff s = Smokes[i];
                s.X += s.Vx * dt;
                s.Y += s.Vy * dt;
                s.Radius += 12f * dt;
                s.Life -= dt;
                if (s.Life <= 0) Smokes.RemoveAt(i);
            }

            using (Graphics g = Graphics.FromImage(_surface))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.Clear(Color.Transparent);

                // Smoke puffs
                for (int i = 0; i < Smokes.Count; i++)
                {
                    SmokePuff s = Smokes[i];
                    int a = Math.Max(0, Math.Min(160, (int)(160f * (s.Life / s.MaxLife))));
                    using (SolidBrush br = new SolidBrush(Color.FromArgb(a, 210, 215, 220)))
                    {
                        g.FillEllipse(br, s.X - s.Radius, s.Y - s.Radius, s.Radius * 2f, s.Radius * 2f);
                    }
                }

                // Glowing tracer bolts
                for (int i = 0; i < Tracers.Count; i++)
                {
                    TracerBolt t = Tracers[i];
                    float p = Math.Min(1f, t.Elapsed / t.Duration);
                    float tailP = Math.Max(0f, p - 0.28f);
                    float hx = t.X0 + (t.X1 - t.X0) * p;
                    float hy = t.Y0 + (t.Y1 - t.Y0) * p;
                    float tx = t.X0 + (t.X1 - t.X0) * tailP;
                    float ty = t.Y0 + (t.Y1 - t.Y0) * tailP;

                    using (Pen glow = new Pen(Color.FromArgb(140, 255, 195, 60), 6.0f))
                    using (Pen core = new Pen(Color.FromArgb(255, 255, 248, 200), 2.4f))
                    {
                        glow.StartCap = LineCap.Round;
                        glow.EndCap = LineCap.Round;
                        core.StartCap = LineCap.Round;
                        core.EndCap = LineCap.Round;
                        g.DrawLine(glow, tx, ty, hx, hy);
                        g.DrawLine(core, tx, ty, hx, hy);
                    }
                }

                // Cartoon impact sparks
                for (int i = 0; i < Sparks.Count; i++)
                {
                    ImpactSpark sp = Sparks[i];
                    float frac = Math.Max(0f, sp.Life / sp.MaxLife);
                    float age = sp.MaxLife - sp.Life;
                    int a = (int)(255 * frac);
                    float r = 5f + 16f * (1f - frac);
                    using (SolidBrush br = new SolidBrush(Color.FromArgb(Math.Min(220, a), 255, 220, 90)))
                    {
                        g.FillEllipse(br, sp.X - r * 0.45f, sp.Y - r * 0.45f, r * 0.9f, r * 0.9f);
                    }
                    using (Pen pen = new Pen(Color.FromArgb(a, 255, 150, 40), 2.2f))
                    {
                        pen.StartCap = LineCap.Round;
                        pen.EndCap = LineCap.Round;
                        for (int k = 0; k < sp.Angles.Length; k++)
                        {
                            float d0 = age * sp.Speeds[k] * 0.45f;
                            float d1 = age * sp.Speeds[k] + 8f * frac;
                            float ca = (float)Math.Cos(sp.Angles[k]);
                            float sa = (float)Math.Sin(sp.Angles[k]);
                            g.DrawLine(pen, sp.X + ca * d0, sp.Y + sa * d0, sp.X + ca * d1, sp.Y + sa * d1);
                        }
                    }
                }
            }

            NativeMethods.ApplyLayeredBitmap(Handle, _surface, _bounds.X, _bounds.Y);
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing && _surface != null)
            {
                _surface.Dispose();
                _surface = null;
            }
            base.Dispose(disposing);
        }
    }

    // =========================================================================
    // Floating Unlocked Vault Bar (appears for 20s after 3 drops within 10s!)
    // =========================================================================
    public class VaultBarForm : Form
    {
        private readonly VaultManager _vault;
        private readonly Timer _countdownTimer;
        private readonly Label _headerLabel;
        private readonly FlowLayoutPanel _listPanel;
        private int _secondsLeft = 20;

        public VaultBarForm(VaultManager vault, Point anchorScreenPos)
        {
            _vault = vault;
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            TopMost = true;
            StartPosition = FormStartPosition.Manual;
            BackColor = Color.FromArgb(24, 26, 32);
            ForeColor = Color.White;
            Width = 340;
            Height = 220;
            Padding = new Padding(10);

            _headerLabel = new Label();
            _headerLabel.Dock = DockStyle.Top;
            _headerLabel.Height = 28;
            _headerLabel.Font = new Font("Segoe UI", 9.5f, FontStyle.Bold);
            _headerLabel.ForeColor = Color.FromArgb(255, 210, 90);
            _headerLabel.Text = "Ghost Vault Unlocked (20s)";
            Controls.Add(_headerLabel);

            Panel btnRow = new Panel();
            btnRow.Dock = DockStyle.Bottom;
            btnRow.Height = 32;

            Button restoreAllBtn = new Button();
            restoreAllBtn.Text = "Restore All";
            restoreAllBtn.FlatStyle = FlatStyle.Flat;
            restoreAllBtn.BackColor = Color.FromArgb(55, 130, 85);
            restoreAllBtn.ForeColor = Color.White;
            restoreAllBtn.FlatAppearance.BorderSize = 0;
            restoreAllBtn.Width = 100;
            restoreAllBtn.Height = 26;
            restoreAllBtn.Location = new Point(0, 4);
            restoreAllBtn.Click += delegate
            {
                _vault.RestoreAllHiddenWindows();
                RefreshList();
            };

            Button closeBtn = new Button();
            closeBtn.Text = "Lock Now";
            closeBtn.FlatStyle = FlatStyle.Flat;
            closeBtn.BackColor = Color.FromArgb(70, 74, 86);
            closeBtn.ForeColor = Color.White;
            closeBtn.FlatAppearance.BorderSize = 0;
            closeBtn.Width = 90;
            closeBtn.Height = 26;
            closeBtn.Location = new Point(228, 4);
            closeBtn.Click += delegate { Close(); };

            btnRow.Controls.Add(restoreAllBtn);
            btnRow.Controls.Add(closeBtn);
            Controls.Add(btnRow);

            _listPanel = new FlowLayoutPanel();
            _listPanel.Dock = DockStyle.Fill;
            _listPanel.AutoScroll = true;
            _listPanel.FlowDirection = FlowDirection.TopDown;
            _listPanel.WrapContents = false;
            _listPanel.BackColor = Color.FromArgb(30, 33, 41);
            Controls.Add(_listPanel);
            _listPanel.BringToFront();

            // Position cleanly above Ghost inside primary screen working area
            Rectangle wa = Screen.PrimaryScreen.WorkingArea;
            int x = Math.Max(wa.Left + 8, Math.Min(wa.Right - Width - 8, anchorScreenPos.X - Width / 2));
            int y = Math.Max(wa.Top + 8, anchorScreenPos.Y - Height - 12);
            Location = new Point(x, y);

            RefreshList();

            _countdownTimer = new Timer();
            _countdownTimer.Interval = 1000;
            _countdownTimer.Tick += delegate
            {
                _secondsLeft--;
                _headerLabel.Text = string.Format("Ghost Vault Unlocked ({0}s)", _secondsLeft);
                if (_secondsLeft <= 0) Close();
            };
            _countdownTimer.Start();
        }

        private void RefreshList()
        {
            _listPanel.Controls.Clear();
            List<WindowEntry> hidden = _vault.GetHiddenWindows();
            if (hidden.Count == 0)
            {
                Label empty = new Label();
                empty.Text = "No hidden windows in Ghost's Vault right now.\nAdd apps in Settings -> Hidden Vault, then\ndouble-click Ghost or minimize them!";
                empty.ForeColor = Color.FromArgb(180, 185, 195);
                empty.AutoSize = true;
                empty.Padding = new Padding(6);
                _listPanel.Controls.Add(empty);
                return;
            }

            for (int i = 0; i < hidden.Count; i++)
            {
                WindowEntry entry = hidden[i];
                Panel row = new Panel();
                row.Width = 296;
                row.Height = 32;
                row.Margin = new Padding(2);
                row.BackColor = Color.FromArgb(40, 44, 54);

                Label lbl = new Label();
                string title = entry.Title.Length > 26 ? entry.Title.Substring(0, 26) + "..." : entry.Title;
                lbl.Text = string.Format("{0}: {1}", entry.ProcessName, title);
                lbl.ForeColor = Color.White;
                lbl.Font = new Font("Segoe UI", 8.5f);
                lbl.AutoEllipsis = true;
                lbl.Location = new Point(6, 8);
                lbl.Width = 212;

                Button btn = new Button();
                btn.Text = "Show";
                btn.FlatStyle = FlatStyle.Flat;
                btn.BackColor = Color.FromArgb(62, 118, 210);
                btn.ForeColor = Color.White;
                btn.FlatAppearance.BorderSize = 0;
                btn.Width = 66;
                btn.Height = 24;
                btn.Location = new Point(224, 4);
                IntPtr capturedHwnd = entry.Hwnd;
                btn.Click += delegate
                {
                    _vault.RestoreWindow(capturedHwnd);
                    RefreshList();
                };

                row.Controls.Add(lbl);
                row.Controls.Add(btn);
                _listPanel.Controls.Add(row);
            }
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            if (_countdownTimer != null)
            {
                _countdownTimer.Stop();
                _countdownTimer.Dispose();
            }
            base.OnFormClosed(e);
        }
    }

    // =========================================================================
    // Native Dark WinForms Settings & Vault Hub
    // =========================================================================
    public class SettingsForm : Form
    {
        private readonly GhostSettings _settings;
        private readonly VaultManager _vault;
        private readonly Action _onSettingsChanged;
        private readonly Action<bool> _onStealthChanged;
        private readonly Func<bool> _isStealth;
        private ListBox _openAppsList;
        private ListBox _vaultAppsList;

        public SettingsForm(
            GhostSettings settings,
            VaultManager vault,
            Action onSettingsChanged,
            Action<bool> onStealthChanged,
            Func<bool> isStealth)
        {
            _settings = settings;
            _vault = vault;
            _onSettingsChanged = onSettingsChanged;
            _onStealthChanged = onStealthChanged;
            _isStealth = isStealth;

            Text = "GhostBot Settings (Windows)";
            Size = new Size(500, 440);
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = Color.FromArgb(24, 26, 32);
            ForeColor = Color.White;
            Font = new Font("Segoe UI", 9.5f);

            TabControl tabs = new TabControl();
            tabs.Dock = DockStyle.Fill;
            tabs.Padding = new Point(12, 6);

            tabs.TabPages.Add(BuildBehaviorTab());
            tabs.TabPages.Add(BuildConnectBotTab());
            tabs.TabPages.Add(BuildVaultTab());

            Controls.Add(tabs);
        }

        private TabPage BuildBehaviorTab()
        {
            TabPage p = new TabPage("Behavior");
            p.BackColor = Color.FromArgb(28, 31, 38);
            p.ForeColor = Color.White;
            p.Padding = new Padding(14);

            int y = 16;
            CheckBox cbPatrol = MakeCheck("Patrol Walking (above taskbar)", _settings.PatrolEnabled, 16, y); y += 30;
            CheckBox cbTrack = MakeCheck("Cursor-Tracking Eyes & Rifle Aim", _settings.CursorTrackEnabled, 16, y); y += 30;
            CheckBox cbShoot = MakeCheck("Random 3-Round Shoot Bursts", _settings.RandomShootEnabled, 16, y); y += 30;
            CheckBox cbDrag = MakeCheck("Drag & Drop Crash Physics", _settings.DragCrashEnabled, 16, y); y += 30;
            CheckBox cbStealth = MakeCheck("Stealth Mode (Hide Ghost off-screen)", _isStealth(), 16, y); y += 38;

            Label lblScale = new Label();
            lblScale.Text = string.Format("Character Size: {0:0.00}x", _settings.Scale);
            lblScale.Location = new Point(16, y);
            lblScale.AutoSize = true;

            TrackBar tbScale = new TrackBar();
            tbScale.Minimum = 60;
            tbScale.Maximum = 150;
            tbScale.TickFrequency = 15;
            tbScale.Value = Math.Max(60, Math.Min(150, (int)(_settings.Scale * 100)));
            tbScale.Location = new Point(185, y - 4);
            tbScale.Width = 240;
            y += 44;

            Label lblSpeed = new Label();
            lblSpeed.Text = string.Format("Walk Speed: {0:0} px/s", _settings.WalkSpeed);
            lblSpeed.Location = new Point(16, y);
            lblSpeed.AutoSize = true;

            TrackBar tbSpeed = new TrackBar();
            tbSpeed.Minimum = 35;
            tbSpeed.Maximum = 160;
            tbSpeed.TickFrequency = 25;
            tbSpeed.Value = Math.Max(35, Math.Min(160, (int)_settings.WalkSpeed));
            tbSpeed.Location = new Point(185, y - 4);
            tbSpeed.Width = 240;
            y += 48;

            Label lblFps = new Label();
            lblFps.Text = "Animation Frame Rate:";
            lblFps.Location = new Point(16, y + 3);
            lblFps.AutoSize = true;

            ComboBox cbFps = new ComboBox();
            cbFps.DropDownStyle = ComboBoxStyle.DropDownList;
            cbFps.Items.Add("30 fps");
            cbFps.Items.Add("60 fps");
            cbFps.SelectedIndex = _settings.TargetFps == 30 ? 0 : 1;
            cbFps.Location = new Point(185, y);
            cbFps.Width = 110;

            cbPatrol.CheckedChanged += delegate { _settings.PatrolEnabled = cbPatrol.Checked; ApplyAndSave(); };
            cbTrack.CheckedChanged += delegate { _settings.CursorTrackEnabled = cbTrack.Checked; ApplyAndSave(); };
            cbShoot.CheckedChanged += delegate { _settings.RandomShootEnabled = cbShoot.Checked; ApplyAndSave(); };
            cbDrag.CheckedChanged += delegate { _settings.DragCrashEnabled = cbDrag.Checked; ApplyAndSave(); };
            cbStealth.CheckedChanged += delegate { _onStealthChanged(cbStealth.Checked); };
            tbScale.ValueChanged += delegate
            {
                _settings.Scale = tbScale.Value / 100f;
                lblScale.Text = string.Format("Character Size: {0:0.00}x", _settings.Scale);
                ApplyAndSave();
            };
            tbSpeed.ValueChanged += delegate
            {
                _settings.WalkSpeed = tbSpeed.Value;
                lblSpeed.Text = string.Format("Walk Speed: {0:0} px/s", _settings.WalkSpeed);
                ApplyAndSave();
            };
            cbFps.SelectedIndexChanged += delegate
            {
                _settings.TargetFps = cbFps.SelectedIndex == 0 ? 30 : 60;
                ApplyAndSave();
            };

            p.Controls.AddRange(new Control[] { cbPatrol, cbTrack, cbShoot, cbDrag, cbStealth, lblScale, tbScale, lblSpeed, tbSpeed, lblFps, cbFps });
            return p;
        }

        private TabPage BuildConnectBotTab()
        {
            TabPage p = new TabPage("Connect Bot");
            p.BackColor = Color.FromArgb(28, 31, 38);
            p.ForeColor = Color.White;
            p.Padding = new Padding(14);

            Label info = new Label();
            info.Text = "Single-clicking Ghost launches this URL, deep link, or Windows app:";
            info.Location = new Point(16, 20);
            info.AutoSize = true;

            TextBox tbTarget = new TextBox();
            tbTarget.Text = _settings.BotTarget;
            tbTarget.Location = new Point(16, 48);
            tbTarget.Width = 430;
            tbTarget.BackColor = Color.FromArgb(40, 44, 54);
            tbTarget.ForeColor = Color.White;

            Button browseBtn = MakeBtn("Browse App (.exe)...", 16, 86, 150, Color.FromArgb(62, 70, 88));
            Button saveBtn = MakeBtn("Save Target", 176, 86, 110, Color.FromArgb(55, 130, 85));
            Button testBtn = MakeBtn("Test Action", 296, 86, 110, Color.FromArgb(62, 118, 210));

            browseBtn.Click += delegate
            {
                using (OpenFileDialog ofd = new OpenFileDialog())
                {
                    ofd.Filter = "Programs (*.exe)|*.exe|All Files (*.*)|*.*";
                    if (ofd.ShowDialog() == DialogResult.OK)
                    {
                        tbTarget.Text = ofd.FileName;
                        _settings.BotTarget = ofd.FileName;
                        ApplyAndSave();
                    }
                }
            };

            saveBtn.Click += delegate
            {
                _settings.BotTarget = tbTarget.Text.Trim();
                ApplyAndSave();
                MessageBox.Show("Saved bot target!", "GhostBot", MessageBoxButtons.OK, MessageBoxIcon.Information);
            };

            testBtn.Click += delegate
            {
                _settings.BotTarget = tbTarget.Text.Trim();
                ApplyAndSave();
                GhostWindow.LaunchTarget(_settings.BotTarget);
            };

            p.Controls.AddRange(new Control[] { info, tbTarget, browseBtn, saveBtn, testBtn });
            return p;
        }

        private TabPage BuildVaultTab()
        {
            TabPage p = new TabPage("Hidden Vault");
            p.BackColor = Color.FromArgb(28, 31, 38);
            p.ForeColor = Color.White;
            p.Padding = new Padding(10);

            Label tip = new Label();
            tip.Text = "Vault apps vanish from screen AND Windows Taskbar!\n- Double-click Ghost to hide all Vault apps immediately.\n- Drop Ghost 3 times within 10s to unlock the floating Vault Bar.";
            tip.ForeColor = Color.FromArgb(255, 210, 100);
            tip.Location = new Point(12, 8);
            tip.Size = new Size(445, 48);

            CheckBox cbAutoMin = MakeCheck("Auto-hide Vault apps into Ghost when minimized", _settings.AutoHideMinimizedVault, 12, 58);
            cbAutoMin.CheckedChanged += delegate
            {
                _settings.AutoHideMinimizedVault = cbAutoMin.Checked;
                ApplyAndSave();
            };

            Label lblOpen = new Label();
            lblOpen.Text = "Open Windows:";
            lblOpen.Location = new Point(12, 88);
            lblOpen.AutoSize = true;

            _openAppsList = new ListBox();
            _openAppsList.Location = new Point(12, 108);
            _openAppsList.Size = new Size(210, 175);
            _openAppsList.BackColor = Color.FromArgb(38, 42, 52);
            _openAppsList.ForeColor = Color.White;

            Label lblVault = new Label();
            lblVault.Text = "Apps in Hidden Vault:";
            lblVault.Location = new Point(242, 88);
            lblVault.AutoSize = true;

            _vaultAppsList = new ListBox();
            _vaultAppsList.Location = new Point(242, 108);
            _vaultAppsList.Size = new Size(210, 175);
            _vaultAppsList.BackColor = Color.FromArgb(38, 42, 52);
            _vaultAppsList.ForeColor = Color.FromArgb(140, 235, 175);

            Button addBtn = MakeBtn("Add ->", 12, 290, 95, Color.FromArgb(62, 118, 210));
            Button refreshBtn = MakeBtn("Refresh", 115, 290, 107, Color.FromArgb(68, 72, 86));
            Button removeBtn = MakeBtn("Remove", 242, 290, 95, Color.FromArgb(165, 65, 65));
            Button hideNowBtn = MakeBtn("Hide Now", 345, 290, 107, Color.FromArgb(190, 125, 40));
            Button restoreBtn = MakeBtn("Restore All Hidden Windows (Safety Unhide)", 12, 326, 440, Color.FromArgb(55, 130, 85));

            addBtn.Click += delegate
            {
                WindowEntry we = _openAppsList.SelectedItem as WindowEntry;
                if (we == null) return;
                string proc = we.ProcessName.ToLowerInvariant();
                if (!_settings.VaultProcesses.Contains(proc))
                {
                    _settings.VaultProcesses.Add(proc);
                    ApplyAndSave();
                    RefreshVaultLists();
                }
            };

            removeBtn.Click += delegate
            {
                string proc = _vaultAppsList.SelectedItem as string;
                if (string.IsNullOrEmpty(proc)) return;
                _settings.VaultProcesses.Remove(proc);
                ApplyAndSave();
                RefreshVaultLists();
            };

            refreshBtn.Click += delegate { RefreshVaultLists(); };
            hideNowBtn.Click += delegate
            {
                int n = _vault.HideAllVaultWindows();
                RefreshVaultLists();
                MessageBox.Show(string.Format("Hidden {0} Vault window(s) off screen & taskbar!", n), "Ghost Vault", MessageBoxButtons.OK, MessageBoxIcon.Information);
            };
            restoreBtn.Click += delegate
            {
                _vault.RestoreAllHiddenWindows();
                RefreshVaultLists();
            };

            p.Controls.AddRange(new Control[] { tip, cbAutoMin, lblOpen, _openAppsList, lblVault, _vaultAppsList, addBtn, refreshBtn, removeBtn, hideNowBtn, restoreBtn });
            RefreshVaultLists();
            return p;
        }

        private void RefreshVaultLists()
        {
            _openAppsList.Items.Clear();
            List<WindowEntry> open = _vault.EnumerateOpenAppWindows();
            for (int i = 0; i < open.Count; i++) _openAppsList.Items.Add(open[i]);

            _vaultAppsList.Items.Clear();
            for (int i = 0; i < _settings.VaultProcesses.Count; i++)
                _vaultAppsList.Items.Add(_settings.VaultProcesses[i]);
        }

        private CheckBox MakeCheck(string text, bool isChecked, int x, int y)
        {
            CheckBox cb = new CheckBox();
            cb.Text = text;
            cb.Checked = isChecked;
            cb.Location = new Point(x, y);
            cb.AutoSize = true;
            cb.ForeColor = Color.White;
            return cb;
        }

        private Button MakeBtn(string text, int x, int y, int w, Color bg)
        {
            Button b = new Button();
            b.Text = text;
            b.Location = new Point(x, y);
            b.Size = new Size(w, 28);
            b.FlatStyle = FlatStyle.Flat;
            b.FlatAppearance.BorderSize = 0;
            b.BackColor = bg;
            b.ForeColor = Color.White;
            return b;
        }

        private void ApplyAndSave()
        {
            _settings.Save();
            if (_onSettingsChanged != null) _onSettingsChanged();
        }
    }

    // =========================================================================
    // Main Articulated 30/60fps Chibi Ghost Desktop Window
    // =========================================================================
    public class GhostWindow : Form
    {
        private enum PetState { Walk, Pause, Alert, Shoot, Drag, Fall, Crash }

        // Canonical 512x512 rig constants (identical to macOS GhostBot!)
        private const float RigCanvas = 512f;
        private const float GroundY = 446f;
        private const float LegLen = 94f;
        private const float VisualCenterRigX = 235.5f;
        private const float CrashCenterRigX = 270.5f;
        private const float BackLegDX = -12f;
        private const float FrontLegDX = 20f;
        private const float BarrelTiltDeg = 21.4f;
        private static readonly PointF HeadImgCenter = new PointF(136f, 203f);
        private static readonly PointF GunImgCenter = new PointF(61f, 157f);
        private static readonly PointF MuzzlePixel = new PointF(108.5f, 308f);
        private static readonly float[,] EyeSockets = new float[,]
        {
            { 105.0f, 156.0f, 49.0f, 25.0f },
            { 174.5f, 151.5f, 40.0f, 22.0f }
        };

        private readonly GhostSettings _settings;
        private readonly VaultManager _vault;
        private readonly FxOverlayForm _fxOverlay;
        private readonly NotifyIcon _trayIcon;
        private readonly Random _rng = new Random();

        private readonly Dictionary<string, Bitmap> _parts = new Dictionary<string, Bitmap>();
        private Bitmap _frameSurface;

        private readonly Timer _animTimer;
        private readonly Timer _vaultPollTimer;
        private readonly Timer _singleClickTimer;
        private readonly Stopwatch _clock = Stopwatch.StartNew();
        private double _lastTime;

        // Window & layout
        private float _rigSide = 140f;
        private float _padX = 36f;
        private float _headroom = 24f;
        private float _posX;
        private float _posY;
        private float _velX;
        private float _velY;

        // Animation state
        private PetState _state = PetState.Walk;
        private bool _facingLeft = true;
        private float _walkPhase = 0f;
        private float _walkBlend = 0f;
        private float _stateTimer = 0f;
        private float _nextShootTimer = 14f;
        private float _blinkTimer = 3.2f;
        private bool _isBlinking = false;
        private float _idleTime = 0f;

        // Smooth grounded 2D step-pivot turn
        private bool _turning = false;
        private bool _turnTargetLeft = true;
        private bool _turnFlipped = false;
        private float _turnT = 0f;
        private const float TurnDur = 0.22f;

        // Pose joints (smoothed)
        private float _hipDrop, _torsoLean, _headTilt, _headBob;
        private float _frontLegDeg, _backLegDeg, _frontLegLift, _backLegLift;
        private float _frontArmDeg, _backArmDeg, _gunRecoil, _muzzleFlash;
        private float _eyeTrack, _eyeLookX, _eyeLookY;
        private float _bodyTilt, _squashX = 1f, _squashY = 1f, _starPhase;
        private float _vaultPulse = 0f;

        // Shooting burst state
        private int _shotsLeft = 0;
        private float _shotCooldown = 0f;
        private PointF _shootTarget;

        // Mouse & drag & 3-drop-in-10s unlock
        private bool _mouseDown = false;
        private bool _isDragging = false;
        private Point _dragStartMouse;
        private Point _dragStartWin;
        private Point _lastMouse;
        private readonly List<DateTime> _recentDrops = new List<DateTime>();
        private VaultBarForm _vaultBar;
        private SettingsForm _settingsForm;
        private bool _stealthHidden = false;
        private ToolStripMenuItem _trayStealthItem;

        public GhostWindow()
        {
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            TopMost = true;
            StartPosition = FormStartPosition.Manual;

            _settings = GhostSettings.Load();
            _vault = new VaultManager(_settings);
            _fxOverlay = new FxOverlayForm();

            LoadAssets();
            ApplyScaleLayout();

            Rectangle wa = Screen.PrimaryScreen.WorkingArea;
            _posX = wa.Right - Width - 90;
            _posY = wa.Bottom - Height;
            Location = new Point((int)_posX, (int)_posY);

            _trayIcon = BuildTrayIcon();

            _singleClickTimer = new Timer();
            _singleClickTimer.Interval = 260;
            _singleClickTimer.Tick += delegate
            {
                _singleClickTimer.Stop();
                LaunchTarget(_settings.BotTarget);
            };

            _vaultPollTimer = new Timer();
            _vaultPollTimer.Interval = 350;
            _vaultPollTimer.Tick += delegate
            {
                int hidden = _vault.PollAutoHideMinimized();
                if (hidden > 0) _vaultPulse = 1.0f;
            };
            _vaultPollTimer.Start();

            _lastTime = _clock.Elapsed.TotalSeconds;
            _animTimer = new Timer();
            _animTimer.Interval = _settings.TargetFps == 30 ? 33 : 16;
            _animTimer.Tick += OnAnimTick;
            _animTimer.Start();

            Application.ApplicationExit += delegate { _vault.RestoreAllHiddenWindows(); };
        }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= NativeMethods.WS_EX_LAYERED
                            | NativeMethods.WS_EX_TOPMOST
                            | NativeMethods.WS_EX_TOOLWINDOW;
                return cp;
            }
        }

        private void LoadAssets()
        {
            string baseDir = AppDomain.CurrentDomain.BaseDirectory;
            string assetsDir = Path.Combine(baseDir, "assets");
            string[] names = new string[]
            {
                "part_head", "part_head_blink", "part_torso",
                "part_arm_gun", "part_arm_back",
                "part_leg_front", "part_leg_back", "ghost_crash"
            };
            for (int i = 0; i < names.Length; i++)
            {
                string p = Path.Combine(assetsDir, names[i] + ".png");
                if (File.Exists(p))
                {
                    _parts[names[i]] = new Bitmap(p);
                }
            }
        }

        private void ApplyScaleLayout()
        {
            _rigSide = 140f * _settings.Scale;
            _padX = 36f * _settings.Scale;
            _headroom = 24f * _settings.Scale;
            int w = (int)Math.Ceiling(_rigSide + _padX * 2f);
            int h = (int)Math.Ceiling(_rigSide + _headroom);
            Size = new Size(w, h);
            if (_frameSurface != null) _frameSurface.Dispose();
            _frameSurface = new Bitmap(w, h, PixelFormat.Format32bppPArgb);

            Rectangle wa = Screen.PrimaryScreen.WorkingArea;
            if (_state != PetState.Drag && _state != PetState.Fall)
            {
                _posY = wa.Bottom - h;
            }
            _posX = Math.Max(wa.Left, Math.Min(wa.Right - w, _posX));
        }

        private NotifyIcon BuildTrayIcon()
        {
            NotifyIcon ni = new NotifyIcon();
            ni.Text = "GhostBot";
            ni.Visible = true;
            try
            {
                Bitmap head;
                if (_parts.TryGetValue("part_head", out head))
                {
                    using (Bitmap icoBmp = new Bitmap(32, 32))
                    using (Graphics g = Graphics.FromImage(icoBmp))
                    {
                        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                        g.DrawImage(head, 4, 0, 24, 32);
                        IntPtr hIcon = icoBmp.GetHicon();
                        ni.Icon = (Icon)Icon.FromHandle(hIcon).Clone();
                        NativeMethods.DestroyIcon(hIcon);
                    }
                }
                else
                {
                    ni.Icon = SystemIcons.Application;
                }
            }
            catch
            {
                ni.Icon = SystemIcons.Application;
            }

            ContextMenuStrip menu = BuildContextMenu(true);
            ni.ContextMenuStrip = menu;
            ni.DoubleClick += delegate
            {
                if (_stealthHidden) SetStealthMode(false);
                else OpenSettings();
            };
            return ni;
        }

        private ContextMenuStrip BuildContextMenu(bool isTray)
        {
            ContextMenuStrip m = new ContextMenuStrip();
            m.Items.Add("Open Bot", null, delegate { LaunchTarget(_settings.BotTarget); });
            m.Items.Add("Fire Burst", null, delegate { TriggerShootBurst(); });
            m.Items.Add("Hide Vault Windows (Double-Click)", null, delegate { HideVaultNow(); });
            m.Items.Add(new ToolStripSeparator());
            m.Items.Add("Open Settings...", null, delegate { OpenSettings(); });

            ToolStripMenuItem stealthItem = new ToolStripMenuItem(_stealthHidden ? "Show Ghost" : "Hide Ghost (Stealth)");
            stealthItem.Click += delegate { SetStealthMode(!_stealthHidden); };
            if (isTray) _trayStealthItem = stealthItem;
            m.Items.Add(stealthItem);

            m.Items.Add("Restore All Hidden Windows", null, delegate { _vault.RestoreAllHiddenWindows(); });
            m.Items.Add(new ToolStripSeparator());
            m.Items.Add("Quit GhostBot", null, delegate
            {
                _vault.RestoreAllHiddenWindows();
                _trayIcon.Visible = false;
                Application.Exit();
            });
            return m;
        }

        private void SetStealthMode(bool hide)
        {
            _stealthHidden = hide;
            if (hide)
            {
                Hide();
                if (_vaultBar != null && !_vaultBar.IsDisposed) _vaultBar.Close();
            }
            else
            {
                // Reopening from system tray keeps the Hidden Vault LOCKED until 3 drops in 10s!
                Show();
                RenderFrame();
            }
            if (_trayStealthItem != null)
                _trayStealthItem.Text = _stealthHidden ? "Show Ghost" : "Hide Ghost (Stealth)";
        }

        private void OpenSettings()
        {
            if (_settingsForm != null && !_settingsForm.IsDisposed)
            {
                _settingsForm.BringToFront();
                _settingsForm.Activate();
                return;
            }
            _settingsForm = new SettingsForm(
                _settings,
                _vault,
                delegate
                {
                    ApplyScaleLayout();
                    _animTimer.Interval = _settings.TargetFps == 30 ? 33 : 16;
                },
                delegate(bool stealth) { SetStealthMode(stealth); },
                delegate { return _stealthHidden; });
            _settingsForm.Show();
        }

        private void HideVaultNow()
        {
            int hidden = _vault.HideAllVaultWindows();
            _vaultPulse = 1.0f;
            if (hidden == 0 && _settings.VaultProcesses.Count == 0)
            {
                _trayIcon.ShowBalloonTip(2500, "Ghost Vault", "Add apps in Settings -> Hidden Vault first!", ToolTipIcon.Info);
            }
        }

        public static void LaunchTarget(string target)
        {
            if (string.IsNullOrEmpty(target)) return;
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo(target);
                psi.UseShellExecute = true;
                Process.Start(psi);
            }
            catch { }
        }

        // =====================================================================
        // Mouse Interaction: Single Click, Double Click, Drag & 3-Drop Unlock
        // =====================================================================
        protected override void OnMouseDown(MouseEventArgs e)
        {
            base.OnMouseDown(e);
            if (e.Button == MouseButtons.Right)
            {
                ContextMenuStrip cm = BuildContextMenu(false);
                cm.Show(Cursor.Position);
                return;
            }
            if (e.Button == MouseButtons.Left)
            {
                if (e.Clicks >= 2)
                {
                    _singleClickTimer.Stop();
                    _mouseDown = false;
                    _isDragging = false;
                    HideVaultNow();
                    return;
                }
                _mouseDown = true;
                _isDragging = false;
                _dragStartMouse = Cursor.Position;
                _dragStartWin = new Point((int)_posX, (int)_posY);
                _lastMouse = _dragStartMouse;
            }
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            base.OnMouseMove(e);
            if (!_mouseDown || !_settings.DragCrashEnabled) return;
            Point cur = Cursor.Position;
            int dx = cur.X - _dragStartMouse.X;
            int dy = cur.Y - _dragStartMouse.Y;
            if (!_isDragging && (dx * dx + dy * dy) > 36)
            {
                _isDragging = true;
                _singleClickTimer.Stop();
                _state = PetState.Drag;
                _turning = false;
            }
            if (_isDragging)
            {
                float vx = cur.X - _lastMouse.X;
                _velX = vx * 12f;
                _posX = _dragStartWin.X + dx;
                _posY = _dragStartWin.Y + dy;
                _bodyTilt = Math.Max(-0.32f, Math.Min(0.32f, -vx * 0.025f));
                _lastMouse = cur;
            }
        }

        protected override void OnMouseUp(MouseEventArgs e)
        {
            base.OnMouseUp(e);
            if (e.Button != MouseButtons.Left) return;
            bool wasDragging = _isDragging;
            _mouseDown = false;
            _isDragging = false;

            if (wasDragging)
            {
                Rectangle wa = Screen.PrimaryScreen.WorkingArea;
                if (_posY < wa.Bottom - Height - 10)
                {
                    _state = PetState.Fall;
                    _velY = 0f;
                }
                else
                {
                    _posY = wa.Bottom - Height;
                    _state = PetState.Pause;
                    _stateTimer = 0.8f;
                }
                return;
            }

            if (e.Clicks == 1)
            {
                _singleClickTimer.Stop();
                _singleClickTimer.Start();
            }
        }

        private void RegisterDropAndCheckUnlock()
        {
            DateTime now = DateTime.UtcNow;
            _recentDrops.Add(now);
            for (int i = _recentDrops.Count - 1; i >= 0; i--)
            {
                if ((now - _recentDrops[i]).TotalSeconds > 10.0)
                    _recentDrops.RemoveAt(i);
            }
            if (_recentDrops.Count >= 3)
            {
                _recentDrops.Clear();
                OpenVaultBar();
            }
        }

        private void OpenVaultBar()
        {
            if (_vaultBar != null && !_vaultBar.IsDisposed)
            {
                _vaultBar.Close();
            }
            Point anchor = new Point((int)(_posX + Width / 2f), (int)_posY);
            _vaultBar = new VaultBarForm(_vault, anchor);
            _vaultBar.Show();
        }

        // =====================================================================
        // Animation Loop (30/60fps)
        // =====================================================================
        private void StartTurn(bool toLeft)
        {
            if (_facingLeft == toLeft && !_turning) return;
            if (_turning && _turnTargetLeft == toLeft) return;
            _turning = true;
            _turnTargetLeft = toLeft;
            _turnFlipped = false;
            _turnT = 0f;
        }

        private void TriggerShootBurst()
        {
            if (_state == PetState.Drag || _state == PetState.Fall || _state == PetState.Crash) return;
            Rectangle wa = Screen.PrimaryScreen.WorkingArea;
            float cx = _posX + Width / 2f;
            float cy = _posY + Height * 0.55f;

            // Pick a fun target across the screen 240-780px away
            float tx = wa.Left + 80 + (float)(_rng.NextDouble() * Math.Max(100, wa.Width - 160));
            if (Math.Abs(tx - cx) < 220f)
                tx = (cx > wa.Width / 2f) ? Math.Max(wa.Left + 90, cx - 380) : Math.Min(wa.Right - 90, cx + 380);
            float ty = wa.Top + 80 + (float)(_rng.NextDouble() * Math.Max(100, wa.Height - 240));

            _shootTarget = new PointF(tx, ty);
            StartTurn(tx < cx);
            _state = PetState.Shoot;
            _shotsLeft = 3;
            _shotCooldown = 0.28f;
            _nextShootTimer = 16f + (float)(_rng.NextDouble() * 14.0);
        }

        private void OnAnimTick(object sender, EventArgs e)
        {
            double now = _clock.Elapsed.TotalSeconds;
            float dt = (float)Math.Min(0.05, Math.Max(0.005, now - _lastTime));
            _lastTime = now;

            _fxOverlay.StepAndRender(dt, _rng);
            if (_stealthHidden) return;

            StepSimulation(dt);
            RenderFrame();
        }

        private void StepSimulation(float dt)
        {
            Rectangle wa = Screen.PrimaryScreen.WorkingArea;
            float groundTop = wa.Bottom - Height;
            float minX = wa.Left + 6f;
            float maxX = wa.Right - Width - 6f;

            _idleTime += dt;
            if (_muzzleFlash > 0f) _muzzleFlash = Math.Max(0f, _muzzleFlash - dt * 14f);
            if (_gunRecoil > 0f) _gunRecoil = Math.Max(0f, _gunRecoil - dt * 75f);
            if (_vaultPulse > 0f) _vaultPulse = Math.Max(0f, _vaultPulse - dt * 2.2f);

            // Periodic blink
            _blinkTimer -= dt;
            if (_blinkTimer <= 0f)
            {
                _isBlinking = !_isBlinking;
                _blinkTimer = _isBlinking ? 0.13f : (2.6f + (float)(_rng.NextDouble() * 3.4));
            }

            // Grounded 2D step-pivot turn
            if (_turning)
            {
                _turnT += dt;
                if (!_turnFlipped && _turnT >= TurnDur * 0.5f)
                {
                    _facingLeft = _turnTargetLeft;
                    _turnFlipped = true;
                }
                if (_turnT >= TurnDur)
                {
                    _turning = false;
                    _facingLeft = _turnTargetLeft;
                }
            }

            // Cursor proximity check
            Point mouse = Cursor.Position;
            float cx = _posX + Width / 2f;
            float cy = _posY + Height * 0.55f;
            float mdx = mouse.X - cx;
            float mdy = mouse.Y - cy;
            float mdist = (float)Math.Sqrt(mdx * mdx + mdy * mdy);

            // Random shoot timer
            if (_settings.RandomShootEnabled && (_state == PetState.Walk || _state == PetState.Pause))
            {
                _nextShootTimer -= dt;
                if (_nextShootTimer <= 0f)
                {
                    TriggerShootBurst();
                }
            }

            // State machine
            float targetWalkBlend = 0f;
            float targetTorso = 0f;
            float targetHead = 0f;
            float targetFrontArm = 0f;
            float targetBackArm = 0f;
            float targetEyeTrack = 0f;

            switch (_state)
            {
                case PetState.Walk:
                    _posY = groundTop;
                    _bodyTilt = Lerp(_bodyTilt, 0f, dt * 10f);
                    if (!_settings.PatrolEnabled)
                    {
                        _state = PetState.Pause;
                        _stateTimer = 1.5f;
                        break;
                    }
                    if (_settings.CursorTrackEnabled && mdist < 250f)
                    {
                        _state = PetState.Alert;
                        break;
                    }
                    if (!_turning)
                    {
                        targetWalkBlend = 1f;
                        float dir = _facingLeft ? -1f : 1f;
                        _posX += dir * _settings.WalkSpeed * dt;
                        _walkPhase += dt * (_settings.WalkSpeed / 12.5f);
                        targetTorso = 4.5f;

                        if (_posX <= minX)
                        {
                            _posX = minX;
                            _state = PetState.Pause;
                            _stateTimer = 1.4f;
                            _walkPhase = 0f;
                        }
                        else if (_posX >= maxX)
                        {
                            _posX = maxX;
                            _state = PetState.Pause;
                            _stateTimer = 1.4f;
                            _walkPhase = 0f;
                        }
                    }
                    break;

                case PetState.Pause:
                    _posY = groundTop;
                    _bodyTilt = Lerp(_bodyTilt, 0f, dt * 10f);
                    if (_settings.CursorTrackEnabled && mdist < 250f)
                    {
                        _state = PetState.Alert;
                        break;
                    }
                    _stateTimer -= dt;
                    // Look around gently while paused
                    targetHead = (float)Math.Sin(_idleTime * 2.4f) * 7.5f;
                    if (_stateTimer <= 0f && _settings.PatrolEnabled)
                    {
                        if (_posX <= minX + 4f) StartTurn(false);
                        else if (_posX >= maxX - 4f) StartTurn(true);
                        _state = PetState.Walk;
                    }
                    break;

                case PetState.Alert:
                    _posY = groundTop;
                    _bodyTilt = Lerp(_bodyTilt, 0f, dt * 10f);
                    if (!_settings.CursorTrackEnabled || mdist > 295f)
                    {
                        _state = _settings.PatrolEnabled ? PetState.Walk : PetState.Pause;
                        _stateTimer = 0.8f;
                        break;
                    }
                    // Hover dead-zone (45px) so he never jitters back and forth
                    if (Math.Abs(mdx) > 45f) StartTurn(mdx < 0f);
                    targetEyeTrack = 1f;
                    float fwdX = Math.Abs(mdx);
                    float aimPitch = (float)(Math.Atan2(-mdy, Math.Max(30f, fwdX)) * 180.0 / Math.PI);
                    aimPitch = Math.Max(-32f, Math.Min(48f, aimPitch));
                    targetFrontArm = aimPitch + 90f - BarrelTiltDeg;
                    targetHead = Math.Max(-14f, Math.Min(16f, aimPitch * 0.25f));
                    targetTorso = -2.5f;
                    _eyeLookX = Math.Max(-1f, Math.Min(1f, (mdx * (_facingLeft ? -1f : 1f)) / 120f));
                    _eyeLookY = Math.Max(-1f, Math.Min(1f, mdy / 120f));
                    break;

                case PetState.Shoot:
                    _posY = groundTop;
                    _bodyTilt = Lerp(_bodyTilt, 0f, dt * 10f);
                    float sdx = _shootTarget.X - cx;
                    float sdy = _shootTarget.Y - cy;
                    float sPitch = (float)(Math.Atan2(-sdy, Math.Max(40f, Math.Abs(sdx))) * 180.0 / Math.PI);
                    sPitch = Math.Max(-28f, Math.Min(50f, sPitch));
                    targetFrontArm = sPitch + 90f - BarrelTiltDeg;
                    targetHead = Math.Max(-10f, Math.Min(14f, sPitch * 0.22f));
                    targetTorso = -3.5f;
                    targetEyeTrack = 0.85f;
                    _eyeLookX = 0.8f;
                    _eyeLookY = Math.Max(-1f, Math.Min(1f, sdy / 220f));

                    if (!_turning)
                    {
                        _shotCooldown -= dt;
                        if (_shotCooldown <= 0f)
                        {
                            if (_shotsLeft > 0)
                            {
                                FireSingleRound(sPitch);
                                _shotsLeft--;
                                _shotCooldown = 0.16f;
                            }
                            else
                            {
                                _state = PetState.Pause;
                                _stateTimer = 0.9f;
                            }
                        }
                    }
                    break;

                case PetState.Drag:
                    _walkPhase += dt * 12f;
                    targetWalkBlend = 0.65f;
                    targetHead = -_bodyTilt * 25f;
                    break;

                case PetState.Fall:
                    _velY += 1650f * dt;
                    _posX += _velX * dt;
                    _posY += _velY * dt;
                    _velX *= 0.98f;
                    _bodyTilt = Lerp(_bodyTilt, 0.18f * (_facingLeft ? -1f : 1f), dt * 6f);
                    if (_posX < minX) { _posX = minX; _velX = -_velX * 0.4f; }
                    if (_posX > maxX) { _posX = maxX; _velX = -_velX * 0.4f; }
                    if (_posY >= groundTop)
                    {
                        _posY = groundTop;
                        _velX = 0f;
                        _velY = 0f;
                        _state = PetState.Crash;
                        _stateTimer = 1.65f;
                        _squashX = 1.24f;
                        _squashY = 0.78f;
                        _bodyTilt = 0f;
                        RegisterDropAndCheckUnlock();
                    }
                    break;

                case PetState.Crash:
                    _posY = groundTop;
                    _starPhase += dt * 5.5f;
                    _stateTimer -= dt;
                    if (_stateTimer <= 0f)
                    {
                        _state = PetState.Pause;
                        _stateTimer = 0.7f;
                        _squashX = 0.92f;
                        _squashY = 1.12f;
                        _walkPhase = 0f;
                    }
                    break;
            }

            // Smooth joint interpolation
            _walkBlend = Lerp(_walkBlend, targetWalkBlend, dt * 11f);
            float s = (float)Math.Sin(_walkPhase);
            float c = (float)Math.Cos(_walkPhase);
            float stepAmp = 24f * _walkBlend;

            _frontLegDeg = Lerp(_frontLegDeg, s * stepAmp, dt * 16f);
            _backLegDeg = Lerp(_backLegDeg, -s * stepAmp, dt * 16f);
            _frontLegLift = Lerp(_frontLegLift, Math.Max(0f, c) * 14f * _walkBlend, dt * 16f);
            _backLegLift = Lerp(_backLegLift, Math.Max(0f, -c) * 14f * _walkBlend, dt * 16f);
            _hipDrop = Lerp(_hipDrop, Math.Abs(s) * 9f * _walkBlend, dt * 14f);
            _headBob = Lerp(_headBob, Math.Abs(c) * 5.5f * _walkBlend, dt * 14f);

            if (_state == PetState.Walk)
            {
                targetFrontArm = -s * 12f * _walkBlend;
                targetBackArm = s * 16f * _walkBlend;
            }
            _frontArmDeg = Lerp(_frontArmDeg, targetFrontArm, dt * 16f);
            _backArmDeg = Lerp(_backArmDeg, targetBackArm, dt * 14f);
            _torsoLean = Lerp(_torsoLean, targetTorso, dt * 10f);
            _headTilt = Lerp(_headTilt, targetHead, dt * 10f);
            _eyeTrack = Lerp(_eyeTrack, targetEyeTrack, dt * 12f);
            _squashX = Lerp(_squashX, 1f, dt * 9f);
            _squashY = Lerp(_squashY, 1f, dt * 9f);
        }

        private void FireSingleRound(float basePitch)
        {
            _muzzleFlash = 1f;
            _gunRecoil = 18f;

            // Compute world-space muzzle tip
            float scale = _rigSide / RigCanvas;
            float groundScreenY = Height - 2f;
            float hipY = (GroundY - LegLen) + _hipDrop;
            float tx = 258f, ty = hipY - 17f;
            PointF fa = ChildPos(tx, ty, _torsoLean, -56f, -67f);
            PointF muzRig = MuzzleRig(fa.X - _gunRecoil, fa.Y, _frontArmDeg);

            float faceSign = _facingLeft ? -1f : 1f;
            float pivotX = _padX + VisualCenterRigX * scale;
            float localX = pivotX + ((_padX + muzRig.X * scale) - pivotX) * faceSign;
            float localY = groundScreenY - (GroundY - muzRig.Y) * scale;

            float mx = _posX + localX;
            float my = _posY + localY;

            // Spread each shot slightly around target
            float spreadX = (float)((_rng.NextDouble() - 0.5) * 90.0);
            float spreadY = (float)((_rng.NextDouble() - 0.5) * 70.0);
            float txScreen = _shootTarget.X + spreadX;
            float tyScreen = _shootTarget.Y + spreadY;

            float dist = (float)Math.Sqrt((txScreen - mx) * (txScreen - mx) + (tyScreen - my) * (tyScreen - my));
            TracerBolt bolt = new TracerBolt();
            bolt.X0 = mx;
            bolt.Y0 = my;
            bolt.X1 = txScreen;
            bolt.Y1 = tyScreen;
            bolt.Elapsed = 0f;
            bolt.Duration = Math.Max(0.08f, Math.Min(0.24f, dist / 2600f));
            _fxOverlay.Tracers.Add(bolt);

            for (int k = 0; k < 2; k++)
            {
                SmokePuff puff = new SmokePuff();
                puff.X = mx;
                puff.Y = my;
                puff.Vx = faceSign * (12f + (float)(_rng.NextDouble() * 25.0));
                puff.Vy = -18f - (float)(_rng.NextDouble() * 22.0);
                puff.Radius = 3.5f;
                puff.MaxLife = 0.45f;
                puff.Life = puff.MaxLife;
                _fxOverlay.Smokes.Add(puff);
            }
        }

        // =====================================================================
        // GDI+ Premultiplied Per-Pixel Alpha Rig Renderer
        // =====================================================================
        private void RenderFrame()
        {
            if (_frameSurface == null) return;
            using (Graphics g = Graphics.FromImage(_frameSurface))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.Clear(Color.Transparent);

                float scale = _rigSide / RigCanvas;
                float groundScreenY = Height - 2f;
                bool crashed = (_state == PetState.Crash);
                float pivotRig = crashed ? CrashCenterRigX : VisualCenterRigX;
                float cxMid = _padX + pivotRig * scale;

                // Subtle grounded step-pivot scale (never paper-thin!)
                float faceSign = _facingLeft ? -1f : 1f;
                float turnHop = 0f;
                if (_turning)
                {
                    float u = Math.Min(1f, _turnT / TurnDur);
                    turnHop = (float)Math.Sin(u * Math.PI) * 5.5f * _settings.Scale;
                    float sx = 1f - 0.18f * (float)Math.Sin(u * Math.PI);
                    faceSign = (_facingLeft ? -1f : 1f) * sx;
                }

                // Subtle vault shield pulse ring when double-click hides windows
                if (_vaultPulse > 0.01f)
                {
                    int alpha = (int)(180 * _vaultPulse);
                    float r = _rigSide * (0.35f + (1f - _vaultPulse) * 0.25f);
                    using (Pen p = new Pen(Color.FromArgb(alpha, 100, 225, 165), 3.0f))
                    {
                        g.DrawEllipse(p, cxMid - r, Height * 0.52f - r, r * 2f, r * 2f);
                    }
                }

                GraphicsState rootState = g.Save();
                g.TranslateTransform(cxMid, groundScreenY - turnHop);
                g.RotateTransform(_bodyTilt * (float)(180.0 / Math.PI));
                g.ScaleTransform(faceSign * _squashX, _squashY);
                g.TranslateTransform(-cxMid, -groundScreenY);

                if (crashed)
                {
                    Bitmap crashBmp;
                    if (_parts.TryGetValue("ghost_crash", out crashBmp))
                    {
                        g.DrawImage(crashBmp, _padX, Height - _rigSide, _rigSide, _rigSide);
                    }
                    DrawOrbitingStars(g, cxMid, Height - _rigSide * 0.72f, _rigSide * 0.30f);
                }
                else
                {
                    float breath = (float)(Math.Sin(_idleTime * 2.4) * 2.6);
                    float hipY = (GroundY - LegLen) + _hipDrop - breath;
                    float tx = 258f;
                    float ty = hipY - 17f;

                    PointF ba = ChildPos(tx, ty, _torsoLean, 40f, -65f);
                    DrawPart(g, "part_arm_back", ba.X, ba.Y, _backArmDeg, scale, groundScreenY);

                    PointF bl = ChildPos(tx, ty, _torsoLean, BackLegDX, 17f);
                    DrawPart(g, "part_leg_back", bl.X, bl.Y - _backLegLift, _backLegDeg, scale, groundScreenY);

                    PointF fl = ChildPos(tx, ty, _torsoLean, FrontLegDX, 17f);
                    DrawPart(g, "part_leg_front", fl.X, fl.Y - _frontLegLift, _frontLegDeg, scale, groundScreenY);

                    DrawPart(g, "part_torso", tx, ty, _torsoLean, scale, groundScreenY);

                    PointF hd = ChildPos(tx, ty, _torsoLean, -2f, -80f);
                    DrawPart(g, _isBlinking ? "part_head_blink" : "part_head", hd.X, hd.Y - _headBob, _headTilt, scale, groundScreenY);

                    if (_eyeTrack > 0.02f && !_isBlinking)
                    {
                        DrawTrackingEyes(g, hd.X, hd.Y - _headBob, _headTilt, scale, groundScreenY);
                    }

                    PointF fa = ChildPos(tx, ty, _torsoLean, -56f, -67f);
                    float gunCX = fa.X - _gunRecoil;
                    float gunCY = fa.Y;
                    DrawPart(g, "part_arm_gun", gunCX, gunCY, _frontArmDeg, scale, groundScreenY);

                    if (_muzzleFlash > 0.02f)
                    {
                        PointF muz = MuzzleRig(gunCX, gunCY, _frontArmDeg);
                        float mx = _padX + muz.X * scale;
                        float my = groundScreenY - (GroundY - muz.Y) * scale;
                        float mr = (12f + 10f * _muzzleFlash) * _settings.Scale;
                        int a = (int)(240 * _muzzleFlash);
                        using (SolidBrush outer = new SolidBrush(Color.FromArgb(a, 255, 190, 50)))
                        using (SolidBrush inner = new SolidBrush(Color.FromArgb(a, 255, 252, 225)))
                        {
                            g.FillEllipse(outer, mx - mr, my - mr * 0.7f, mr * 2f, mr * 1.4f);
                            g.FillEllipse(inner, mx - mr * 0.5f, my - mr * 0.4f, mr, mr * 0.8f);
                        }
                    }
                }

                g.Restore(rootState);
            }

            NativeMethods.ApplyLayeredBitmap(Handle, _frameSurface, (int)_posX, (int)_posY);
        }

        private void DrawPart(Graphics g, string key, float cx, float cy, float angleDegCCW, float scale, float groundScreenY)
        {
            Bitmap img;
            if (!_parts.TryGetValue(key, out img)) return;
            float px = _padX + cx * scale;
            float py = groundScreenY - (GroundY - cy) * scale;
            float w = img.Width * scale;
            float h = img.Height * scale;

            GraphicsState st = g.Save();
            g.TranslateTransform(px, py);
            g.RotateTransform(-angleDegCCW); // GDI+ Y-down: negative = visual CCW (matches CoreGraphics!)
            g.DrawImage(img, -w / 2f, -h / 2f, w, h);
            g.Restore(st);
        }

        private void DrawTrackingEyes(Graphics g, float headCX, float headCY, float headTiltDeg, float scale, float groundScreenY)
        {
            int alpha = Math.Max(0, Math.Min(255, (int)(255 * _eyeTrack)));
            for (int i = 0; i < 2; i++)
            {
                float ex = EyeSockets[i, 0];
                float ey = EyeSockets[i, 1];
                float ew = EyeSockets[i, 2];
                float eh = EyeSockets[i, 3];
                PointF off = RotDown(ex - HeadImgCenter.X, ey - HeadImgCenter.Y, headTiltDeg);
                float px = _padX + (headCX + off.X) * scale;
                float py = groundScreenY - (GroundY - (headCY + off.Y)) * scale;
                float w = ew * scale;
                float h = eh * scale;

                GraphicsState st = g.Save();
                g.TranslateTransform(px, py);
                g.RotateTransform(-headTiltDeg);
                using (SolidBrush white = new SolidBrush(Color.FromArgb(alpha, 250, 250, 246)))
                using (Pen border = new Pen(Color.FromArgb(alpha, 20, 20, 22), Math.Max(0.9f, 2.8f * scale)))
                using (SolidBrush pupil = new SolidBrush(Color.FromArgb(alpha, 26, 20, 18)))
                {
                    g.FillEllipse(white, -w / 2f, -h / 2f, w, h);
                    g.DrawEllipse(border, -w / 2f, -h / 2f, w, h);
                    float pr = Math.Min(w, h) * 0.36f;
                    float ox = _eyeLookX * (w * 0.22f);
                    float oy = _eyeLookY * (h * 0.20f);
                    g.FillEllipse(pupil, ox - pr, oy - pr, pr * 2f, pr * 2f);
                }
                g.Restore(st);
            }
        }

        private void DrawOrbitingStars(Graphics g, float cx, float cy, float rx)
        {
            float ry = rx * 0.34f;
            for (int i = 0; i < 3; i++)
            {
                float a = _starPhase + i * (float)(Math.PI * 2.0 / 3.0);
                float sx = cx + (float)Math.Cos(a) * rx;
                float sy = cy + (float)Math.Sin(a) * ry;
                float r = 6.5f * _settings.Scale;
                using (SolidBrush gold = new SolidBrush(Color.FromArgb(245, 255, 215, 65)))
                {
                    g.FillEllipse(gold, sx - r, sy - r, r * 2f, r * 2f);
                }
            }
        }

        private static PointF ChildPos(float tx, float ty, float torsoLeanDeg, float dx, float dy)
        {
            double rad = -torsoLeanDeg * Math.PI / 180.0;
            float cosR = (float)Math.Cos(rad);
            float sinR = (float)Math.Sin(rad);
            return new PointF(tx + dx * cosR - dy * sinR, ty + dx * sinR + dy * cosR);
        }

        private static PointF RotDown(float x, float y, float deg)
        {
            double a = deg * Math.PI / 180.0;
            float ca = (float)Math.Cos(a);
            float sa = (float)Math.Sin(a);
            return new PointF(x * ca + y * sa, -x * sa + y * ca);
        }

        private static PointF MuzzleRig(float gunCX, float gunCY, float armDeg)
        {
            float ox = MuzzlePixel.X - GunImgCenter.X;
            float oy = MuzzlePixel.Y - GunImgCenter.Y;
            PointF r = RotDown(ox, oy, armDeg);
            return new PointF(gunCX + r.X, gunCY + r.Y);
        }

        private static float Lerp(float a, float b, float t)
        {
            if (t > 1f) t = 1f;
            if (t < 0f) t = 0f;
            return a + (b - a) * t;
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            _vault.RestoreAllHiddenWindows();
            if (_trayIcon != null)
            {
                _trayIcon.Visible = false;
                _trayIcon.Dispose();
            }
            if (_fxOverlay != null && !_fxOverlay.IsDisposed) _fxOverlay.Close();
            base.OnFormClosing(e);
        }
    }

    internal static class Program
    {
        [STAThread]
        private static void Main()
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new GhostWindow());
        }
    }
}
