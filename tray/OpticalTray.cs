// OpticalTray.cs : tray app for the optical drive lock-out. No admin rights: it shows the state and writes the user's wishes to
// C:\ProgramData\OpticalToLinux\wish.txt; the task OpticalToLinux (optical-to-linux.ps1) does the work. Build: build.ps1 (C# 5, the csc of Windows).
// Test: OpticalTray.exe --shot out.png [--test DIR]  draws the window into a PNG and ends; writes nothing else. DIR: state.json linux.txt status.json wish.txt
using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;

class Drive {
  public string Name, Look, Id, Bus, State = "", Disc = "", Want = "", Restart = "";      // Name = lx name (never shown), Id = Windows InstanceId
  public bool InLinux, Forced, LinuxKnown, Stuck;
  public bool Connected { get { return Bus != null; } }
  static readonly string[] Idle = { "open", "empty", "gone", "stopped", "none", "left", "hold", "pause", "waiting", "noserver", "notready", "nodocker" };
  public bool Busy { get { return InLinux && (!LinuxKnown || Array.IndexOf(Idle, State) < 0); } }
  public bool NeedsReset { get { return Id != null && Id.IndexOf("VID_152D", StringComparison.OrdinalIgnoreCase) >= 0; } }      // drives on a JMicron USB adapter
  public string Where { get { return !Connected ? (Stuck ? "Stuck in USB sharing" : "Not connected") : InLinux ? "Linux" : Forced ? "On its way to Linux" : "Windows"; } }
  public string Doing { get {
    if (Restart == "working") return "Restarting...";
    if (Restart == "asked") return "Restart asked for...";
    if (!Connected) return Restart != "" ? (Stuck ? "Still hangs: full restart follows when no drive is in use" : "Still missing: use Restart USB sharing") : Stuck ? "Hangs: being repaired" : "";
    if (Restart == "inlinux" || Restart == "refused") return "Failed: use Restart USB sharing";
    if (!InLinux) return (Restart == "back" ? "Back. " : "") + (Forced ? "Waiting for Linux to take it" : "");
    if (!LinuxKnown) return "Linux does not answer";
    string d = Disc == "" ? "" : ": " + Disc;
    switch (State) {
      case "ripping": return "Ripping" + d; case "checking": return "Checking" + d; case "reading": return "Reading the disc" + d;
      case "open": return "Open"; case "empty": return "Empty"; case "none": case "stopped": case "gone": return "Not in use";
      case "left": return "Disc left in" + d; case "noserver": return "Waiting for the server" + d; case "notready": return "Drive not ready";
      default: return "Waiting" + d; } } }
  public string Lock(bool lockout) {
    if (Want == "windows") return InLinux || Forced ? "Being given to Windows" : "No, given to Windows";
    if (Forced) return "Yes";
    if (!lockout && Want != "linux") return "No, lock-out is off";
    return Connected && !InLinux ? "Not yet" : "At next reconnect"; }
}

class Snap { public List<Drive> Drives = new List<Drive>(); public bool Lockout = true, Service, UsbOk, LinuxOk, Others; }      // Others: another shared USB device is in Linux

class Wish {
  public bool Lockout = true; public Dictionary<string, string> Drives = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
  const string IdForm = @"USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4}\\[A-Za-z0-9&._#-]{1,100}";
  public static bool GoodId(string id) { return id != null && Regex.IsMatch(id, "^" + IdForm + "\\z"); }
  public static Wish Parse(string t) {
    var w = new Wish(); if (t == null) return w;
    string[] l = t.Replace("\r\n", "\n").TrimEnd('\n').Split('\n');
    if (l.Length < 2 || l[0] != "OTL1" || (l[1] != "lockout on" && l[1] != "lockout off")) return w;
    w.Lockout = l[1] == "lockout on";
    foreach (string s in l.Skip(2)) { var m = Regex.Match(s, "^drive (windows|linux) (" + IdForm + ")\\z"); if (m.Success) w.Drives[m.Groups[2].Value] = m.Groups[1].Value; }
    return w; }
  public override string ToString() {
    var b = new StringBuilder("OTL1\n" + (Lockout ? "lockout on" : "lockout off") + "\n");
    foreach (var k in Drives.Where(x => GoodId(x.Key)).Take(64)) b.Append("drive " + k.Value + " " + k.Key + "\n");
    return b.ToString(); }
}

static class Source {      // everything here runs away from the window's thread
  public static string Test; public static bool ReadOnly;
  const string Data = @"C:\ProgramData\OpticalToLinux", Prog = @"C:\Program Files\OpticalToLinux", Usbipd = @"C:\Program Files\usbipd-win\usbipd.exe";
  const string Bash = "cd ~/dvdrip/lx && cut -d'|' -f2,3 drives.tab && echo ==MAP && ./lxmap.sh && echo ==STAT && ./lxstat.sh";
  static readonly object Gate = new object();
  static string[] lastTab = new string[0];

