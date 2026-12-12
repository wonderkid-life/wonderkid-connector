using System;
using System.IO;
using System.Net;
using System.Text;
using System.Threading;
using System.Diagnostics;
using System.Collections.Generic;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using System.Drawing;
using System.Drawing.Text;
using System.Reflection;
using System.Runtime.InteropServices;

internal static class Launcher {
    private static readonly JavaScriptSerializer Json = new JavaScriptSerializer();
    private static readonly string Root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Wonderkid", "Connector");
    [STAThread] private static void Main(string[] args) {
        Application.EnableVisualStyles();
        string uri = args.Length == 1 && args[0].StartsWith("wonderkid://", StringComparison.OrdinalIgnoreCase) ? args[0] : null;
        if (args.Length > 0 && uri == null) { ShowNotice("Unsupported launch parameter."); return; }
        // Ignore obsolete presentation links without starting the Connector.
        if (uri != null && uri.StartsWith("wonderkid://match-focus", StringComparison.OrdinalIgnoreCase)) return;
        string failure = null;
        using (var owner = new Mutex(false, "Local\\WonderkidConnector")) {
            try {
                if (!AcquireOrOpen(owner, uri, Root)) return;
                try { RunHost(uri); }
                finally { owner.ReleaseMutex(); }
            } catch (Exception error) {
                Log("Launcher: " + error.GetType().Name);
                failure = error is LauncherError ? error.Message : "Connector could not open. Restart Windows and try again. Your match data is kept.";
            }
        }
        if (failure != null) ShowNotice(failure);
    }
    private sealed class LauncherError : Exception {
        internal LauncherError(string message) : base(message) {}
    }
    private const string Unavailable = "The running Connector could not be reached. If its tray icon is unavailable, restart Windows and open Connector again. Your match data is kept.";
    private static bool AcquireOrOpen(Mutex owner, string uri, string root) {
        var clock = Stopwatch.StartNew();
        do {
            try { if (owner.WaitOne(100)) return true; } catch (AbandonedMutexException) { return true; }
            var info = ReadLiveInfo(root, null);
            if (info != null) {
                OpenConnector(info, uri);
                return false;
            }
        } while (clock.ElapsedMilliseconds < 20000);
        throw new LauncherError(Unavailable);
    }
    private static void RunHost(string uri) {
        Directory.CreateDirectory(Root);
        using (var existing = FindExistingHost(Root)) {
            if (existing != null) {
                RunTray(existing, uri);
                return;
            }
        }
        string baseDir = AppDomain.CurrentDomain.BaseDirectory;
        string node = Path.Combine(baseDir, "runtime", "node", "node.exe");
        string script = Path.Combine(baseDir, "connector.mjs");
        if (!File.Exists(node) || !File.Exists(script)) throw new LauncherError("Connector files are missing. Run setup again to repair the installation.");
        var start = new ProcessStartInfo(node, Quote(script));
        start.WorkingDirectory = baseDir; start.UseShellExecute = false; start.CreateNoWindow = true;
        start.WindowStyle = ProcessWindowStyle.Hidden; start.RedirectStandardOutput = true; start.RedirectStandardError = true;
        using (var process = Process.Start(start)) {
            process.OutputDataReceived += (s,e) => Log(e.Data); process.ErrorDataReceived += (s,e) => Log(e.Data);
            process.BeginOutputReadLine(); process.BeginErrorReadLine();
            RunTray(process, uri);
        }
    }
    private static void RunTray(Process host, string uri) {
        var info = WaitForInfo(host);
        using (var tray = new Tray(host)) {
            try { OpenConnector(info, uri); }
            catch (LauncherError error) { Log("Launcher could not open the Connector page."); tray.ShowError(error.Message); }
            Application.Run(tray);
        }
    }
    private static string Quote(string value) { return "\"" + value.Replace("\"", "\\\"") + "\""; }
    private static void Log(string text) { if (text == null) return; try { File.AppendAllText(Path.Combine(Root, "connector.log"), DateTime.UtcNow.ToString("o") + " " + text + Environment.NewLine); } catch {} }
    private static Dictionary<string,object> ReadInfo(string root) {
        var info = Json.Deserialize<Dictionary<string,object>>(File.ReadAllText(Path.Combine(root, "connection-info.json")));
        if (info == null || !info.ContainsKey("url") || !info.ContainsKey("token") || !info.ContainsKey("pid")) throw new InvalidOperationException("Invalid Connector connection record.");
        Uri url;
        var token = info["token"] as string;
        if (!Uri.TryCreate(info["url"] as string, UriKind.Absolute, out url) || url.Scheme != "http" || url.Host != "127.0.0.1" || url.AbsolutePath != "/" || url.UserInfo != "" || url.Query != "" || url.Fragment != ""
            || token == null || !System.Text.RegularExpressions.Regex.IsMatch(token, "\\A[a-f0-9]{64}\\z")) throw new InvalidOperationException("Invalid Connector connection record.");
        return info;
    }
    private static Dictionary<string,object> ReadLiveInfo(string root, Process host) {
        try {
            var info = ReadInfo(root);
            int pid;
            if (!Int32.TryParse(Convert.ToString(info["pid"]), out pid) || pid <= 0) return null;
            if (host != null) return host.Id == pid && !host.HasExited ? info : null;
            if (ReadLockPid(Path.Combine(root, "connector.lock")) != pid) return null;
            using (var current = Process.GetProcessById(pid)) return !current.HasExited ? info : null;
        } catch (IOException) {} catch (ArgumentException) {} catch (InvalidOperationException) {} catch (FormatException) {}
        return null;
    }
    private static Dictionary<string,object> WaitForInfo(Process host) {
        for (int n = 0; n < 200; n++) {
            if (host.HasExited) throw new LauncherError("Connector stopped during startup. Check connector.log in the Connector data folder for details.");
            var info = ReadLiveInfo(Root, host);
            if (info != null) return info;
            Thread.Sleep(100);
        }
        throw new LauncherError(Unavailable);
    }
    private static int ReadLockPid(string filename) {
        using (var file = new FileStream(filename, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
        using (var reader = new StreamReader(file)) {
            var value = Json.Deserialize<Dictionary<string,object>>(reader.ReadToEnd());
            int pid;
            return value != null && value.ContainsKey("pid") && Int32.TryParse(Convert.ToString(value["pid"]), out pid) ? pid : 0;
        }
    }
    private static Process FindExistingHost(string root) {
        string filename = Path.Combine(root, "connector.lock");
        int pid = 0;
        for (int n = 0; n < 30 && pid <= 0; n++) {
            try {
                pid = ReadLockPid(filename);
            } catch (FileNotFoundException) { return null; }
            catch (IOException) {} catch (ArgumentException) {} catch (InvalidOperationException) {}
            if (pid <= 0) Thread.Sleep(100);
        }
        if (pid <= 0) {
            try {
                // An empty lock can survive a crash before its PID is written. An exclusive
                // open proves that a worker does not currently own the incomplete record.
                using (var probe = new FileStream(filename, FileMode.Open, FileAccess.Read, FileShare.None)) {
                    if (probe.Length != 0) throw new LauncherError("The Connector lock could not be read. Keep the lock file and check connector.log.");
                }
            } catch (FileNotFoundException) { return null; }
            catch (IOException) { throw new LauncherError(Unavailable); }
            ArchiveLock(filename);
            return null;
        }
        try {
            var process = Process.GetProcessById(pid);
            if (!process.HasExited) return process;
            process.Dispose();
        } catch (ArgumentException) {}
        // OS mutex prevents concurrent launcher reclamation. Direct Node callers
        // never reclaim stale locks and can only win creation of the now-free file.
        ArchiveLock(filename);
        return null;
    }
    private static void ArchiveLock(string filename) {
        try { File.Move(filename, filename + ".stale-" + Guid.NewGuid().ToString("N")); }
        catch (FileNotFoundException) {}
    }
    private static void OpenConnector(Dictionary<string,object> info, string uri) {
        string section = "";
        if (uri != null) {
            try {
                var result = Post(info, "/api/open-uri", new { uri = uri, launcherOpensPage = true });
                if (!result.ContainsKey("section")) return;
                section = (string)result["section"];
                if (section != "" && section != "?section=videos" && section != "?section=recovery" && section != "?section=setup") throw new InvalidOperationException();
            } catch (Exception error) {
                Log("Launcher could not forward link: " + error.GetType().Name);
                section = "?section=recovery";
            }
        }
        try { Process.Start(new ProcessStartInfo(((string)info["url"]).TrimEnd('/') + "/" + section + "#" + (string)info["token"]) { UseShellExecute = true }); }
        catch { throw new LauncherError("Connector is running, but Windows could not open the browser. Check your default browser, then open Connector from the tray."); }
    }
    private static Dictionary<string,object> Post(Dictionary<string,object> info, string route, object body, int timeout = 15000) {
        var request = (HttpWebRequest)WebRequest.Create(((string)info["url"]).TrimEnd('/') + route);
        request.Proxy = null; request.AllowAutoRedirect = false; request.Timeout = timeout; request.ReadWriteTimeout = timeout;
        request.Method = "POST"; request.ContentType = "application/json"; request.Headers["X-Wonderkid-Local"] = (string)info["token"];
        byte[] data = Encoding.UTF8.GetBytes(Json.Serialize(body)); request.ContentLength = data.Length;
        using (var stream = request.GetRequestStream()) stream.Write(data,0,data.Length);
        try {
            using (var response = request.GetResponse())
            using (var reader = new StreamReader(response.GetResponseStream())) return Json.Deserialize<Dictionary<string,object>>(reader.ReadToEnd());
        }
        catch (WebException error) {
            if (error.Response == null) throw;
            using (var response = error.Response)
            using (var reader = new StreamReader(response.GetResponseStream())) {
                var detail = Json.Deserialize<Dictionary<string,object>>(reader.ReadToEnd());
                if (detail != null && detail.ContainsKey("message")) throw new Exception(Convert.ToString(detail["message"]));
            }
            throw;
        }
    }
    private static readonly Color BrandRed = Color.FromArgb(190, 24, 33);
    private static readonly Color BrandDarkRed = Color.FromArgb(223, 43, 54);
    private static readonly Color BrandInk = Color.FromArgb(32, 36, 39);
    private static readonly Color BrandPaper = Color.FromArgb(244, 245, 243);
    private static readonly Color BrandGraphite = Color.FromArgb(21, 24, 27);
    private static readonly Color BrandSlate = Color.FromArgb(55, 62, 65);
    private sealed class BrandAssets : IDisposable {
        private PrivateFontCollection fonts = new PrivateFontCollection();
        private IntPtr memory = IntPtr.Zero;
        internal Font Heading;
        internal Image Wordmark;
        internal BrandAssets() {
            var assembly = Assembly.GetExecutingAssembly();
            using (var stream = assembly.GetManifestResourceStream("Wonderkid.Wordmark")) {
                if (stream != null) using (var source = Image.FromStream(stream)) Wordmark = new Bitmap(source);
            }
            try {
                using (var stream = assembly.GetManifestResourceStream("Wonderkid.DisplayFont")) {
                    if (stream == null) throw new InvalidOperationException("Display font resource missing.");
                    var bytes = new byte[stream.Length]; int read = 0;
                    while (read < bytes.Length) {
                        int count = stream.Read(bytes, read, bytes.Length - read);
                        if (count == 0) throw new EndOfStreamException("Display font resource incomplete.");
                        read += count;
                    }
                    memory = Marshal.AllocCoTaskMem(bytes.Length); Marshal.Copy(bytes, 0, memory, bytes.Length);
                    fonts.AddMemoryFont(memory, bytes.Length);
                    Heading = new Font(fonts.Families[0], 28F, FontStyle.Italic);
                }
            } catch { Heading = new Font("Segoe UI", 25F, FontStyle.Bold); }
        }
        public void Dispose() {
            if (Heading != null) Heading.Dispose(); if (Wordmark != null) Wordmark.Dispose();
            fonts.Dispose(); if (memory != IntPtr.Zero) Marshal.FreeCoTaskMem(memory);
        }
    }
    private static Icon AppIcon() {
        try { return Icon.ExtractAssociatedIcon(Application.ExecutablePath); }
        catch { return (Icon)SystemIcons.Application.Clone(); }
    }
    private static void ShowNotice(string message) {
        using (var form = new Form())
        using (var brandIcon = AppIcon())
        using (var assets = new BrandAssets()) {
            form.Text = "Wonderkid Connector";
            form.Icon = brandIcon; form.BackColor = BrandPaper; form.ForeColor = BrandInk;
            form.Font = new Font("Segoe UI", 10F); form.AutoScaleMode = AutoScaleMode.Font;
            form.FormBorderStyle = FormBorderStyle.FixedDialog; form.StartPosition = FormStartPosition.CenterScreen;
            form.MaximizeBox = false; form.MinimizeBox = false;
            form.AutoSize = true; form.AutoSizeMode = AutoSizeMode.GrowAndShrink;
            var layout = new FlowLayoutPanel { AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink,
                FlowDirection = FlowDirection.TopDown, WrapContents = false, Padding = Padding.Empty, Dock = DockStyle.Fill };
            var header = new TableLayoutPanel { Width = 480, ColumnCount = 2, RowCount = 1,
                Padding = new Padding(22, 15, 24, 15), AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink,
                MinimumSize = new Size(480, 0), BackColor = BrandGraphite, Margin = Padding.Empty };
            header.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100F));
            header.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            var logo = new PictureBox { Image = assets.Wordmark, SizeMode = PictureBoxSizeMode.Zoom,
                Anchor = AnchorStyles.Right, Size = new Size(132, 22), Margin = new Padding(18, 0, 0, 0) };
            var title = new Label { Text = "Connector", AutoSize = true, UseCompatibleTextRendering = true,
                Font = assets.Heading, ForeColor = BrandPaper, Margin = Padding.Empty, Anchor = AnchorStyles.Left };
            header.Controls.Add(title, 0, 0); header.Controls.Add(logo, 1, 0);
            var body = new Label { Text = message, AutoSize = true, MaximumSize = new Size(432, 0),
                UseMnemonic = false, Margin = new Padding(24, 23, 24, 22) };
            var close = new Button { Text = "OK", AutoSize = true, MinimumSize = new Size(112, 40),
                BackColor = BrandRed, ForeColor = Color.White, UseVisualStyleBackColor = false,
                FlatStyle = FlatStyle.Flat, DialogResult = DialogResult.OK,
                Padding = new Padding(16, 4, 16, 4), Margin = Padding.Empty };
            close.FlatAppearance.BorderSize = 1; close.FlatAppearance.BorderColor = BrandRed;
            var actions = new FlowLayoutPanel { AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink,
                MinimumSize = new Size(480, 0), Padding = new Padding(24, 0, 24, 18),
                FlowDirection = FlowDirection.RightToLeft, WrapContents = false, Margin = Padding.Empty };
            actions.Controls.Add(close);
            layout.Controls.Add(header); layout.Controls.Add(body); layout.Controls.Add(actions);
            form.Controls.Add(layout); form.AcceptButton = close; form.CancelButton = close;
            form.ShowDialog();
        }
    }
    private sealed class BrandMenuColors : ProfessionalColorTable {
        public override Color ToolStripDropDownBackground { get { return BrandGraphite; } }
        public override Color ImageMarginGradientBegin { get { return BrandGraphite; } }
        public override Color ImageMarginGradientMiddle { get { return BrandGraphite; } }
        public override Color ImageMarginGradientEnd { get { return BrandGraphite; } }
        public override Color MenuBorder { get { return BrandSlate; } }
        public override Color MenuItemBorder { get { return BrandDarkRed; } }
        public override Color MenuItemSelected { get { return BrandSlate; } }
    }
    private sealed class Tray : ApplicationContext {
        private NotifyIcon icon; private Icon brandIcon; private System.Windows.Forms.Timer timer;
        internal Tray(Process child) {
            brandIcon = AppIcon();
            icon = new NotifyIcon(); icon.Icon = brandIcon; icon.Text = "Wonderkid Life · Connector"; icon.Visible = true;
            var menu = new ContextMenuStrip { Font = new Font("Segoe UI", 10F), ForeColor = BrandPaper,
                Renderer = new ToolStripProfessionalRenderer(new BrandMenuColors()), ShowImageMargin = false };
            EventHandler show = (s,e) => {
                var info = ReadLiveInfo(Root, child);
                if (info == null) { ShowError(Unavailable); return; }
                try { OpenConnector(info, null); } catch (LauncherError error) { ShowError(error.Message); }
            };
            menu.Items.Add("Open Wonderkid Connector", null, show);
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add("Close safely", null, (s,e) => {
                var info = ReadLiveInfo(Root, child);
                if (info == null) { ShowError(Unavailable); return; }
                try { Post(info, "/api/stop", new {}); } catch (Exception error) { ShowError(error.Message); }
            });
            icon.ContextMenuStrip = menu; icon.DoubleClick += show;
            timer = new System.Windows.Forms.Timer(); timer.Interval = 1500; timer.Tick += (s,e) => { if (child.HasExited) ExitThread(); }; timer.Start();
        }
        internal void ShowError(string message) { icon.ShowBalloonTip(5000, "Wonderkid Connector", message, ToolTipIcon.Warning); }
        protected override void ExitThreadCore() { timer.Stop(); timer.Dispose(); icon.Visible = false; icon.ContextMenuStrip.Dispose(); icon.Dispose(); brandIcon.Dispose(); base.ExitThreadCore(); }
    }
}