  static string Run(string exe, string args, int ms) {      // output, or null when it failed or took too long. No window
    try {
      var i = new ProcessStartInfo(exe, args) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true, RedirectStandardInput = true, StandardOutputEncoding = Encoding.UTF8 };
      using (var p = new Process { StartInfo = i }) {
        var o = new StringBuilder(); var done = new ManualResetEvent(false);
        p.OutputDataReceived += (s, e) => { if (e.Data == null) done.Set(); else lock (o) o.Append(e.Data).Append('\n'); };
        p.Start(); p.StandardInput.Close(); p.BeginOutputReadLine(); p.BeginErrorReadLine();
        if (!p.WaitForExit(ms)) { try { p.Kill(); } catch { } return null; }
        if (!done.WaitOne(2000) || p.ExitCode != 0) return null;
        lock (o) return o.ToString(); }
    } catch { return null; } }

  static string ReadText(string f) {
    try { using (var s = new FileStream(f, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) using (var r = new StreamReader(s)) return r.ReadToEnd(); } catch { return null; } }
  static Dictionary<string, object> Json(string t) { try { return t == null ? null : new JavaScriptSerializer().DeserializeObject(t) as Dictionary<string, object>; } catch { return null; } }
  static string Str(Dictionary<string, object> d, string k) { object v; return d != null && d.TryGetValue(k, out v) && v != null ? v.ToString() : null; }
  static bool Yes(Dictionary<string, object> d, string k) { return Str(d, k) == "True"; }
  static IEnumerable<Dictionary<string, object>> List(Dictionary<string, object> d, string k) { object v; if (d == null || !d.TryGetValue(k, out v) || !(v is IEnumerable)) return new Dictionary<string, object>[0]; return ((IEnumerable)v).OfType<Dictionary<string, object>>(); }

  public static Wish ReadWish() { return Wish.Parse(ReadText(Path.Combine(Test ?? Data, "wish.txt"))); }

  public static string Change(Action<Wish> what) {      // null = saved, else what went wrong
    if (ReadOnly) return "This is a test view: nothing is changed.";
    lock (Gate) { try {
      var w = ReadWish(); what(w); Save("wish.txt", w.ToString()); return null; }
      catch (Exception e) { return "The wish could not be saved. Is the lock-out service installed?\n\n" + e.Message; } } }

  public static string Restart() {      // asks the service to restart the USB sharing (usbipd); no Windows prompt. null = asked
    if (ReadOnly) return "This is a test view: nothing is changed.";
    try { Save("restart.txt", "OTL1 restart " + DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ") + "\n"); return null; } catch (Exception e) { return "The restart could not be asked for.\n\n" + e.Message; } }

  static readonly Dictionary<string, DateTime> asked = new Dictionary<string, DateTime>(StringComparer.OrdinalIgnoreCase);
  public static string RestartDrive(string id) {      // asks the service to restart one drive. Requests it has not taken yet stay in the file
    if (ReadOnly) return "This is a test view: nothing is changed.";
    if (!Wish.GoodId(id)) return "This drive cannot be named to the service.";
    lock (Gate) { try {
      var now = DateTime.UtcNow; const string form = "yyyy-MM-ddTHH:mm:ssZ"; var l = new List<string>(); DateTime t;
      foreach (string s in (ReadText(Path.Combine(Data, "restart-drive.txt")) ?? "").Split('\n')) { var p = s.Trim().Split(new[] { ' ' }, 4);
        if (p.Length == 4 && Wish.GoodId(p[3]) && !string.Equals(p[3], id, StringComparison.OrdinalIgnoreCase) && DateTime.TryParse(p[2], null, System.Globalization.DateTimeStyles.AdjustToUniversal, out t) && (now - t).TotalSeconds < 45) l.Add(s.Trim()); }
      l.Add("OTL1 restart-drive " + now.ToString(form) + " " + id); Save("restart-drive.txt", string.Join("\n", l.Skip(Math.Max(0, l.Count - 16))) + "\n"); asked[id] = now; return null;
    } catch (Exception e) { return "The restart could not be asked for.\n\n" + e.Message; } } }

  static void Save(string name, string text) {
    string f = Path.Combine(Data, name), n = f + ".new"; File.WriteAllText(n, text, new ASCIIEncoding());
    if (File.Exists(f)) File.Replace(n, f, null); else File.Move(n, f); }

  public static Snap Collect() {
    string usb = null, lin = null;
    if (Test != null) { usb = ReadText(Path.Combine(Test, "state.json")); lin = ReadText(Path.Combine(Test, "linux.txt")); }
    else {
      var a = new Thread(() => usb = Run(Usbipd, "state", 10000)); a.IsBackground = true; a.Start();
      lin = Run(Path.Combine(Environment.SystemDirectory, "wsl.exe"), "-e bash -c \"" + Bash + "\"", 25000); a.Join(13000); }
    lock (Gate) return Build(usb, lin); }

  static Snap Build(string usb, string lin) {
    var r = new Snap(); var w = ReadWish(); var st = Json(ReadText(Path.Combine(Test ?? Prog, "status.json"))); r.Lockout = w.Lockout;
    DateTime beat; r.Service = DateTime.TryParse(Str(st, "heartbeat"), null, System.Globalization.DateTimeStyles.AdjustToUniversal | System.Globalization.DateTimeStyles.AssumeUniversal, out beat)
      && Math.Abs((DateTime.UtcNow - beat).TotalSeconds) < 90;
    if (Test != null) r.Service = Str(st, "heartbeat") != null;
    var uj = Json(usb); r.UsbOk = uj != null; var dev = List(uj, "Devices").ToList();
    var tab = new List<string>(); var map = new Dictionary<string, string>(); var stat = new Dictionary<string, string[]>(); int part = 0;      // map: name -> bus
    foreach (string raw in (lin ?? "").Split('\n')) { string l = raw.Trim('\r');
      if (l == "==MAP") part = 1; else if (l == "==STAT") part = 2; else if (l == "") continue;
      else if (part == 0) tab.Add(l);
      else if (part == 1) { var f = l.Split(' '); if (f.Length >= 2) map[f[0]] = f[1]; }
      else if (l.StartsWith("DRV|")) { var f = l.Split('|'); if (f.Length >= 8) stat[f[1]] = f; } }
    r.LinuxOk = part == 2; string known = Path.Combine(Test ?? Data, "names.txt");
    var ids = new Dictionary<string, string>();      // lx name -> InstanceId, remembered for drives that are not in Linux now
    foreach (string l in (ReadText(known) ?? "").Split('\n')) { var f = l.Trim().Split('|'); if (f.Length == 2 && Wish.GoodId(f[1])) ids[f[0]] = f[1]; }
    string before = string.Join("\n", ids.Select(x => x.Key + "|" + x.Value));
    foreach (var m in map) { var d = dev.FirstOrDefault(x => Str(x, "BusId") == m.Value); string id = Str(d, "InstanceId"); if (!Wish.GoodId(id)) continue;
      foreach (string o in ids.Where(x => x.Value == id && x.Key != m.Key).Select(x => x.Key).ToList()) ids.Remove(o);
      ids[m.Key] = id; }
    string look = Path.Combine(Test ?? Data, "looks.txt");      // drive names, so that the list is there when Linux does not answer
    if (tab.Count > 0) { if (!tab.SequenceEqual(lastTab)) { lastTab = tab.ToArray(); if (!ReadOnly) try { Save("looks.txt", string.Join("\n", tab)); } catch { } } }
    else tab = (ReadText(look) ?? "").Split('\n').Where(x => x.Contains("|")).ToList();
    if (!ReadOnly) { string now = string.Join("\n", ids.Select(x => x.Key + "|" + x.Value)); if (now != before) try { Save("names.txt", now); } catch { } }

    var looks = tab.Select(x => x.Split('|')).Where(x => x.Length >= 2).Select(x => new { N = x[0], L = Nice(x[1]) }).ToList(); var used = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    foreach (var t in looks) {
      var d = new Drive { Name = t.N, Look = t.L }; var same = looks.Where(x => x.L == t.L).ToList(); if (same.Count > 1) d.Look += " " + (same.IndexOf(t) + 1);
      string id; if (ids.TryGetValue(t.N, out id)) { d.Id = id; used.Add(id); }
      Fill(d, dev, w); string[] f; if (r.LinuxOk && stat.TryGetValue(t.N, out f)) { d.LinuxKnown = true; d.State = f[5]; d.Disc = f[6].Replace('_', ' ').Trim(); }
      r.Drives.Add(d); }
    r.Others = dev.Any(x => !string.IsNullOrEmpty(Str(x, "ClientIPAddress")) && !r.Drives.Any(d => string.Equals(d.Id, Str(x, "InstanceId"), StringComparison.OrdinalIgnoreCase)));
    int extra = 0;
    foreach (var s in List(st, "drives")) { string id = Str(s, "id"); if (!Wish.GoodId(id) || used.Contains(id)) continue;      // optical, but Linux never told us which one
      var d = new Drive { Id = id }; Fill(d, dev, w); if (!d.Connected) continue; d.Look = "Optical drive not named yet " + ++extra; r.Drives.Add(d); }
    // a drive that hangs in the USB sharing: shown on its own row, or on the only row without a drive when it is not known which one it is
    var stuck = List(st, "stuck").Select(x => Str(x, "id")).Where(Wish.GoodId).ToList();
    foreach (var d in r.Drives.Where(x => !x.Connected && x.Id != null)) if (stuck.RemoveAll(x => string.Equals(x, d.Id, StringComparison.OrdinalIgnoreCase)) > 0) d.Stuck = true;
    var gone = r.Drives.Where(x => !x.Connected && !x.Stuck).ToList();
    if (stuck.Count == 1 && gone.Count == 1) { gone[0].Id = stuck[0]; gone[0].Stuck = true; string v; gone[0].Want = w.Drives.TryGetValue(stuck[0], out v) ? v : ""; }
    else foreach (string id in stuck) r.Drives.Add(new Drive { Id = id, Stuck = true, Look = "Optical drive not named yet " + ++extra });
    foreach (var d in r.Drives.Where(x => x.Id != null)) { DateTime a, t = DateTime.MinValue; string res = "";
      foreach (var s in List(st, "restarts")) if (string.Equals(Str(s, "id"), d.Id, StringComparison.OrdinalIgnoreCase)) { res = Str(s, "result") ?? ""; DateTime.TryParse(Str(s, "at"), null, System.Globalization.DateTimeStyles.AdjustToUniversal, out t); }
      if (asked.TryGetValue(d.Id, out a) && a > t.AddSeconds(1) && (DateTime.UtcNow - a).TotalSeconds < 90) res = "asked";
      else if (res != "working" && Test == null && (DateTime.UtcNow - t).TotalMinutes > (d.Connected ? 2 : 30)) res = "";
      d.Restart = res; }
    r.Drives = r.Drives.OrderBy(x => x.Look, StringComparer.OrdinalIgnoreCase).ToList(); return r; }

  static string Nice(string s) { s = Regex.Replace(s, @"\s*\([A-Z]\)\s*$", "").Trim(); return s == "" ? "Drive" : char.ToUpper(s[0]) + s.Substring(1); }
  static void Fill(Drive d, List<Dictionary<string, object>> dev, Wish w) {
    if (d.Id == null) return;
    var u = dev.FirstOrDefault(x => string.Equals(Str(x, "InstanceId"), d.Id, StringComparison.OrdinalIgnoreCase)); d.Bus = Str(u, "BusId"); if (d.Bus == "") d.Bus = null;
    d.InLinux = d.Bus != null && !string.IsNullOrEmpty(Str(u, "ClientIPAddress")); d.Forced = Yes(u, "IsForced");
    string v; if (w.Drives.TryGetValue(d.Id, out v)) d.Want = v; }
}

class Main : Form {
  readonly DataGridView grid = new DataGridView(); readonly Label head = new Label(), note = new Label(); readonly CheckBox all = new CheckBox(), sw = new CheckBox();
  readonly Button toLinux = new Button(), toWindows = new Button(), refresh = new Button(), restart = new Button();
  readonly NotifyIcon tray = new NotifyIcon(); readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();
  readonly ToolStripMenuItem mLock = new ToolStripMenuItem("Lock-out on"); readonly Icon[] icons = new Icon[4];
  Snap snap; int running; bool exit, filling, again; DateTime last = DateTime.MinValue; readonly string shot; readonly Font bold;

  public Main(string shotFile) {
    shot = shotFile; Text = "Optical drives: Windows lock-out"; Font = new Font("Segoe UI", 10f); bold = new Font("Segoe UI Semibold", 13f); AutoScaleMode = AutoScaleMode.Dpi;
    ClientSize = new Size(980, 680); MinimumSize = new Size(820, 420); StartPosition = FormStartPosition.CenterScreen; BackColor = Color.White;
    for (int i = 0; i < 4; i++) icons[i] = Draw(i); Icon = icons[0];
    var top = new Panel { Dock = DockStyle.Top, Size = new Size(980, 104) }; var bottom = new FlowLayoutPanel { Dock = DockStyle.Bottom, Height = 62, Padding = new Padding(12, 10, 0, 0), WrapContents = false };
    head.SetBounds(16, 12, 640, 30); head.Font = bold; note.SetBounds(16, 44, 940, 22); note.ForeColor = Color.DimGray; note.Anchor = AnchorStyles.Left | AnchorStyles.Right | AnchorStyles.Top;
    sw.SetBounds(716, 14, 250, 28); sw.Text = "Keep Windows out of the drives"; sw.AutoCheck = false; sw.Anchor = AnchorStyles.Top | AnchorStyles.Right; sw.Click += (s, e) => Toggle();
    all.SetBounds(19, 74, 200, 24); all.Text = "Select all"; all.Click += (s, e) => { foreach (DataGridViewRow r in grid.Rows) r.Cells[0].Value = all.Checked; Buttons(); };
    top.Controls.AddRange(new Control[] { head, sw, note, all });
    Setup(toLinux, "Send to Linux and lock Windows out", 270); Setup(toWindows, "Give to Windows", 150); Setup(refresh, "Refresh", 100); Setup(restart, "Restart USB sharing", 180); bottom.Controls.AddRange(new Control[] { toLinux, toWindows, refresh, restart }); restart.Click += (s, e) => RestartUsb();
    toLinux.Click += (s, e) => SendLinux(Picked()); toWindows.Click += (s, e) => GiveWindows(false); refresh.Click += (s, e) => { note.Text = "Looking at the drives..."; Look(); };
    grid.Dock = DockStyle.Fill; grid.AllowUserToAddRows = grid.AllowUserToDeleteRows = grid.AllowUserToResizeRows = grid.RowHeadersVisible = grid.MultiSelect = false; grid.BorderStyle = BorderStyle.None; grid.BackgroundColor = Color.White;
    grid.CellBorderStyle = DataGridViewCellBorderStyle.SingleHorizontal; grid.GridColor = Color.Gainsboro; grid.SelectionMode = DataGridViewSelectionMode.FullRowSelect; grid.EnableHeadersVisualStyles = false;
    grid.ColumnHeadersBorderStyle = DataGridViewHeaderBorderStyle.None; grid.ColumnHeadersDefaultCellStyle.BackColor = Color.WhiteSmoke; grid.ColumnHeadersDefaultCellStyle.SelectionBackColor = Color.WhiteSmoke; grid.ColumnHeadersHeight = 32;
    grid.ColumnHeadersHeightSizeMode = DataGridViewColumnHeadersHeightSizeMode.DisableResizing; grid.RowTemplate.Height = 28; grid.DefaultCellStyle.SelectionBackColor = Color.FromArgb(232, 240, 250); grid.DefaultCellStyle.SelectionForeColor = Color.Black;
    grid.Columns.Add(new DataGridViewCheckBoxColumn { Width = 44 }); Column("Drive", 31); Column("Windows locked out", 20); Column("Where it is now", 19); Column("What it is doing", 30); grid.Columns.Add(new DataGridViewButtonColumn { Width = 92, Text = "Restart", UseColumnTextForButtonValue = true, SortMode = DataGridViewColumnSortMode.NotSortable, DefaultCellStyle = new DataGridViewCellStyle { ForeColor = Color.Black, SelectionForeColor = Color.Black, Padding = new Padding(4, 1, 8, 1), Alignment = DataGridViewContentAlignment.MiddleCenter } });
    grid.CellClick += (s, e) => { if (e.RowIndex < 0 || e.ColumnIndex == RestartCol) return; var c = grid.Rows[e.RowIndex].Cells[0]; c.Value = !true.Equals(c.Value); Buttons(); };
    grid.CellContentClick += (s, e) => { if (e.RowIndex >= 0 && e.ColumnIndex == RestartCol) RestartOne((Drive)grid.Rows[e.RowIndex].Tag); };
    Controls.Add(grid); Controls.Add(top); Controls.Add(bottom);

    var menu = new ContextMenuStrip(); var open = new ToolStripMenuItem("Open"); open.Font = new Font(open.Font, FontStyle.Bold); open.Click += (s, e) => Open(); mLock.Click += (s, e) => Toggle();
    menu.Items.Add(open); menu.Items.Add(mLock); menu.Items.Add(new ToolStripSeparator()); menu.Items.Add("Send all to Linux", null, (s, e) => SendAll()); menu.Items.Add("Give all to Windows", null, (s, e) => GiveWindows(true));
    menu.Items.Add("Restart USB sharing", null, (s, e) => RestartUsb()); menu.Items.Add(new ToolStripSeparator()); menu.Items.Add("Exit", null, (s, e) => { exit = true; tray.Visible = false; Application.Exit(); });
    tray.Icon = icons[3]; tray.Text = "Optical drives: looking..."; tray.ContextMenuStrip = menu; tray.MouseClick += (s, e) => { if (e.Button == MouseButtons.Left) Open(); }; tray.Visible = shot == null;
    FormClosing += (s, e) => { if (!exit && e.CloseReason == CloseReason.UserClosing) { e.Cancel = true; Hide(); } };
    timer.Interval = 1000; timer.Tick += (s, e) => { if ((DateTime.UtcNow - last).TotalSeconds >= (Visible ? 7 : hung > 0 ? 10 : 30)) Look(); };
    IntPtr h = Handle; Buttons();
    if (shot == null) { timer.Start(); Look(); }
  }
  const int RestartCol = 5;
  static void Setup(Button b, string t, int w) { b.Text = t; b.Size = new Size(w, 38); b.Margin = new Padding(4, 0, 6, 0); }
  void Column(string t, int weight) { grid.Columns.Add(new DataGridViewTextBoxColumn { HeaderText = t, ReadOnly = true, SortMode = DataGridViewColumnSortMode.NotSortable, AutoSizeMode = DataGridViewAutoSizeColumnMode.Fill, FillWeight = weight }); }
  protected override void SetVisibleCore(bool v) { base.SetVisibleCore(v && (shown || shot != null)); }
  bool shown;
  public void Open() { shown = true; Show(); if (WindowState == FormWindowState.Minimized) WindowState = FormWindowState.Normal; Activate(); Look(); }

  void Look() { Look(null); }
  void Look(Action<Snap> then) {      // one look at a time; the window never waits for it
    if (Interlocked.Exchange(ref running, 1) == 1) { if (then == null) again = true; else { var t = new System.Windows.Forms.Timer { Interval = 300 }; t.Tick += (s, e) => { t.Dispose(); Look(then); }; t.Start(); } return; }
    last = DateTime.UtcNow;
    ThreadPool.QueueUserWorkItem(x => { Snap n = null; try { n = Source.Collect(); } catch { }
      try { BeginInvoke((Action)(() => { running = 0; last = DateTime.UtcNow; if (n != null) { Fill(n); Self(n); } if (then != null) { if (n != null) then(n); else Say("The drives could not be read. Nothing was changed."); } else if (again) { again = false; Look(); } })); } catch { running = 0; } }); }

  // Drives that still hang after the service tried to repair them: only a restart of the whole USB sharing helps. Done without asking, but only when no drive is working or holds a disc and no other USB device is in Linux, and at most every 10 minutes
  static readonly string[] Free = { "open", "empty", "gone", "stopped", "none" }; DateTime lastSelf = DateTime.MinValue; int hung;
  public static bool NeedsFull(Snap n) { return n.Service && n.UsbOk && n.LinuxOk && !n.Others && n.Drives.Any(d => d.Stuck && d.Restart == "missing") && n.Drives.All(d => !d.InLinux || (d.LinuxKnown && Array.IndexOf(Free, d.State) >= 0)) && !n.Drives.Any(d => d.Restart == "working" || d.Restart == "asked"); }
  void Self(Snap n) {
    hung = NeedsFull(n) ? hung + 1 : 0; if (shot != null || hung < 6 || (DateTime.UtcNow - lastSelf).TotalMinutes < 10) return;
    hung = 0; lastSelf = DateTime.UtcNow; if (Source.Restart() == null) head.Text = "Restarting the USB sharing: a drive hangs and no drive is in use"; }

  public void Fill(Snap n) {
    snap = n; filling = true; var ticked = new HashSet<string>(Picked().Select(Key)); int top = grid.FirstDisplayedScrollingRowIndex; int cur = grid.CurrentRow == null ? -1 : grid.CurrentRow.Index; grid.SuspendLayout(); grid.Rows.Clear();
    foreach (var d in n.Drives) {
      var r = grid.Rows[grid.Rows.Add(ticked.Contains(Key(d)), d.Look, d.Lock(n.Lockout), d.Where, d.Doing)]; r.Tag = d;
      string l = d.Lock(n.Lockout); r.Cells[2].Style.ForeColor = r.Cells[2].Style.SelectionForeColor = l == "Yes" ? Color.Green : l.StartsWith("No") ? Color.Firebrick : Color.DarkGoldenrod;
      if (!d.Connected) r.DefaultCellStyle.ForeColor = r.DefaultCellStyle.SelectionForeColor = Color.Gray; }
    if (top >= 0 && top < grid.Rows.Count) grid.FirstDisplayedScrollingRowIndex = top; grid.ClearSelection(); if (cur >= 0 && cur < grid.Rows.Count) grid.CurrentCell = grid.Rows[cur].Cells[1]; if (shot != null) grid.ClearSelection();
    grid.ResumeLayout(); filling = false;
    int s = Level(n); string[] big = { "Windows is locked out of all drives", "Windows is locked out of some drives", "The lock-out is off", "The lock-out service is not running" };
    if (s == 0 && n.Drives.Any(d => !d.Forced)) big[0] = "The lock-out is on";
    head.Text = big[s]; head.ForeColor = Shade(s); Icon = tray.Icon = icons[s]; tray.Text = "Optical drives: " + new[] { "Windows locked out", "partly locked out", "lock-out off", "service not running" }[s];
    int wait = n.Drives.Count(d => d.Lock(n.Lockout) == "At next reconnect");
    note.Text = !n.UsbOk ? "The USB sharing program does not answer. The list may be wrong." : s == 3 ? "Changes made here are kept and carried out when the service runs." : !n.LinuxOk ? "Linux does not answer, so it is not known what the drives are doing."
      : wait > 0 ? wait + (wait == 1 ? " drive is" : " drives are") + " locked the next time " + (wait == 1 ? "it is" : "they are") + " connected. While in Linux, Windows cannot use " + (wait == 1 ? "it" : "them") + " anyway." : "";
    sw.Checked = mLock.Checked = n.Lockout; mLock.Text = n.Lockout ? "Lock-out is on (click to turn off)" : "Lock-out is off (click to turn on)"; Buttons(); }
  static int Level(Snap n) { return !n.Service ? 3 : !n.Lockout ? 2 : n.Drives.Any(d => d.Want == "windows" || (d.Connected && !d.InLinux && !d.Forced)) ? 1 : 0; }
  static string Key(Drive d) { return d.Name ?? d.Id; }
  List<Drive> Picked() { return grid.Rows.Cast<DataGridViewRow>().Where(r => true.Equals(r.Cells[0].Value) && r.Tag != null).Select(r => (Drive)r.Tag).ToList(); }
  void Buttons() { if (filling) return; int n = Picked().Count; toLinux.Enabled = toWindows.Enabled = n > 0; all.Checked = n > 0 && n == grid.Rows.Count; }
  void Say(string t) { MessageBox.Show(this, t, "Optical drives", MessageBoxButtons.OK, MessageBoxIcon.Information); }
  void Untick() { foreach (DataGridViewRow r in grid.Rows) r.Cells[0].Value = false; Buttons(); }
  bool Apply(Action<Wish> a) { string e = Source.Change(a); if (e != null) { Say(e); return false; } Look(); var t = new System.Windows.Forms.Timer { Interval = 5000 }; t.Tick += (s, x) => { t.Dispose(); Look(); }; t.Start(); return true; }

  void Toggle() {
    if (snap == null) return; bool on = !snap.Lockout;
    if (!on && MessageBox.Show(this, "Turn the lock-out off?\n\nWindows can then grab a drive whenever it is connected. Drives that are in Linux now stay there and keep ripping.", "Optical drives", MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) != DialogResult.Yes) return;
    Apply(w => { w.Lockout = on; if (!on) foreach (string k in w.Drives.Where(x => x.Value == "linux").Select(x => x.Key).ToList()) w.Drives.Remove(k); }); }
  void SendAll() { Apply(w => { w.Lockout = true; w.Drives.Clear(); }); }
  void SendLinux(List<Drive> l) {
    var ok = l.Where(d => d.Id != null).ToList(); if (ok.Count == 0) { Say(Never(l)); return; }
    if (Apply(w => { foreach (var d in ok) if (w.Lockout) w.Drives.Remove(d.Id); else w.Drives[d.Id] = "linux"; })) { Untick(); if (ok.Count < l.Count) Say(Never(l.Except(ok))); } }
  void RestartUsb() {      // disconnects every drive for a moment. Looks first; while a drive is working it asks, and the user can force it
    note.Text = "Checking what the drives are doing...";
    Look(n => {
      if (!n.Service) { Say("The lock-out service is not running, so it cannot restart the USB sharing."); return; }
      var busy = n.Drives.Where(d => d.Busy).ToList();
      if ((busy.Count > 0 || !n.LinuxOk) && MessageBox.Show(this, (!n.LinuxOk ? "Linux does not answer, so it is not known whether a drive is ripping. A rip that is running would be broken off." : "This breaks off the work on:\n\n" + Names(busy) + "\n\n" + (busy.Count == 1 ? "That disc has" : "Those discs have") + " to be done again from the start.")
        + "\n\nRestart the USB sharing anyway?", "Force a restart?", MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2) != DialogResult.Yes) { note.Text = "Not restarted."; return; }
      string e = Source.Restart(); if (e != null) { Say(e); return; }
      head.Text = "Restarting the USB sharing..."; note.Text = "All drives disconnect and come back in Linux by themselves, in about half a minute."; });
  }
  void RestartOne(Drive picked) {      // one drive only. Looks first; while it is working it asks, and the user can force it
    string key = Key(picked); note.Text = "Checking what this drive is doing...";
    Look(n => {
      if (!n.Service) { Say("The lock-out service is not running, so it cannot restart a drive."); return; }
      if (!n.UsbOk) { Say("The USB sharing program does not answer. Use \"Restart USB sharing\"."); return; }
      var d = n.Drives.FirstOrDefault(x => Key(x) == key); if (d == null) { Say("This drive is not in the list any more."); return; }
      if (d.Id == null) { Say("Windows does not see " + d.Look + " at all, so it cannot be restarted alone. Use \"Restart USB sharing\"."); return; }
      string ask = Force(d); if (ask != null && MessageBox.Show(this, ask, "Force a restart?", MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2) != DialogResult.Yes) { note.Text = "Not restarted."; return; }
      string e = Source.RestartDrive(d.Id); if (e != null) { Say(e); return; }
      note.Text = d.Look + " is being restarted. The other drives keep working."; var t = new System.Windows.Forms.Timer { Interval = 3000 }; t.Tick += (s, x) => { t.Dispose(); Look(); }; t.Start(); }); }
  static string Force(Drive d) {      // the question before a drive is restarted, or null when nothing can be broken off
    if (d.InLinux && !d.LinuxKnown) return "Linux does not answer, so it is not known whether " + d.Look + " is ripping. A rip that is running would be broken off.\n\nRestart this drive anyway?";
    if (d.Busy) return "This breaks off the work on:\n\n" + Names(new[] { d }) + "\n\nThat disc has to be done again from the start. The other drives keep working.\n\nRestart this drive anyway?";
    if (d.Connected && !d.InLinux && !d.Forced) return d.Look + " is in Windows. If a program is using it now, that is broken off.\n\nRestart this drive anyway?";
    return null; }

  static string Never(IEnumerable<Drive> l) { return "Not connected since this app was installed, so nothing can be set for:\n\n" + Names(l); }
  static string Names(IEnumerable<Drive> l) { return string.Join("\n", l.Select(d => "   " + d.Look + (d.Busy ? "  (" + d.Doing + ")" : ""))); }

  void GiveWindows(bool every) {      // looks at the drives again first, so that a rip that has just started counts too
    var keys = new HashSet<string>(Picked().Select(Key)); note.Text = "Checking what the drives are doing...";
    Look(n => {
      var l = n.Drives.Where(d => every || keys.Contains(Key(d))).ToList(); var no = l.Where(d => d.Id == null).ToList(); l = l.Except(no).ToList();
      if (!n.UsbOk) { Say("The USB sharing program does not answer, so it is not known where the drives are. Nothing was changed."); return; }
      if (l.Count == 0) { Say(no.Count > 0 ? Never(no) : "No drive to give to Windows."); return; }
      var busy = l.Where(d => d.Busy).ToList();
      if (busy.Count > 0) {
        var free = l.Except(busy).ToList(); int a = Ask(busy, free.Count);
        if (a == 0) return; if (a == 1) l = free;
        else if (MessageBox.Show(this, "This breaks off the work on:\n\n" + Names(busy) + "\n\nThe disc has to be done again from the start. Really take " + (busy.Count == 1 ? "this drive" : "these drives") + " away now?", "Break off a rip?", MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2) != DialogResult.Yes) return; }
      var reset = l.Where(d => d.InLinux && d.NeedsReset).ToList();
      if (reset.Count > 0 && MessageBox.Show(this, "A drive on this kind of USB adapter can disappear when it leaves Linux. If it does not show up in Windows, press \"Restart\" on its row.\n\n" + Names(reset) + "\n\nGo on?", "Optical drives", MessageBoxButtons.OKCancel, MessageBoxIcon.Information) != DialogResult.OK) return;
      if (Apply(w => { if (every) w.Lockout = false; foreach (var d in l) w.Drives[d.Id] = "windows"; })) Untick(); }); }

  int Ask(List<Drive> busy, int free) {      // 0 = nothing, 1 = only the free drives, 2 = the busy ones too (asks once more)
    using (var f = new Form { Text = "Not done: a drive is working", Font = Font, BackColor = Color.White, FormBorderStyle = FormBorderStyle.FixedDialog, MaximizeBox = false, MinimizeBox = false, StartPosition = FormStartPosition.CenterScreen, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, ShowInTaskbar = false }) {
      var p = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, AutoSize = true, Padding = new Padding(14), WrapContents = false };
      p.Controls.Add(new Label { AutoSize = true, MaximumSize = new Size(560, 0), Margin = new Padding(3, 3, 3, 14), Text = (busy.Count == 1 ? "This drive is" : "These drives are") + " in use and will not be given to Windows:\n\n" + Names(busy) });
      var b = new FlowLayoutPanel { AutoSize = true, WrapContents = false }; int r = 0;
      Action<string, int, int> add = (t, w, v) => { var x = new Button { Text = t, Size = new Size(w, 36) }; x.Click += (s, e) => { r = v; f.Close(); }; b.Controls.Add(x); if (v == 0) { f.CancelButton = x; f.AcceptButton = x; } };
      add("Leave it", 110, 0); if (free > 0) add("Give only the " + free + " free", 170, 1); add("Break off the work...", 180, 2); p.Controls.Add(b); f.Controls.Add(p); f.ShowDialog(this); return r; } }

  static Color Shade(int s) { return new[] { Color.FromArgb(30, 130, 60), Color.FromArgb(200, 125, 0), Color.FromArgb(200, 40, 40), Color.FromArgb(110, 110, 110) }[s]; }
  static Icon Draw(int s) {      // a silver CD with a padlock: green closed = locked out, amber closed = partly, red open = off, grey with ! = service not running
    using (var b = new Bitmap(64, 64)) { using (var g = Graphics.FromImage(b)) { g.SmoothingMode = SmoothingMode.AntiAlias;
      using (var cd = new System.Drawing.Drawing2D.GraphicsPath()) { cd.AddEllipse(1, 1, 58, 58); cd.AddEllipse(23, 23, 14, 14);      // the hole stays clear
        using (var br = new SolidBrush(Color.FromArgb(205, 212, 222))) g.FillPath(br, cd); g.SetClip(cd);
        Color[] sheen = { Color.FromArgb(150, 120, 200, 255), Color.FromArgb(150, 190, 150, 255), Color.FromArgb(150, 255, 170, 200), Color.FromArgb(170, 255, 255, 255) };
        for (int i = 0; i < 4; i++) using (var br = new SolidBrush(sheen[i])) { g.FillPie(br, -4, -4, 68, 68, 195 + i * 17, 18); g.FillPie(br, -4, -4, 68, 68, 15 + i * 17, 18); }
        g.ResetClip(); using (var p = new Pen(Color.FromArgb(90, 100, 115), 2.5f)) { g.DrawEllipse(p, 2, 2, 56, 56); g.DrawEllipse(p, 23, 23, 14, 14); } }
      Color c = Shade(s); RectangleF body = new RectangleF(25, 37, 37, 26);
      using (var o = new Pen(Color.White, 13)) using (var p = new Pen(c, 7)) { float dx = s == 2 ? 10 : 0, up = s == 2 ? 4 : 0;      // shackle, swung open when the lock-out is off
        foreach (var q in new[] { o, p }) { g.DrawArc(q, 33 - dx, 20 - up, 21, 24, 180, 180); g.DrawLine(q, 33 - dx, 32 - up, 33 - dx, s == 2 ? 33 : 40); g.DrawLine(q, 54 - dx, 32 - up, 54 - dx, 40); } }
      g.FillRectangle(Brushes.White, body.X - 3, body.Y - 3, body.Width + 5, body.Height + 4); using (var br = new SolidBrush(c)) g.FillRectangle(br, body);
      if (s == 3) { g.FillRectangle(Brushes.White, 41, 40, 6, 12); g.FillRectangle(Brushes.White, 41, 55, 6, 5); } else { g.FillEllipse(Brushes.White, 39, 42, 10, 10); g.FillRectangle(Brushes.White, 42, 48, 4, 10); } }
      return Icon.FromHandle(b.GetHicon()); } }

  public void Shoot() {      // test: draw the window and the four tray icons into a PNG
    Location = new Point(-4000, -4000); StartPosition = FormStartPosition.Manual; ShowInTaskbar = false; var n = Source.Collect(); shown = true; Show(); Fill(n); Application.DoEvents();
    using (var b = new Bitmap(Width, Height + 40)) { DrawToBitmap(b, new Rectangle(0, 0, Width, Height)); using (var g = Graphics.FromImage(b)) for (int i = 0; i < 4; i++) g.DrawIcon(icons[i], 10 + i * 44, Height + 4); b.Save(shot); } }
}

static class Program {
  [STAThread] static int Main(string[] a) {
    string shot = null; for (int i = 0; i + 1 < a.Length; i++) { if (a[i] == "--shot") shot = a[i + 1]; if (a[i] == "--test") Source.Test = a[i + 1]; }
    Application.EnableVisualStyles(); Application.SetCompatibleTextRenderingDefault(false);
    if (shot != null || Source.Test != null) { Source.ReadOnly = true; if (shot == null) return 2; using (var f = new Main(shot)) f.Shoot(); return 0; }
    bool first; using (var m = new Mutex(true, @"Local\OpticalTray", out first)) using (var show = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\OpticalTrayOpen")) {
      if (!first) { show.Set(); return 0; }      // already running: open its window
      var f = new Main(null); ThreadPool.RegisterWaitForSingleObject(show, (s, t) => { try { f.BeginInvoke((Action)f.Open); } catch { } }, null, -1, false);
      Application.Run(f); GC.KeepAlive(m); }
    return 0; }
}
