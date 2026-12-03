// MaxTools arayüzü (C#).
// MaxTools.ms bu dosyayı Max içinde derler. Tüm olaylar ve animasyonlar burada (C#) işlenir;
// MAXScript tarafında hiç .NET olay işleyicisi bulunmaz (MAXScript GC hatalarının kaynağıydı).
// Butonlar MAXScript'i ManagedServices.MaxscriptSDK.ExecuteMaxscriptCommand ile çağırır: MT_UIAction "<id>"
// MAXScript değerleri GetInt / GetText ile okur; durum çubuğunu SetStatus / SetProgress ile günceller.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Net;
using System.Reflection;
using System.Text.RegularExpressions;
using System.Windows.Forms;

#if MAXFORM
public class MTForm : MaxCustomControls.MaxForm
#else
public class MTForm : Form
#endif
{
    // ----- Tema -----
    static readonly Color cBg = Color.FromArgb(24, 25, 32);
    static readonly Color cSide = Color.FromArgb(17, 18, 24);
    static readonly Color cCard = Color.FromArgb(32, 34, 44);
    static readonly Color cBorder = Color.FromArgb(48, 51, 66);
    static readonly Color cInput = Color.FromArgb(22, 23, 30);
    static readonly Color cBtn = Color.FromArgb(46, 49, 63);
    static readonly Color cBtnHover = Color.FromArgb(62, 66, 84);
    static readonly Color cBtnPress = Color.FromArgb(36, 38, 48);
    static readonly Color cAccent = Color.FromArgb(124, 92, 255);
    static readonly Color cAccentHover = Color.FromArgb(146, 121, 255);
    static readonly Color cAccentPress = Color.FromArgb(104, 74, 230);
    static readonly Color cNavHover = Color.FromArgb(28, 29, 38);
    static readonly Color cNavActive = Color.FromArgb(38, 34, 62);
    static readonly Color cText = Color.FromArgb(232, 233, 240);
    static readonly Color cMuted = Color.FromArgb(138, 141, 158);
    static readonly Color cFaint = Color.FromArgb(90, 93, 110);
    static readonly Color cOk = Color.FromArgb(74, 222, 128);
    static readonly Color cWarn = Color.FromArgb(251, 191, 36);
    static readonly Color cErr = Color.FromArgb(248, 113, 113);
    static readonly Color cBusy = Color.FromArgb(96, 165, 250);
    static readonly Color cDanger = Color.FromArgb(232, 72, 85);
    static readonly Color cTrack = Color.FromArgb(30, 31, 40);

    // ----- MAXScript köprüsü -----
    // 1) ManagedServices.MaxscriptSDK.ExecuteMaxscriptCommand (yüklü değilse adıyla / Max klasöründen yüklenir)
    // 2) Bulunamazsa yedek: UIEvent olayı (MAXScript tek bir işleyiciyle PendingCmd'yi çalıştırır)
    static MethodInfo execMI;
    static object[] execExtra = new object[0];   // komuttan sonraki ek parametreler (Max 2026+)
    static string bridgeInfo = string.Empty;
    static string maxRoot;
    public static List<string> TestLog = new List<string>();
    static MTForm current;

    public event EventHandler UIEvent;
    public string PendingCmd = string.Empty;

    public static bool HasBridge()
    {
        FindBridge();
        return execMI != null;
    }

    public void SetMaxRoot(string path) { maxRoot = path; }

    public string BridgeInfo() { FindBridge(); return bridgeInfo; }

    static void FindBridge()
    {
        if (execMI != null) return;
        System.Text.StringBuilder sb = new System.Text.StringBuilder();
        Assembly ms = null;
        foreach (Assembly a in AppDomain.CurrentDomain.GetAssemblies())
        {
            try { if (a.GetName().Name == "ManagedServices") { ms = a; sb.Append("found loaded; "); break; } } catch { }
        }
        if (ms == null)
        {
            try { ms = Assembly.Load("ManagedServices"); sb.Append("loaded by name; "); }
            catch (Exception ex) { sb.Append("load by name failed: " + ex.Message + "; "); }
        }
        if (ms == null && !string.IsNullOrEmpty(maxRoot))
        {
            string p = System.IO.Path.Combine(maxRoot, "ManagedServices.dll");
            try { ms = Assembly.LoadFrom(p); sb.Append("loaded from " + p + "; "); }
            catch (Exception ex) { sb.Append("load from file failed: " + ex.Message + "; "); }
        }
        if (ms != null)
        {
            Type t = null;
            try { t = ms.GetType("ManagedServices.MaxscriptSDK"); } catch { }
            if (t == null) sb.Append("type ManagedServices.MaxscriptSDK not found; ");
            else
            {
                execMI = t.GetMethod("ExecuteMaxscriptCommand", new Type[] { typeof(string) });
                // 3ds Max 2026: ExecuteMaxscriptCommand(string, ScriptSource) -> ek parametreler varsayılanla doldurulur
                if (execMI == null)
                {
                    foreach (MethodInfo mi in t.GetMethods(BindingFlags.Public | BindingFlags.Static))
                    {
                        if (mi.Name != "ExecuteMaxscriptCommand") continue;
                        ParameterInfo[] ps = mi.GetParameters();
                        if (ps.Length < 2 || ps[0].ParameterType != typeof(string)) continue;
                        object[] extra = new object[ps.Length - 1];
                        for (int i = 1; i < ps.Length; i++)
                        {
                            Type pt = ps[i].ParameterType;
                            if (ps[i].IsOptional) extra[i - 1] = ps[i].DefaultValue;
                            else if (pt.IsEnum) extra[i - 1] = Enum.ToObject(pt, 0);   // ScriptSource.NotSpecified
                            else if (pt.IsValueType) extra[i - 1] = Activator.CreateInstance(pt);
                            else extra[i - 1] = null;
                        }
                        execMI = mi;
                        execExtra = extra;
                        sb.Append("bridge OK (" + ps.Length + " parameters); ");
                        break;
                    }
                }
                if (execMI == null)
                {
                    sb.Append("method not found; available: ");
                    foreach (MethodInfo mi in t.GetMethods(BindingFlags.Public | BindingFlags.Static)) sb.Append(mi.Name + " ");
                }
                else sb.Append("bridge OK");
            }
        }
        bridgeInfo = sb.ToString();
    }

    // Çalışan bir MAXScript komutu varken (ör. görünümde nokta seçimi) yeni buton komutları yok sayılır
    static int execDepth;

    static void Exec(string cmd)
    {
        execDepth++;
        try { ExecInner(cmd); }
        finally { execDepth--; }
    }

    static void ExecInner(string cmd)
    {
        FindBridge();
        if (execMI != null)
        {
            object[] args = new object[1 + execExtra.Length];
            args[0] = cmd;
            Array.Copy(execExtra, 0, args, 1, execExtra.Length);
            try { execMI.Invoke(null, args); return; }
            catch (Exception ex) { TestLog.Add("EXEC ERROR: " + ex.Message); }
        }
        // Yedek yol: MAXScript'teki tek olay işleyicisine bildir
        MTForm f = current;
        if (f != null && f.UIEvent != null)
        {
            f.PendingCmd = cmd;
            try { f.UIEvent(f, EventArgs.Empty); } catch (Exception ex) { TestLog.Add("EVENT ERROR: " + ex.Message); }
            return;
        }
        TestLog.Add(cmd);
    }

    // ----- Durum -----
    Panel content, progTrack, progFill, statusDot, indicator;
    Label title, subtitle, statusText;
    const int PageCount = 9;
    Panel[] pages = new Panel[PageCount];
    Panel[] navs = new Panel[PageCount];
    Label[] navIco = new Label[PageCount], navTxt = new Label[PageCount];
    int page = 1;

    // Duyarlı yerleşim
    Panel root, side, hdr, sb, logo;
    Label lblApp, lblVer, lblMenu, lblFooter, closeBtn, updBtn;
    readonly List<Control>[] pageCards = MakeCardLists();
    int buildingPage = 1;
    double lastPct;
    bool compact;
    const int Grip = 5;          // kenar/köşe boyutlandırma payı (piksel)
    const int CardW = 305, CardGap = 14, CardMargin = 10;
    public int LastW = 880, LastH = 610;
    Point dragOff;
    bool dragging;
    NativeWindow ownerWin;

    readonly Dictionary<string, TextBox> texts = new Dictionary<string, TextBox>();
    readonly Dictionary<string, int[]> limits = new Dictionary<string, int[]>();
    readonly Dictionary<string, int> states = new Dictionary<string, int>();
    readonly Dictionary<string, List<Label>> segLabels = new Dictionary<string, List<Label>>();
    readonly Dictionary<string, Panel[]> toggles = new Dictionary<string, Panel[]>();

    // Animasyon hedefleri
    readonly Timer anim = new Timer();
    readonly Dictionary<Control, Color> colorTo = new Dictionary<Control, Color>();
    readonly Dictionary<Control, int> leftTo = new Dictionary<Control, int>();
    readonly Dictionary<Control, int> topTo = new Dictionary<Control, int>();

    public int LastX, LastY;
    public int Page { get { return page; } }

    static readonly string[][] PageInfo = new string[][]
    {
        new string[] { "Modeling", "Detach, merge and scene tools" },
        new string[] { "UV", "Seams, unwrapping, straightening and packing" },
        new string[] { "Naming", "Engine-ready object names" },
        new string[] { "LOD & Collision", "Game-ready optimization tools" },
        new string[] { "Cables", "Route-based cable and tape generator" },
        new string[] { "Tiles", "Parquet and tiles on any flat surface" },
        new string[] { "MultiTexture", "Corona materials with several maps per channel" },
        new string[] { "Macros", "Record your steps once, replay them on any selection" },
        new string[] { "Spline Array", "Railings, fences and parts repeated along a spline" }
    };
    static readonly int[] PageIcons = new int[] { 0xE70F, 0xE8A9, 0xE8AC, 0xE7FC, 0xE71B, 0xE80A, 0xE790, 0xE7C8, 0xE81E };

    static List<Control>[] MakeCardLists()
    {
        List<Control>[] a = new List<Control>[PageCount];
        for (int i = 0; i < PageCount; i++) a[i] = new List<Control>();
        return a;
    }

    public MTForm()
    {
        anim.Interval = 15;
        anim.Tick += OnAnimTick;
        liveTimer.Interval = 350;
        liveTimer.Tick += OnLiveTick;
        current = this;
        SetStyle(ControlStyles.ResizeRedraw, true);
    }

    // Başlangıç boyutu (MAXScript son boyutu INI'den verir)
    public void SetStartSize(int w, int h)
    {
        if (w >= MinimumSize.Width && h >= MinimumSize.Height) Size = new Size(w, h);
    }

    // Kenarlıksız pencerede kenar/köşeden boyutlandırma
    protected override void WndProc(ref Message m)
    {
        const int WM_NCHITTEST = 0x84;
        if (m.Msg == WM_NCHITTEST && WindowState == FormWindowState.Normal)
        {
            base.WndProc(ref m);
            long lp = m.LParam.ToInt64();
            Point p = PointToClient(new Point((short)(lp & 0xFFFF), (short)((lp >> 16) & 0xFFFF)));
            bool l = p.X < Grip, r = p.X >= ClientSize.Width - Grip;
            bool t = p.Y < Grip, b = p.Y >= ClientSize.Height - Grip;
            int hit = 0;
            if (t && l) hit = 13; else if (t && r) hit = 14;
            else if (b && l) hit = 16; else if (b && r) hit = 17;
            else if (l) hit = 10; else if (r) hit = 11;
            else if (t) hit = 12; else if (b) hit = 15;
            if (hit != 0) m.Result = (IntPtr)hit;
            return;
        }
        base.WndProc(ref m);
    }

    // İnce dış çerçeve
    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        using (Pen pen = new Pen(cBorder))
            e.Graphics.DrawRectangle(pen, 0, 0, ClientSize.Width - 1, ClientSize.Height - 1);
    }

    // ================= Kurulum =================
    public void Build(string version, int startPage)
    {
        SuspendLayout();
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        Text = "MaxTools";
        StartPosition = FormStartPosition.Manual;
        MinimumSize = new Size(420, 420);
        Size = new Size(880, 610);
        BackColor = cSide;
        Padding = new Padding(Grip);
        DoubleBuffered = true;
        KeyPreview = true;

        root = new Panel();
        root.Dock = DockStyle.Fill;
        root.BackColor = cBg;
        Controls.Add(root);

        // Sol menü
        side = Pnl(root, 0, 0, 190, 598, cSide, 0);
        Drag(side);
        logo = Pnl(side, 20, 22, 34, 34, cAccent, 9);
        Lbl(logo, "M", 0, 0, 34, 34, 14f, true, Color.White, ContentAlignment.MiddleCenter, null);
        lblApp = Lbl(side, "MAX TOOLS", 64, 20, 120, 20, 11f, true, cText, ContentAlignment.MiddleLeft, null);
        lblVer = Lbl(side, version, 64, 39, 120, 18, 8f, false, cMuted, ContentAlignment.MiddleLeft, null);
        Drag(lblApp); Drag(lblVer); Drag(logo);
        lblMenu = Lbl(side, "MENU", 24, 80, 100, 16, 7.5f, true, cFaint, ContentAlignment.MiddleLeft, null);

        indicator = Pnl(side, 0, 112, 4, 20, cAccent, 2);
        for (int i = 0; i < PageCount; i++)
        {
            int idx = i + 1;
            Panel nav = Pnl(side, 12, 102 + i * 46, 166, 40, cSide, 9);
            Label ico = Lbl(nav, char.ConvertFromUtf32(PageIcons[i]), 8, 0, 32, 40, 12f, false, cMuted, ContentAlignment.MiddleCenter, "Segoe MDL2 Assets");
            Label txt = Lbl(nav, PageInfo[i][0], 44, 0, 120, 40, 9.5f, false, cMuted, ContentAlignment.MiddleLeft, null);
            navs[i] = nav; navIco[i] = ico; navTxt[i] = txt;
            foreach (Control c in new Control[] { nav, ico, txt })
            {
                c.Cursor = Cursors.Hand;
                // Aktif sayfaya tekrar tıklamak bölüm listesini açar / kapar
                c.Click += delegate { if (page == idx) ToggleNavOpen(idx - 1); else ShowPage(idx); };
                c.MouseEnter += delegate { if (page != idx) AnimColor(nav, cNavHover); };
                c.MouseLeave += delegate { if (page != idx) AnimColor(nav, cSide); };
            }
        }
        lblFooter = Lbl(side, "Fast modeling tools", 24, 560, 160, 18, 8f, false, cFaint, ContentAlignment.MiddleLeft, null);

        // Başlık
        hdr = Pnl(root, 190, 0, 668, 64, cBg, 0);
        Drag(hdr);
        title = Lbl(hdr, "", 24, 10, 450, 30, 15f, true, cText, ContentAlignment.MiddleLeft, null);
        subtitle = Lbl(hdr, "", 25, 38, 450, 20, 9f, false, cMuted, ContentAlignment.MiddleLeft, null);
        Drag(title); Drag(subtitle);
        Label cl = Lbl(hdr, char.ConvertFromUtf32(0xE8BB), 620, 14, 34, 30, 9f, false, cMuted, ContentAlignment.MiddleCenter, "Segoe MDL2 Assets");
        cl.BackColor = cBg;
        cl.Cursor = Cursors.Hand;
        Round(cl, 7);
        cl.MouseEnter += delegate { AnimColor(cl, cDanger); cl.ForeColor = Color.White; };
        cl.MouseLeave += delegate { AnimColor(cl, cBg); cl.ForeColor = cMuted; };
        cl.Click += delegate { Close(); };
        closeBtn = cl;

        // Güncelleme kontrolü butonu (kapatmanın solunda)
        Label up = Lbl(hdr, char.ConvertFromUtf32(0xE895), 582, 14, 34, 30, 10f, false, cMuted, ContentAlignment.MiddleCenter, "Segoe MDL2 Assets");
        up.BackColor = cBg;
        up.Cursor = Cursors.Hand;
        Round(up, 7);
        up.MouseEnter += delegate { AnimColor(up, cBtn); up.ForeColor = cText; };
        up.MouseLeave += delegate { AnimColor(up, cBg); up.ForeColor = cMuted; };
        up.Click += delegate { CheckForUpdates(false); };
        new ToolTip().SetToolTip(up, "Check for updates");
        updBtn = up;

        // İçerik
        content = Pnl(root, 190, 64, 668, 500, cBg, 0);
        BuildModelPage();
        BuildUVPage();
        BuildNamePage();
        BuildGamePage();
        BuildCablePage();
        BuildTilesPage();
        BuildMtxPage();
        BuildMacroPage();
        BuildSaPage();
        BuildNavSubs();

        // Durum çubuğu
        sb = Pnl(root, 190, 564, 668, 34, cSide, 0);
        progTrack = Pnl(sb, 0, 0, 668, 2, cTrack, 0);
        progFill = Pnl(progTrack, 0, 0, 0, 2, cAccent, 0);
        statusDot = Pnl(sb, 20, 15, 8, 8, cMuted, 4);
        statusText = Lbl(sb, "Ready.", 36, 2, 610, 32, 8.5f, false, cMuted, ContentAlignment.MiddleLeft, null);

        FormClosing += OnFormClosing;
        // Panel arka plana geçince Max kısayollarını geri aç
        Deactivate += delegate
        {
            Exec("enableAccelerators = true");
            CommitEdit();   // viewport'a geçerken yazılan değer onaylansın
        };
        // Metin kutusu dışında herhangi bir yere tıklamak yazılan değeri onaylar (Enter gerekmez)
        HookCommitOnClick(this);
        // Panele dönünce kablo listesini sahneyle eşitle (silinen / eklenen noktalar)
        Activated += delegate { if (page == CablePage) CableRefreshLater(); };
        // Açılışta hiçbir metin kutusu odak almasın (yoksa Max kısayolları kapanırdı)
        Shown += delegate { ActiveControl = null; };
        root.Resize += delegate { Relayout(); };
        ResumeLayout();
        Relayout();

        if (startPage < 1 || startPage > PageCount) startPage = 1;
        ShowPage(startPage);
        // İlk açılışta animasyonsuz doğru konum/renk
        indicator.Top = navs[startPage - 1].Top + 10;
        navs[startPage - 1].BackColor = cNavActive;
    }

    // Max'e bağlı olarak göster. x/y ekranda değilse ortala.
    public void ShowWith(long ownerHwnd, int x, int y)
    {
        Point pt = new Point(x, y);
        bool onScreen = false;
        foreach (Screen s in Screen.AllScreens) if (s.WorkingArea.Contains(pt)) onScreen = true;
        if (!onScreen)
        {
            Rectangle wa = Screen.PrimaryScreen.WorkingArea;
            pt = new Point(wa.Left + (wa.Width - Width) / 2, wa.Top + (wa.Height - Height) / 2);
        }
        Location = pt;
#if MAXFORM
        ShowModeless();
#else
        if (ownerHwnd != 0)
        {
            ownerWin = new NativeWindow();
            ownerWin.AssignHandle(new IntPtr(ownerHwnd));
            Show(ownerWin);
        }
        else Show();
#endif
    }

    void OnFormClosing(object sender, FormClosingEventArgs e)
    {
        LastX = Left; LastY = Top;
        LastW = Width; LastH = Height;
        anim.Stop();
        Exec("MT_UIClosed()");
        if (current == this) current = null;
        if (ownerWin != null) { try { ownerWin.ReleaseHandle(); } catch { } ownerWin = null; }
    }

    // ================= MAXScript API =================
    // type: 0 bilgi, 1 tamam, 2 uyarı, 3 hata, 4 çalışıyor
    public void SetStatus(string msg, int type)
    {
        if (IsDisposed) return;
        Color c = type == 1 ? cOk : type == 2 ? cWarn : type == 3 ? cErr : type == 4 ? cBusy : cMuted;
        statusDot.BackColor = c;
        statusText.ForeColor = type == 0 ? cMuted : cText;
        statusText.Text = msg;
        statusDot.Refresh();
        statusText.Refresh();
    }

    public void SetProgress(double pct)
    {
        if (IsDisposed) return;
        pct = Math.Max(0, Math.Min(100, pct));
        lastPct = pct;
        progFill.Width = (int)(progTrack.Width * pct / 100.0);
        progFill.Refresh();
    }

    // Sayı kutusu (sınırlandırılmış), segment (1'den başlayan sıra) ya da açma/kapama (1/0)
    public int GetInt(string name)
    {
        TextBox tb;
        if (texts.TryGetValue(name, out tb) && limits.ContainsKey(name))
        {
            int[] lim = limits[name];
            int v;
            if (!int.TryParse(tb.Text.Trim(), out v)) v = lim[0];
            v = Math.Max(lim[0], Math.Min(lim[1], v));
            tb.Text = v.ToString();
            return v;
        }
        int s;
        if (states.TryGetValue(name, out s)) return s;
        return 0;
    }

    public string GetText(string name)
    {
        TextBox tb;
        return texts.TryGetValue(name, out tb) ? tb.Text : string.Empty;
    }

    public bool Alive() { return !IsDisposed; }

    // MAXScript'in metnini değiştirebildiği etiketler (ör. Make Instances kaynağı)
    readonly Dictionary<string, Label> namedLabels = new Dictionary<string, Label>();

    public void SetLabelText(string key, string text)
    {
        Label l;
        if (namedLabels.TryGetValue(key, out l)) l.Text = text;
    }

    // MAXScript köprüsü bulundu mu (statik metot yerine örnek üzerinden çağrılabilsin diye)
    public bool BridgeOK() { return HasBridge(); }

    // ================= Online güncelleme =================
    // GitHub'daki version.json okunur; daha yeni build varsa kullanıcıya sorulur, dosyalar indirilip yerine konur.
    string updBase, updDir;
    int updBuild;
    bool updBusy;
    public static bool TestAutoYes;   // yalnızca test: onay pencerelerini atla

    public void ConfigureUpdates(string baseUrl, string installDir, int currentBuild)
    {
        updBase = baseUrl;
        updDir = installDir;
        updBuild = currentBuild;
    }

    static string Fetch(string url)
    {
        ServicePointManager.SecurityProtocol |= (SecurityProtocolType)3072;   // TLS 1.2
        using (WebClient wc = new WebClient())
        {
            wc.Headers[HttpRequestHeader.CacheControl] = "no-cache";
            wc.Encoding = System.Text.Encoding.UTF8;
            return wc.DownloadString(url + "?t=" + DateTime.UtcNow.Ticks);
        }
    }

    static byte[] FetchBytes(string url)
    {
        ServicePointManager.SecurityProtocol |= (SecurityProtocolType)3072;
        using (WebClient wc = new WebClient())
        {
            wc.Headers[HttpRequestHeader.CacheControl] = "no-cache";
            return wc.DownloadData(url + "?t=" + DateTime.UtcNow.Ticks);
        }
    }

    // silent: açılıştaki otomatik kontrol (güncelse ya da internet yoksa sessiz kalır)
    public void CheckForUpdates(bool silent)
    {
        if (string.IsNullOrEmpty(updBase) || updBusy) return;
        updBusy = true;
        if (!silent) SetStatus("Checking for updates...", 4);
        System.Threading.Thread th = new System.Threading.Thread(delegate ()
        {
            string json = null, err = null;
            try { json = Fetch(updBase + "version.json"); }
            catch (Exception ex) { err = ex.Message; }
            RunOnUI(delegate { OnCheckDone(json, err, silent); });
        });
        th.IsBackground = true;
        th.Start();
    }

    void RunOnUI(System.Windows.Forms.MethodInvoker m)
    {
        try { if (IsHandleCreated && !IsDisposed) BeginInvoke(m); } catch { }
    }

    void OnCheckDone(string json, string err, bool silent)
    {
        updBusy = false;
        if (IsDisposed) return;
        if (json == null)
        {
            if (!silent) SetStatus("Update check failed: " + err, 2);
            return;
        }
        Match mb = Regex.Match(json, "\"build\"\\s*:\\s*(\\d+)");
        Match mv = Regex.Match(json, "\"version\"\\s*:\\s*\"([^\"]*)\"");
        Match mn = Regex.Match(json, "\"notes\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"");
        Match mf = Regex.Match(json, "\"files\"\\s*:\\s*\\[(.*?)\\]", RegexOptions.Singleline);
        if (!mb.Success || !mf.Success)
        {
            if (!silent) SetStatus("Update check failed: invalid version.json", 2);
            return;
        }
        int build = int.Parse(mb.Groups[1].Value);
        string ver = mv.Success ? mv.Groups[1].Value : build.ToString();
        string notes = mn.Success ? Regex.Unescape(mn.Groups[1].Value) : string.Empty;
        if (build <= updBuild)
        {
            if (!silent) SetStatus("MaxTools is up to date (v" + ver + ", build " + build + ").", 1);
            return;
        }
        List<string> files = new List<string>();
        foreach (Match m in Regex.Matches(mf.Groups[1].Value, "\"([^\"]+)\""))
        {
            string f = m.Groups[1].Value.Replace('/', '\\');
            if (f.Contains("..") || Path.IsPathRooted(f)) continue;   // güvenlik: yalnızca kurulum klasörünün içine
            files.Add(f);
        }
        DialogResult dr = TestAutoYes ? DialogResult.Yes : MessageBox.Show(this,
            "MaxTools v" + ver + " (build " + build + ") is available.\n\n" +
            (notes.Length > 0 ? notes + "\n\n" : string.Empty) + "Update now?",
            "MaxTools Update", MessageBoxButtons.YesNo, MessageBoxIcon.Information);
        if (dr == DialogResult.Yes) StartUpdate(files, ver, build);
        else SetStatus("Update v" + ver + " available (use the update button to install).", 0);
    }

    void StartUpdate(List<string> files, string ver, int build)
    {
        updBusy = true;
        SetStatus("Downloading MaxTools v" + ver + "...", 4);
        string stage = Path.Combine(updDir, "_update");
        System.Threading.Thread th = new System.Threading.Thread(delegate ()
        {
            string err = null;
            try
            {
                if (Directory.Exists(stage)) Directory.Delete(stage, true);
                foreach (string f in files)
                {
                    byte[] data = FetchBytes(updBase + f.Replace('\\', '/'));
                    if (data == null || data.Length == 0) throw new Exception("empty file: " + f);
                    string dst = Path.Combine(stage, f);
                    Directory.CreateDirectory(Path.GetDirectoryName(dst));
                    File.WriteAllBytes(dst, data);
                }
            }
            catch (Exception ex) { err = ex.Message; }
            RunOnUI(delegate { ApplyUpdate(files, stage, ver, build, err); });
        });
        th.IsBackground = true;
        th.Start();
    }

    // İndirilen dosyaları yedek alarak yerine koyar; hata olursa yedeği geri yükler
    void ApplyUpdate(List<string> files, string stage, string ver, int build, string err)
    {
        updBusy = false;
        if (err != null)
        {
            SetStatus("Update failed (download): " + err, 3);
            return;
        }
        string backup = Path.Combine(updDir, "_update_backup");
        List<string> done = new List<string>();
        try
        {
            if (Directory.Exists(backup)) Directory.Delete(backup, true);
            foreach (string f in files)
            {
                string cur = Path.Combine(updDir, f);
                string bak = Path.Combine(backup, f);
                if (File.Exists(cur))
                {
                    Directory.CreateDirectory(Path.GetDirectoryName(bak));
                    File.Copy(cur, bak, true);
                }
                Directory.CreateDirectory(Path.GetDirectoryName(cur));
                File.Copy(Path.Combine(stage, f), cur, true);
                done.Add(f);
            }
            try { Directory.Delete(stage, true); } catch { }
        }
        catch (Exception ex)
        {
            // Geri al
            foreach (string f in done)
            {
                string bak = Path.Combine(backup, f);
                try { if (File.Exists(bak)) File.Copy(bak, Path.Combine(updDir, f), true); } catch { }
            }
            SetStatus("Update failed (install): " + ex.Message + " - previous version restored.", 3);
            return;
        }
        updBuild = build;
        SetStatus("Updated to v" + ver + " (build " + build + ").", 1);
        if (!TestAutoYes)
            MessageBox.Show(this, "MaxTools was updated to v" + ver + " (build " + build + ").\nThe panel will now reopen.",
                "MaxTools Update", MessageBoxButtons.OK, MessageBoxIcon.Information);
        RunOnUI(delegate { Exec("MT_ReloadAfterUpdate()"); });
    }

    // ================= Sayfalar =================
    // Odak değişince (ör. panel viewport'tan geri dönünce son metin kutusuna odak verilince) WinForms sayfayı
    // o kontrole kaydırıyordu; tıklanan buton imlecin altından kayıp çalışmıyordu. Otomatik kaydırma kapalı.
    class NoJumpPanel : Panel
    {
        protected override Point ScrollToControl(Control activeControl) { return DisplayRectangle.Location; }
    }

    Panel NewPage(int idx)
    {
        Panel pg = new NoJumpPanel();
        pg.SetBounds(0, 0, 668, 500);
        pg.BackColor = cBg;
        content.Controls.Add(pg);
        pg.Dock = DockStyle.Fill;
        pg.AutoScroll = true;
        pg.AutoScrollMargin = new Size(0, 16);
        pg.Visible = false;
        pages[idx - 1] = pg;
        buildingPage = idx;
        return pg;
    }

    // ================= Duyarlı yerleşim =================
    // Dar pencerede sol menü ikonlara küçülür; kartlar sığdığı kadar sütuna dizilir (1 sütun = alt alta).
    void Relayout()
    {
        if (root == null || side == null) return;
        int W = root.ClientSize.Width, H = root.ClientSize.Height;
        if (W <= 0 || H <= 0) return;
        SuspendLayout();

        compact = W < 640;
        int sideW = compact ? 60 : 190;
        side.SetBounds(0, 0, sideW, H);
        logo.Left = compact ? 13 : 20;
        lblApp.Visible = lblVer.Visible = lblMenu.Visible = lblFooter.Visible = !compact;
        lblFooter.Top = H - 38;
        for (int i = 0; i < PageCount; i++)
        {
            int nw = compact ? 36 : 166;
            if (navs[i].Width != nw)
            {
                navs[i].Width = nw;
                Round(navs[i], 9);
            }
            navIco[i].Left = compact ? 2 : 8;
            navTxt[i].Visible = !compact;
        }
        LayoutNav();

        int mainW = W - sideW;
        hdr.SetBounds(sideW, 0, mainW, 64);
        closeBtn.Left = mainW - 48;
        updBtn.Left = mainW - 86;
        title.Width = subtitle.Width = Math.Max(100, mainW - 120);

        sb.SetBounds(sideW, H - 34, mainW, 34);
        progTrack.Width = mainW;
        progFill.Width = (int)(mainW * lastPct / 100.0);
        statusText.Width = Math.Max(100, mainW - 50);

        content.SetBounds(sideW, 64, mainW, H - 98);
        for (int p = 0; p < PageCount; p++) LayoutCards(p);
        ResumeLayout();
    }

    void LayoutCards(int p)
    {
        Panel pg = pages[p];
        List<Control> items = pageCards[p];
        if (pg == null || items.Count == 0) return;

        // Önce kaydırma çubuğu yokmuş gibi yerleştir; içerik taşıyorsa çubuk payını düşüp tekrar yerleştir
        int full = content.ClientSize.Width;
        int needH = PlaceCards(pg, items, full, true);
        if (needH > content.ClientSize.Height)
            PlaceCards(pg, items, full - SystemInformation.VerticalScrollBarWidth, false);
        else
            PlaceCards(pg, items, full, false);
    }

    // Bölüm bloğu: başlık (yoksa null) + altındaki kartlar
    class CardBlock
    {
        public Control Header;
        public List<Control> Cards = new List<Control>();
        public int Span;
    }

    // Kartları (ve varsa bölüm başlıklarını) verilen genişliğe yerleştirir; dryRun ise sadece gereken yüksekliği hesaplar.
    // Her bölüm (başlık + kartları) bir bloktur; bloklar sığdığı kadar yan yana satırlara dizilir, başlık yalnızca
    // kendi bloğunun genişliğindedir. Bölümsüz sayfa tek bir blok gibi davranır (eski düzen).
    int PlaceCards(Panel pg, List<Control> items, int avail, bool dryRun)
    {
        List<CardBlock> blocks = new List<CardBlock>();
        CardBlock cur = new CardBlock();
        int totalCards = 0;
        foreach (Control it in items)
        {
            if (IsSection(it))
            {
                if (cur.Header != null || cur.Cards.Count > 0) blocks.Add(cur);
                cur = new CardBlock();
                cur.Header = it;
            }
            else { cur.Cards.Add(it); totalCards++; }
        }
        if (cur.Header != null || cur.Cards.Count > 0) blocks.Add(cur);

        int fit = Math.Max(1, (avail - 2 * CardMargin + CardGap) / (CardW + CardGap));
        int cols = Math.Max(1, Math.Min(fit, Math.Max(1, totalCards)));

        // Satırlara dağıt: blok genişliği = kart sayısı (sütun sayısını aşamaz)
        List<List<CardBlock>> rows = new List<List<CardBlock>>();
        int used = cols, usedMax = 1;
        foreach (CardBlock b in blocks)
        {
            b.Span = Math.Max(1, Math.Min(b.Cards.Count, cols));
            if (used + b.Span > cols) { rows.Add(new List<CardBlock>()); used = 0; }
            rows[rows.Count - 1].Add(b);
            used += b.Span;
            usedMax = Math.Max(usedMax, used);
        }
        int totalW = usedMax * CardW + (usedMax - 1) * CardGap;
        int x0 = Math.Max(CardMargin, (avail - totalW) / 2);

        Point scroll = Point.Empty;
        if (!dryRun)
        {
            scroll = pg.AutoScrollPosition;
            pg.AutoScrollPosition = Point.Empty;
        }
        int y = 8;
        foreach (List<CardBlock> row in rows)
        {
            int rowBottom = y, colStart = 0;
            foreach (CardBlock b in row)
            {
                int bx = x0 + colStart * (CardW + CardGap);
                int bw = b.Span * CardW + (b.Span - 1) * CardGap;
                int top = y;
                if (b.Header != null)
                {
                    if (!dryRun) b.Header.SetBounds(bx, top, bw, SectionH);
                    top += SectionH + 4;
                }
                int[] colH = new int[b.Span];
                for (int k = 0; k < b.Span; k++) colH[k] = top;
                foreach (Control c in b.Cards)
                {
                    int col;
                    // 2 sütunlu blokta tasarımdaki sütun tercihi korunur; diğerlerinde en kısa sütun
                    if (b.Span == 2 && c.Tag is int) col = Math.Min(1, Math.Max(0, ((int)c.Tag) - 1));
                    else
                    {
                        col = 0;
                        for (int j = 1; j < b.Span; j++) if (colH[j] < colH[col]) col = j;
                    }
                    if (!dryRun) c.Location = new Point(bx + col * (CardW + CardGap), colH[col]);
                    colH[col] += c.Height + 16;
                }
                foreach (int h in colH) rowBottom = Math.Max(rowBottom, h);
                colStart += b.Span;
            }
            y = rowBottom + 8;
        }
        if (!dryRun) pg.AutoScrollPosition = new Point(-scroll.X, -scroll.Y);
        return y - 8;
    }

    // ----- Bölüm başlıkları -----
    const int SectionH = 30;
    static bool IsSection(Control c) { return c.Tag is string && (string)c.Tag == "section"; }

    // Sayfada bir bölüm başlığı açar; sonraki Card'lar bu bölüme girer
    Panel Section(Panel pg, string titleTxt)
    {
        Panel s = new Panel();
        s.Tag = "section";
        s.BackColor = cBg;
        string txt = titleTxt.ToUpperInvariant();
        Font f = PxFont("Segoe UI", 8f, FontStyle.Bold);
        s.Paint += delegate (object o, PaintEventArgs e)
        {
            // NoPrefix: "&" kısayol işareti sayılıp alt çizgiye dönmesin
            Size ts = TextRenderer.MeasureText(e.Graphics, txt, f, Size.Empty, TextFormatFlags.NoPrefix);
            int ty = (s.Height - ts.Height) / 2 + 2;
            using (SolidBrush ac = new SolidBrush(cAccent))
                e.Graphics.FillRectangle(ac, 2, ty + 3, 6, 6);
            TextRenderer.DrawText(e.Graphics, txt, f, new Point(14, ty - 1), cMuted, TextFormatFlags.NoPrefix);
            using (Pen pen = new Pen(cBorder))
                e.Graphics.DrawLine(pen, 14 + ts.Width + 6, s.Height / 2 + 2, s.Width - 2, s.Height / 2 + 2);
        };
        s.Resize += delegate { s.Invalidate(); };
        pg.Controls.Add(s);
        s.AccessibleName = titleTxt;
        pageCards[buildingPage - 1].Add(s);
        pageSections[buildingPage - 1].Add(s);
        return s;
    }

    // ----- Pivot seçici: 3x3 üstten görünüm (X/Y) + yükseklik (Z) ikonları -----
    readonly List<Panel> pvCells = new List<Panel>();
    readonly List<Panel> pvZCells = new List<Panel>();
    static readonly string[] PvX = { "Left", "Center", "Right" };
    static readonly string[] PvY = { "Back", "Center", "Front" };
    static readonly string[] PvZ = { "Top", "Middle", "Bottom" };

    void PivotPicker(Panel c, int x, int y)
    {
        const int cs = 30, gap = 4;
        states["pvXY"] = 5;   // orta
        states["pvZ"] = 3;    // alt
        // Arka plan: objenin üstten görünüşü gibi ince bir çerçeve
        for (int i = 0; i < 9; i++)
        {
            int idx = i + 1;
            Panel cell = Pnl(c, x + (i % 3) * (cs + gap), y + (i / 3) * (cs + gap), cs, cs, cInput, 6);
            cell.Cursor = Cursors.Hand;
            cell.Paint += delegate (object o, PaintEventArgs e)
            {
                bool on = states["pvXY"] == idx;
                e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
                int r = on ? 6 : 3;
                using (SolidBrush b = new SolidBrush(on ? cAccent : cFaint))
                    e.Graphics.FillEllipse(b, cs / 2 - r, cs / 2 - r, r * 2, r * 2);
                if (on)
                    using (Pen pen = new Pen(cAccentHover, 1.5f))
                        e.Graphics.DrawEllipse(pen, cs / 2 - 10, cs / 2 - 10, 20, 20);
            };
            cell.MouseEnter += delegate { if (states["pvXY"] != idx) cell.BackColor = cBtn; };
            cell.MouseLeave += delegate { cell.BackColor = cInput; };
            cell.Click += delegate { states["pvXY"] = idx; PivotRefresh(); };
            pvCells.Add(cell);
        }
        Muted(c, "Top view", x, y + 3 * (cs + gap), 3 * cs + 2 * gap, 20).TextAlign = ContentAlignment.MiddleCenter;

        // Yükseklik: kutu ikonu, seçili yükseklikte vurgulu çizgi
        int zx = x + 3 * (cs + gap) + 14;
        for (int i = 0; i < 3; i++)
        {
            int idx = i + 1;
            Panel cell = Pnl(c, zx, y + i * (cs + gap), cs, cs, cInput, 6);
            cell.Cursor = Cursors.Hand;
            cell.Paint += delegate (object o, PaintEventArgs e)
            {
                bool on = states["pvZ"] == idx;
                e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
                Rectangle box = new Rectangle(9, 6, 12, 18);
                using (Pen pen = new Pen(on ? cText : cFaint, 1f))
                    e.Graphics.DrawRectangle(pen, box);
                int ly = idx == 1 ? box.Top : idx == 2 ? box.Top + box.Height / 2 : box.Bottom;
                using (Pen pen = new Pen(on ? cAccent : cMuted, on ? 3f : 2f))
                    e.Graphics.DrawLine(pen, box.Left - 4, ly, box.Right + 4, ly);
            };
            cell.MouseEnter += delegate { if (states["pvZ"] != idx) cell.BackColor = cBtn; };
            cell.MouseLeave += delegate { cell.BackColor = cInput; };
            cell.Click += delegate { states["pvZ"] = idx; PivotRefresh(); };
            pvZCells.Add(cell);
        }
        Muted(c, "Height", zx - 8, y + 3 * (cs + gap), cs + 16, 20).TextAlign = ContentAlignment.MiddleCenter;

        // Seçimin özeti
        int sx = zx + cs + 16;
        namedLabels["pvSum"] = Lbl(c, "", sx, y, 289 - sx, 3 * cs + 2 * gap, 8.5f, false, cText, ContentAlignment.MiddleLeft, null);
        PivotRefresh();
    }

    void PivotRefresh()
    {
        int xy = states["pvXY"] - 1, z = states["pvZ"] - 1;
        namedLabels["pvSum"].Text = "X:  " + PvX[xy % 3] + "\nY:  " + PvY[xy / 3] + "\nZ:  " + PvZ[z];
        foreach (Panel p in pvCells) p.Invalidate();
        foreach (Panel p in pvZCells) p.Invalidate();
    }

    // ----- Sol menüde bölüm kısayolları -----
    // Aktif sayfanın altında o sayfanın bölümleri listelenir; tıklayınca sayfa o bölüme kayar.
    readonly List<Panel>[] pageSections = MakePanelLists();
    readonly List<Panel>[] navSubs = MakePanelLists();
    readonly Label[] navChev = new Label[PageCount];
    readonly bool[] navOpen = MakeOpenFlags();
    Panel scrollPg;
    int scrollTarget;

    static bool[] MakeOpenFlags()
    {
        bool[] a = new bool[PageCount];
        for (int i = 0; i < PageCount; i++) a[i] = true;
        return a;
    }

    // ================= Kaplama (parke / seramik) sayfası =================
    void TileRow(Panel c, int y, string label, string name, string def, string tip)
    {
        Label l = Muted(c, label, 16, y, 130, 28);
        tips.SetToolTip(l, tip);
        Txt(c, 157, y, 132, name).Text = def;
    }

    void TileNum(Panel c, int y, string label, string name, int val, int mn, int mx, string tip)
    {
        Label l = Muted(c, label, 16, y, 130, 28);
        tips.SetToolTip(l, tip);
        Num(c, 157, y, name, val, mn, mx, 132);
    }

    void BuildTilesPage()
    {
        Panel pg = NewPage(6);

        Section(pg, "Pattern");
        Panel c = Card(pg, 1, "Pattern", "Board / tile layout", 360);
        Segment(c, 16, 62, 273, "tlPat", new string[] { "Grid", "Brick", "Planks", "Herring", "Basket" }, 3);
        TileRow(c, 100, "Length", "tlLen", "120cm", "Board / tile length (examples: 120cm, 60cm, 1.2m).");
        TileRow(c, 136, "Width", "tlWid", "20cm", "Board / tile width.");
        TileNum(c, 172, "Scale %", "tlScale", 100, 1, 1000,
            "Scales Length and Width together (proportions stay). Grout, bevel and height are not scaled.");
        TileNum(c, 208, "Row offset %", "tlBrick", 25, 0, 100,
            "How far each row is shifted from the previous one (Brick: fixed, 50 = half a tile; Planks: smallest shift).");
        TileNum(c, 244, "Row offset max %", "tlBrickMax", 25, 0, 100,
            "Planks: largest row shift. Each row shifts by a random amount between the two values.");
        TileNum(c, 280, "Min length %", "tlMinLen", 100, 5, 100, "Planks: shortest board as % of Length (100 = all boards equal).");
        TileNum(c, 316, "Min width %", "tlMinW", 100, 5, 100, "Planks: narrowest row as % of Width (100 = all rows equal).");

        c = Card(pg, 2, "Joint & Profile", "Grout gap, edge bevel and thickness", 178);
        TileRow(c, 62, "Grout", "tlGrout", "0.3cm", "Gap between tiles. The source surface shows through as grout.");
        TileRow(c, 98, "Bevel", "tlBevel", "0.1cm", "Chamfer on the tile edges (cut edges stay straight).");
        TileRow(c, 134, "Height", "tlHeight", "1cm", "Tile / board thickness.");

        c = Card(pg, 2, "Variation", "Random differences per tile", 178);
        TileNum(c, 62, "Height variation %", "tlHVar", 0, 0, 100, "Random thickness difference per tile.");
        TileRow(c, 98, "Rotation jitter °", "tlRotJit", "0", "Random small turn per tile (e.g. 0.5).");
        TileRow(c, 134, "Tilt °", "tlTilt", "0", "Random slope along each tile; the base stays on the surface (e.g. 0.3).");

        Section(pg, "Placement & Output");
        c = Card(pg, 1, "Placement", "Rotate and shift the pattern", 214);
        TileNum(c, 62, "Rotation °", "tlRot", 0, 0, 359, "Pattern angle. Herringbone usually looks right at 45.");
        TileRow(c, 98, "Offset U", "tlOffU", "0", "Shift the pattern sideways.");
        TileRow(c, 134, "Offset V", "tlOffV", "0", "Shift the pattern up / forward.");
        Toggle(c, 16, 170, 273, "tlFlip", "Flip side (tiles on the other side)", false);

        c = Card(pg, 2, "Generate", "Select objects, or polygons in Polygon mode", 458);
        TileNum(c, 62, "Material IDs", "tlIDs", 4, 1, 50, "Random material ID per tile (1 to this number).");
        TileNum(c, 98, "Seed", "tlSeed", 1, 1, 9999, "Change for a different random layout.");
        Label ul = Muted(c, "UV", 16, 134, 100, 30);
        tips.SetToolTip(ul, "Fit per tile: every board / tile gets the whole texture (UV 0..1), for one-board textures\n" +
            "and MultiTexture. Real size: one texture repeat = tile length (continuous textures).");
        Segment(c, 116, 134, 173, "tlUV", new string[] { "Fit per tile", "Real size" }, 1);
        Toggle(c, 16, 172, 273, "tlRandUV", "Random UV offset (Real size)", true);
        Toggle(c, 16, 200, 273, "tlUVFlip", "Random UV flip per tile", true);
        Toggle(c, 16, 228, 273, "tlPoly", "Convert to Editable Poly", true);
        Toggle(c, 16, 256, 273, "tlHide", "Hide source surface", false);
        LiveToggle(c, 284, "tlLive", "Updates the selected tiles (or surface) as you change settings.");
        Label ld = Btn(c, "Load from Selected", 16, 322, 132, 32, "tlLoad", false);
        tips.SetToolTip(ld, "Puts the settings of the selected tiles back into the panel (nothing is rebuilt).\n" +
            "Change them afterwards to update only those tiles.");
        Label rd = Btn(c, "Reset to Defaults", 157, 322, 132, 32, null, false);
        rd.Click += delegate { TilesDefaults(); SetStatus("Tiles  ·  Settings reset to defaults.", 1); };
        tips.SetToolTip(rd, "All Tiles settings go back to their default values.");
        Label rl = Btn(c, "Release Selected", 16, 360, 273, 32, "tlRelease", false);
        tips.SetToolTip(rl, "Unlinks the selected tiles from MaxTools: they become normal objects and are never\n" +
            "updated or replaced again. Tip: select polygons (Polygon mode) to tile only those walls.");
        Btn(c, "Generate Tiles", 16, 402, 273, 40, "tlGen", true);
        TilesDefaults();
    }

    // Live update anahtarı (vurgulu yazı); açıkken kartın ayarları değiştikçe sonuç yeniden üretilir
    void LiveToggle(Panel c, int y, string name, string tip)
    {
        // Hızlı üreticilerde (Tiles, Cables) varsayılan açık; LOD / Collision ağır, UVW seçime dokunur: kapalı.
        // Spline Array kapalı: sonuç elle düzenlenip bitirilen bir obje olabiliyor (kullanıcı kararı)
        bool on = name == "tlLive" || name == "cblLive";
        Toggle(c, 16, y, 273, name, "Live update", on);
        Label hint = Lbl(c, "auto", 240, y + 4, 49, 18, 7.5f, true, cAccent, ContentAlignment.MiddleRight, null);
        tips.SetToolTip(hint, tip);
        foreach (Control ch in c.Controls)
            if (ch is Label && ((Label)ch).Text == "Live update" && ch.Top == y) tips.SetToolTip(ch, tip);
    }

    // Tiles varsayılanları (tek kaynak: sayfa kurulurken ve Reset to Defaults'ta kullanılır)
    static readonly string[][] TileDefaults = new string[][]
    {
        new string[] { "tlPat", "3" }, new string[] { "tlLen", "120.0cm" }, new string[] { "tlWid", "20.0cm" }, new string[] { "tlScale", "100" },
        new string[] { "tlBrick", "25" }, new string[] { "tlBrickMax", "25" }, new string[] { "tlMinLen", "100" }, new string[] { "tlMinW", "100" },
        new string[] { "tlGrout", "0.3cm" }, new string[] { "tlBevel", "0.1cm" }, new string[] { "tlHeight", "1.0cm" },
        new string[] { "tlHVar", "0" }, new string[] { "tlRotJit", "0" }, new string[] { "tlTilt", "0" },
        new string[] { "tlRot", "0" }, new string[] { "tlOffU", "0.0cm" }, new string[] { "tlOffV", "0.0cm" },
        new string[] { "tlFlip", "0" }, new string[] { "tlIDs", "4" }, new string[] { "tlSeed", "1" }, new string[] { "tlUV", "1" },
        new string[] { "tlRandUV", "1" }, new string[] { "tlUVFlip", "1" }, new string[] { "tlPoly", "1" }, new string[] { "tlHide", "0" }
    };

    void TilesDefaults()
    {
        foreach (string[] d in TileDefaults) SetPanelValue(d[0], d[1]);
    }

    // Metin kutusu / segment / anahtar değerini değiştirir (ValueChanged çağrılmaz: Live tetiklenmez)
    bool SetPanelValue(string name, string val)
    {
        TextBox tb;
        int v;
        if (texts.TryGetValue(name, out tb)) { tb.Text = val; return true; }
        if (segLabels.ContainsKey(name) && int.TryParse(val, out v)) { SegSelect(name, v); return true; }
        if (toggles.ContainsKey(name)) { SetToggle(name, val == "1"); return true; }
        return false;
    }

    // Tiles ayarları "ad:değer|ad:değer" (MAXScript her sonuca MT_TileSet user prop olarak yazar)
    public string TileSettings()
    {
        List<string> parts = new List<string>();
        foreach (string[] d in TileDefaults)
            parts.Add(d[0] + ":" + ValueOf(d[0]).Replace("|", "").Replace(":", ""));
        return string.Join("|", parts.ToArray());
    }

    // Kaydedilmiş ayarları panele yükler; yüklenen değer sayısını döndürür
    public int ApplyTileSettings(string s)
    {
        int n = 0;
        if (string.IsNullOrEmpty(s)) return 0;
        suppressNotify = true;
        foreach (string p in s.Split('|'))
        {
            int i = p.IndexOf(':');
            if (i <= 0) continue;
            string name = p.Substring(0, i), val = p.Substring(i + 1);
            if (!name.StartsWith("tl") || name == "tlLive") continue;
            if (SetPanelValue(name, val)) n++;
        }
        suppressNotify = false;
        liveTimer.Stop();
        return n;
    }

    // ================= MultiTexture (Corona materyal) sayfası =================
    // Kanal başına birden çok görsel: 0 Diffuse, 1 Reflection, 2 Glossiness, 3 Bump. Görseller sürükle-bırak ya da
    // tıklayıp seçilerek eklenir; "Texture Set" alanına bırakılan dosyalar adlarına göre kanallara dağıtılır.
    // MAXScript dosya listesini MtxFiles(kanal) ile ("a|b|c") okur.
    const int MtxPage = 7;
    static readonly string[] MtxChNames = { "Diffuse", "Reflection", "Glossiness", "Bump" };
    static readonly string[] ImgExts = { ".jpg", ".jpeg", ".png", ".tga", ".tif", ".tiff", ".bmp", ".exr", ".hdr", ".psd", ".dds", ".gif" };
    readonly List<string>[] mtxFiles = new List<string>[] { new List<string>(), new List<string>(), new List<string>(), new List<string>() };
    readonly ThumbStrip[] mtxStrips = new ThumbStrip[4];
    readonly Label[] mtxCounts = new Label[4];

    public string MtxFiles(int ch)
    {
        if (ch < 0 || ch > 3) return string.Empty;
        return string.Join("|", mtxFiles[ch].ToArray());
    }

    void BuildMtxPage()
    {
        Panel pg = NewPage(MtxPage);

        Section(pg, "Texture Set & Material");
        Panel c = Card(pg, 1, "Texture Set", "Drop a whole set: files are sorted by name", 214);
        ThumbStrip auto = new ThumbStrip(this, -1);
        auto.SetBounds(16, 62, 273, 96);
        c.Controls.Add(auto);
        tips.SetToolTip(auto, "Drop image files or a folder. Names decide the channel:\n" +
            "diffuse / albedo / basecolor, reflection / specular, gloss / roughness (inverted),\nnormal (or bump / height).");
        Label ca = Btn(c, "Clear All Maps", 16, 166, 273, 32, null, false);
        ca.Click += delegate
        {
            for (int i = 0; i < 4; i++) mtxFiles[i].Clear();
            MtxChanged(-1);
            SetStatus("MultiTexture  ·  All maps cleared.", 1);
        };

        c = Card(pg, 2, "Material", "New CoronaLegacyMtl for the selection", 396);
        Label nl = Muted(c, "Name", 16, 62, 130, 28);
        tips.SetToolTip(nl, "Material name. Empty: taken from the texture file names.");
        Txt(c, 157, 62, 132, "mtxName");
        Muted(c, "Randomize per", 16, 98, 273, 20);
        Segment(c, 16, 120, 273, "mtxMode", new string[] { "Element", "Material ID", "Object" }, 1);
        TileNum(c, 158, "Seed", "mtxSeed", 1, 0, 9999, "Change for a different random layout of the variations.");
        TileRow(c, 194, "UV tiling", "mtxTile", "1.0", "Texture repeat on all maps (1 = once per UV tile).");
        Label rl = Muted(c, "Rotation", 16, 230, 100, 30);
        tips.SetToolTip(rl, "Turns all maps (clockwise). Normal maps are corrected so lighting stays right.");
        Segment(c, 116, 230, 173, "mtxRot", new string[] { "0°", "90°", "180°", "270°" }, 1);
        Toggle(c, 16, 268, 273, "mtxView", "Show maps in viewport", true);
        Label rd = Btn(c, "Reset Settings", 16, 302, 273, 30, null, false);
        rd.Click += delegate { MtxDefaults(); SetStatus("MultiTexture  ·  Settings reset to defaults (maps kept).", 1); };
        Label gb = Btn(c, "Generate Material", 16, 340, 273, 40, "mtxGen", true);
        tips.SetToolTip(gb, "Creates a new material and assigns it to the selected objects.\n" +
            "After that it is a normal material: fine-tune it in the Material Editor.");

        Section(pg, "Channels");
        c = MtxCard(pg, 1, 0, "Base color (sRGB)", 228);
        TileNum(c, 184, "Map amount %", "mtxDAmt", 100, 0, 100, "How much the diffuse map is used (rest: base color).");

        c = MtxCard(pg, 2, 1, "Reflection level map (linear)", 300);
        TileRow(c, 184, "Level", "mtxRLvl", "1.0", "How much the surface reflects (0..1).");
        TileRow(c, 220, "Fresnel IOR", "mtxIor", "1.52", "Reflection falloff. 1.52 = typical dielectric (wood, plastic, tile).");
        TileNum(c, 256, "Map amount %", "mtxRAmt", 100, 0, 100, "How much the reflection map is used (rest: Level).");

        c = MtxCard(pg, 1, 2, "Glossiness or roughness map (linear)", 328);
        TileRow(c, 184, "Glossiness", "mtxGloss", "0.65", "Sharpness of reflections (0..1).");
        TileNum(c, 220, "Map amount %", "mtxGAmt", 45, 0, 100, "How much the glossiness map is used (rest: Glossiness value).");
        Toggle(c, 16, 256, 273, "mtxGInv", "Roughness map (invert)", false);
        Toggle(c, 16, 284, 273, "mtxGGen", "From diffuse if no map", true);
        MtxGenTip(c, 284, "No glossiness map loaded: a black & white Color Correction of the diffuse is used\n" +
            "(saturation -100, contrast 15). Adjust it in the Material Editor.");

        c = MtxCard(pg, 2, 3, "Normal map or black & white bump", 328);
        Segment(c, 16, 184, 273, "mtxBType", new string[] { "Normal map", "Bump (B&W)" }, 1);
        TileRow(c, 222, "Strength", "mtxBStr", "1.0", "Bump / normal strength (1.0 = as authored).");
        Toggle(c, 16, 258, 273, "mtxBFlip", "Flip green (DirectX normal map)", false);
        Toggle(c, 16, 286, 273, "mtxBGen", "From diffuse if no map", true);
        MtxGenTip(c, 286, "No bump map loaded: the same black & white Color Correction of the diffuse is used as bump.");
        MtxDefaults();
    }

    // "From diffuse" anahtarının etiketine açıklama
    void MtxGenTip(Panel c, int y, string tip)
    {
        foreach (Control ch in c.Controls)
            if (ch is Label && ch.Top == y && ((Label)ch).Text == "From diffuse if no map") tips.SetToolTip(ch, tip);
    }

    // Kanal kartı: başlıkta sayı + Clear, altında küçük resim şeridi (içerik y=184'ten devam eder)
    Panel MtxCard(Panel pg, int col, int ch, string sub, int h)
    {
        Panel c = Card(pg, col, MtxChNames[ch], sub, h);
        mtxCounts[ch] = Lbl(c, "", 150, 12, 90, 24, 8.5f, false, cMuted, ContentAlignment.MiddleRight, null);
        Label clr = Lbl(c, "Clear", 244, 12, 45, 24, 8.5f, true, cAccent, ContentAlignment.MiddleRight, null);
        clr.Cursor = Cursors.Hand;
        clr.Click += delegate { if (mtxFiles[ch].Count == 0) return; mtxFiles[ch].Clear(); MtxChanged(ch); };
        ThumbStrip st = new ThumbStrip(this, ch);
        st.SetBounds(16, 62, 273, 113);
        c.Controls.Add(st);
        tips.SetToolTip(st, "Drop images here or click to browse. Several images = random variations.\nRight-click or × removes an image.");
        mtxStrips[ch] = st;
        return c;
    }

    static readonly string[][] MtxDefaultVals = new string[][]
    {
        new string[] { "mtxMode", "1" }, new string[] { "mtxRot", "1" }, new string[] { "mtxSeed", "1" }, new string[] { "mtxTile", "1.0" }, new string[] { "mtxView", "1" },
        new string[] { "mtxDAmt", "100" }, new string[] { "mtxRLvl", "1.0" }, new string[] { "mtxIor", "1.52" }, new string[] { "mtxRAmt", "100" },
        new string[] { "mtxGloss", "0.65" }, new string[] { "mtxGAmt", "45" }, new string[] { "mtxGInv", "0" }, new string[] { "mtxGGen", "1" },
        new string[] { "mtxBType", "1" }, new string[] { "mtxBStr", "1.0" }, new string[] { "mtxBFlip", "0" }, new string[] { "mtxBGen", "1" }
    };

    void MtxDefaults()
    {
        foreach (string[] d in MtxDefaultVals)
        {
            TextBox tb;
            int v;
            if (texts.TryGetValue(d[0], out tb)) tb.Text = d[1];
            else if (segLabels.ContainsKey(d[0]) && int.TryParse(d[1], out v)) SegSelect(d[0], v);
            else if (toggles.ContainsKey(d[0])) SetToggle(d[0], d[1] == "1");
        }
    }

    // Kanal listesi değişti (ch = -1: hepsi): sayılar, şeritler, küçük resimler
    void MtxChanged(int ch)
    {
        for (int i = 0; i < 4; i++)
        {
            if (ch >= 0 && i != ch) continue;
            int n = mtxFiles[i].Count;
            if (mtxCounts[i] != null) mtxCounts[i].Text = n == 0 ? "" : n == 1 ? "1 map" : n + " variations";
            foreach (string f in mtxFiles[i]) ThumbRequest(f);
            if (mtxStrips[i] != null) mtxStrips[i].Invalidate();
        }
    }

    static bool IsImage(string f)
    {
        return Array.IndexOf(ImgExts, Path.GetExtension(f).ToLowerInvariant()) >= 0;
    }

    // Bırakılan yollar: resim dosyaları + klasörlerin (üst düzey) içindeki resimler
    static List<string> ExpandPaths(string[] paths)
    {
        List<string> res = new List<string>();
        foreach (string p in paths)
        {
            try
            {
                if (Directory.Exists(p))
                {
                    foreach (string f in Directory.GetFiles(p)) if (IsImage(f)) res.Add(f);
                }
                else if (File.Exists(p) && IsImage(p)) res.Add(p);
            }
            catch { }
        }
        res.Sort(NatCmp);
        return res;
    }

    // Doğal sıralama: "Wood_2" < "Wood_10" (varyasyonlar kanallar arasında aynı sırayla eşleşsin)
    static int NatCmp(string a, string b)
    {
        a = Path.GetFileName(a).ToLowerInvariant();
        b = Path.GetFileName(b).ToLowerInvariant();
        int i = 0, j = 0;
        while (i < a.Length && j < b.Length)
        {
            if (char.IsDigit(a[i]) && char.IsDigit(b[j]))
            {
                int si = i, sj = j;
                while (i < a.Length && char.IsDigit(a[i])) i++;
                while (j < b.Length && char.IsDigit(b[j])) j++;
                string na = a.Substring(si, i - si).TrimStart('0'), nb = b.Substring(sj, j - sj).TrimStart('0');
                if (na.Length != nb.Length) return na.Length - nb.Length;
                int c = string.CompareOrdinal(na, nb);
                if (c != 0) return c;
            }
            else
            {
                if (a[i] != b[j]) return a[i] - b[j];
                i++; j++;
            }
        }
        return (a.Length - i) - (b.Length - j);
    }

    void MtxAdd(int ch, string[] paths)
    {
        List<string> files = ExpandPaths(paths);
        if (files.Count == 0) { SetStatus("MultiTexture  ·  No supported image files.", 2); return; }
        if (ch < 0) { MtxAutoSort(files); return; }
        int added = 0;
        foreach (string f in files)
        {
            bool dup = false;
            foreach (string e in mtxFiles[ch]) if (string.Equals(e, f, StringComparison.OrdinalIgnoreCase)) dup = true;
            if (dup) continue;
            mtxFiles[ch].Add(f);
            added++;
        }
        MtxChanged(ch);
        SetStatus("MultiTexture  ·  " + MtxChNames[ch] + ": " + added + " map(s) added.", 1);
    }

    void MtxBrowse(int ch)
    {
        using (OpenFileDialog d = new OpenFileDialog())
        {
            d.Multiselect = true;
            d.Title = ch < 0 ? "Select a texture set" : "Select " + MtxChNames[ch] + " maps";
            d.Filter = "Images|*.jpg;*.jpeg;*.png;*.tga;*.tif;*.tiff;*.bmp;*.exr;*.hdr;*.psd;*.dds;*.gif|All files|*.*";
            if (d.ShowDialog(this) == DialogResult.OK) MtxAdd(ch, d.FileNames);
        }
    }

    void MtxRemove(int ch, int idx)
    {
        if (idx < 0 || idx >= mtxFiles[ch].Count) return;
        mtxFiles[ch].RemoveAt(idx);
        MtxChanged(ch);
    }

    // Dosya adı sözcükleri (ayraç ve küçük->büyük harf geçişlerinden bölünür, küçük harf)
    static List<string> NameTokens(string file)
    {
        string n = Path.GetFileNameWithoutExtension(file);
        List<string> res = new List<string>();
        System.Text.StringBuilder cur = new System.Text.StringBuilder();
        for (int i = 0; i < n.Length; i++)
        {
            char ch = n[i];
            bool split = !char.IsLetterOrDigit(ch);
            bool camel = i > 0 && char.IsUpper(ch) && char.IsLower(n[i - 1]);
            if ((split || camel) && cur.Length > 0) { res.Add(cur.ToString().ToLowerInvariant()); cur.Length = 0; }
            if (!split) cur.Append(ch);
        }
        if (cur.Length > 0) res.Add(cur.ToString().ToLowerInvariant());
        return res;
    }

    static bool AnyToken(List<string> t, params string[] keys)
    {
        foreach (string k in keys) if (t.Contains(k)) return true;
        return false;
    }

    // 0 diffuse, 1 reflection, 2 gloss, 3 roughness, 4 normal, 5 bump/height, -1 kullanılmayan (AO, opacity...), 6 bilinmeyen
    static int ClassifyMap(string file)
    {
        List<string> t = NameTokens(file);
        string joined = string.Join("", t.ToArray());
        if (AnyToken(t, "normal", "nrm", "nor", "nml", "norm", "normals") || joined.Contains("normalgl") || joined.Contains("normaldx")) return 4;
        if (AnyToken(t, "ao", "occlusion", "opacity", "alpha", "mask", "metal", "metallic", "metalness",
                "emissive", "emission", "cavity", "preview", "thumb", "sss", "translucency", "id") || joined.Contains("ambientocclusion")) return -1;
        if (AnyToken(t, "rough", "roughness", "rgh") || joined.Contains("roughness")) return 3;
        if (AnyToken(t, "gloss", "glossiness", "gls", "glos") || joined.Contains("gloss")) return 2;
        if (AnyToken(t, "refl", "reflection", "spec", "specular", "spc") || joined.Contains("specular") || joined.Contains("reflection")) return 1;
        if (AnyToken(t, "bump", "height", "hgt", "disp", "displacement", "displace") || joined.Contains("height") || joined.Contains("bump")) return 5;
        if (AnyToken(t, "diff", "diffuse", "albedo", "basecolor", "color", "colour", "col", "dif", "alb") ||
            joined.Contains("diffuse") || joined.Contains("albedo") || joined.Contains("basecolor")) return 0;
        return 6;
    }

    // Texture Set: dosyaları adına göre kanallara dağıtır; dosya alan kanalların eski listesi değiştirilir
    void MtxAutoSort(List<string> files)
    {
        List<string>[] cls = new List<string>[7];
        for (int i = 0; i < 7; i++) cls[i] = new List<string>();
        int skipped = 0;
        foreach (string f in files)
        {
            int k = ClassifyMap(f);
            if (k < 0) skipped++; else cls[k].Add(f);
        }
        // Tanınmayanlar: başka diffuse yoksa diffuse sayılır
        if (cls[0].Count == 0) cls[0].AddRange(cls[6]); else skipped += cls[6].Count;
        List<string> gl = cls[2].Count > 0 ? cls[2] : cls[3];
        bool rough = cls[2].Count == 0 && cls[3].Count > 0;
        if (cls[2].Count > 0) skipped += cls[3].Count;
        List<string> bm = cls[4].Count > 0 ? cls[4] : cls[5];
        bool normal = cls[4].Count > 0;
        if (normal) skipped += cls[5].Count;
        List<string>[] put = new List<string>[] { cls[0], cls[1], gl, bm };
        int total = 0;
        for (int i = 0; i < 4; i++)
        {
            if (put[i].Count == 0) continue;
            mtxFiles[i].Clear();
            mtxFiles[i].AddRange(put[i]);
            total += put[i].Count;
        }
        if (total == 0) { SetStatus("MultiTexture  ·  No usable maps found (" + skipped + " skipped).", 2); return; }
        suppressNotify = true;
        if (gl.Count > 0) SetToggle("mtxGInv", rough);
        if (bm.Count > 0)
        {
            SegSelect("mtxBType", normal ? 1 : 2);
            if (normal)
            {
                bool dx = false;
                foreach (string f in bm)
                {
                    List<string> t = NameTokens(f);
                    if (AnyToken(t, "dx", "directx") || string.Join("", t.ToArray()).Contains("normaldx")) dx = true;
                }
                SetToggle("mtxBFlip", dx);
            }
        }
        suppressNotify = false;
        MtxChanged(-1);
        string msg = "Texture set  ·  Diffuse " + put[0].Count + ", Reflection " + put[1].Count + ", Glossiness " + gl.Count +
            (rough ? " (roughness, inverted)" : "") + ", " + (normal ? "Normal " : "Bump ") + bm.Count;
        if (skipped > 0) msg += "  ·  " + skipped + " file(s) not used";
        SetStatus(msg + ".", 1);
    }

    // ----- Küçük resimler: tek arka plan iş parçacığı sırayla yükler (8K dokular arayüzü dondurmasın) -----
    readonly Dictionary<string, Image> thumbCache = new Dictionary<string, Image>(StringComparer.OrdinalIgnoreCase);
    readonly List<string> thumbQueue = new List<string>();
    readonly object thumbLock = new object();
    bool thumbBusy;
    const int ThumbPx = 92;

    void ThumbRequest(string f)
    {
        if (thumbCache.ContainsKey(f)) return;
        lock (thumbLock)
        {
            foreach (string q in thumbQueue) if (string.Equals(q, f, StringComparison.OrdinalIgnoreCase)) return;
            thumbQueue.Add(f);
            if (thumbBusy) return;
            thumbBusy = true;
        }
        System.Threading.Thread th = new System.Threading.Thread(ThumbWorker);
        th.IsBackground = true;
        th.Start();
    }

    void ThumbWorker()
    {
        while (true)
        {
            string f;
            lock (thumbLock)
            {
                if (thumbQueue.Count == 0) { thumbBusy = false; return; }
                f = thumbQueue[0];
                thumbQueue.RemoveAt(0);
            }
            Image img = null;
            try { img = LoadThumb(f, ThumbPx); } catch { img = null; }
            string key = f;
            Image res = img;
            RunOnUI(delegate
            {
                thumbCache[key] = res;   // null: önizlenemeyen biçim (yer tutucu çizilir)
                foreach (ThumbStrip s in mtxStrips) if (s != null) s.Invalidate();
            });
        }
    }

    static Image LoadThumb(string f, int px)
    {
        string ext = Path.GetExtension(f).ToLowerInvariant();
        if (ext == ".tga") return ReadTgaThumb(f, px);
        if (ext != ".jpg" && ext != ".jpeg" && ext != ".png" && ext != ".bmp" && ext != ".gif" && ext != ".tif" && ext != ".tiff") return null;
        using (FileStream fs = new FileStream(f, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
        using (Image src = Image.FromStream(fs, false, false))
            return CoverThumb(src, px);
    }

    // Kare küçük resim: ortadan kırpılarak doldurulur
    static Bitmap CoverThumb(Image src, int px)
    {
        Bitmap t = new Bitmap(px, px);
        using (Graphics g = Graphics.FromImage(t))
        {
            g.InterpolationMode = InterpolationMode.HighQualityBilinear;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            int s = Math.Min(src.Width, src.Height);
            Rectangle sr = new Rectangle((src.Width - s) / 2, (src.Height - s) / 2, s, s);
            g.DrawImage(src, new Rectangle(0, 0, px, px), sr, GraphicsUnit.Pixel);
        }
        return t;
    }

    // Basit TGA okuyucu (GDI desteklemiyor): 8/24/32 bit, sıkıştırmasız ya da RLE; yalnızca örneklenen pikseller saklanır
    static Image ReadTgaThumb(string f, int px)
    {
        using (FileStream raw = new FileStream(f, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
        using (BufferedStream fs = new BufferedStream(raw, 1 << 16))
        {
            byte[] h = new byte[18];
            if (fs.Read(h, 0, 18) != 18) return null;
            int idLen = h[0], cmType = h[1], type = h[2];
            int cmLen = h[5] | (h[6] << 8), cmBits = h[7];
            int w = h[12] | (h[13] << 8), hh = h[14] | (h[15] << 8), bpp = h[16];
            bool top = (h[17] & 0x20) != 0;
            bool rle = type == 10 || type == 11;
            bool gray = type == 3 || type == 11;
            if (cmType != 0 || w <= 0 || hh <= 0 || !(type == 2 || type == 3 || type == 10 || type == 11)) return null;
            int bytes = bpp / 8;
            if (!(bytes == 1 || bytes == 3 || bytes == 4)) return null;
            int skip = idLen + cmLen * ((cmBits + 7) / 8);
            for (int i = 0; i < skip; i++) if (fs.ReadByte() < 0) return null;
            int step = Math.Max(1, Math.Max(w, hh) / 256);
            int sw = (w + step - 1) / step, sh = (hh + step - 1) / step;
            Bitmap small = new Bitmap(sw, sh);
            byte[] pix = new byte[4];
            long total = (long)w * hh, p = 0;
            int run = 0;
            bool rawPacket = false;
            while (p < total)
            {
                if (rle && run == 0)
                {
                    int hd = fs.ReadByte();
                    if (hd < 0) break;
                    run = (hd & 0x7F) + 1;
                    rawPacket = (hd & 0x80) == 0;
                    if (!rawPacket && fs.Read(pix, 0, bytes) != bytes) break;
                }
                if ((!rle || rawPacket) && fs.Read(pix, 0, bytes) != bytes) break;
                int x = (int)(p % w), y = (int)(p / w);
                if (x % step == 0 && y % step == 0)
                {
                    int yy = top ? y / step : (sh - 1 - y / step);
                    Color c = gray ? Color.FromArgb(pix[0], pix[0], pix[0]) : Color.FromArgb(pix[2], pix[1], pix[0]);
                    if (x / step < sw && yy >= 0 && yy < sh) small.SetPixel(x / step, yy, c);
                }
                p++;
                if (rle) run--;
            }
            Bitmap t = CoverThumb(small, px);
            small.Dispose();
            return t;
        }
    }

    // Küçük resim şeridi (ch = -1: Texture Set bırakma alanı). Sürükle-bırak, tıklayınca dosya seçme, × / sağ tık siler.
    class ThumbStrip : Panel
    {
        readonly MTForm f;
        readonly int ch;
        int hover = -1;
        bool dragOver;
        const int Cell = 46, Gap = 5, Pad = 8;

        public ThumbStrip(MTForm owner, int channel)
        {
            f = owner;
            ch = channel;
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint |
                     ControlStyles.ResizeRedraw, true);
            BackColor = cCard;
            AllowDrop = true;
            Cursor = Cursors.Hand;
        }

        List<string> Items { get { return ch < 0 ? new List<string>() : f.mtxFiles[ch]; } }
        int Cols { get { return Math.Max(1, (Width - 2 * Pad + Gap) / (Cell + Gap)); } }
        int Cap { get { return Cols * Math.Max(1, (Height - 2 * Pad + Gap) / (Cell + Gap)); } }

        Rectangle CellRect(int i)
        {
            int cols = Cols;
            return new Rectangle(Pad + (i % cols) * (Cell + Gap), Pad + (i / cols) * (Cell + Gap), Cell, Cell);
        }

        static Rectangle XRect(Rectangle r) { return new Rectangle(r.Right - 17, r.Top + 2, 15, 15); }

        int HitCell(Point p)
        {
            int n = Math.Min(Items.Count, Cap);
            for (int i = 0; i < n; i++) if (CellRect(i).Contains(p)) return i;
            return -1;
        }

        static GraphicsPath RoundRect(Rectangle r, int rad)
        {
            GraphicsPath gp = new GraphicsPath();
            int d = rad * 2;
            gp.AddArc(r.X, r.Y, d, d, 180, 90);
            gp.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            gp.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            gp.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            gp.CloseFigure();
            return gp;
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            List<string> list = Items;
            Rectangle box = new Rectangle(0, 0, Width - 1, Height - 1);
            using (GraphicsPath gp = RoundRect(box, 8))
            {
                using (SolidBrush b = new SolidBrush(dragOver ? Color.FromArgb(36, 33, 58) : cInput)) g.FillPath(b, gp);
                if (list.Count == 0 || dragOver)
                    using (Pen pen = new Pen(dragOver ? cAccent : cBorder, dragOver ? 2f : 1f))
                    {
                        pen.DashStyle = DashStyle.Dash;
                        g.DrawPath(pen, gp);
                    }
            }
            if (list.Count == 0)
            {
                using (Font fi = PxFont("Segoe MDL2 Assets", 15f))
                using (Font ft = PxFont("Segoe UI", 8.5f, FontStyle.Bold))
                using (Font fs = PxFont("Segoe UI", 8f))
                {
                    string t1 = ch < 0 ? "Drop a texture set here" : "Drop images here";
                    string t2 = ch < 0 ? "or click to pick files (sorted by name)" : "or click to browse";
                    int cy = Height / 2;
                    TextRenderer.DrawText(g, char.ConvertFromUtf32(0xE898), fi, new Rectangle(0, cy - 36, Width, 24), dragOver ? cAccent : cMuted,
                        TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
                    TextRenderer.DrawText(g, t1, ft, new Rectangle(0, cy - 10, Width, 18), cText, TextFormatFlags.HorizontalCenter | TextFormatFlags.NoPrefix);
                    TextRenderer.DrawText(g, t2, fs, new Rectangle(0, cy + 8, Width, 18), cMuted, TextFormatFlags.HorizontalCenter | TextFormatFlags.NoPrefix);
                }
                return;
            }
            int cap = Cap, n = Math.Min(list.Count, cap);
            bool overflow = list.Count > cap;
            using (Font fb = PxFont("Segoe UI", 7f, FontStyle.Bold))
            {
                for (int i = 0; i < n; i++)
                {
                    Rectangle r = CellRect(i);
                    bool moreCell = overflow && i == cap - 1;
                    Image img;
                    bool has = f.thumbCache.TryGetValue(list[i], out img);
                    using (GraphicsPath cp = RoundRect(r, 5))
                    {
                        if (has && img != null)
                        {
                            g.SetClip(cp);
                            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                            g.DrawImage(img, r);
                            g.ResetClip();
                        }
                        else
                        {
                            using (SolidBrush b = new SolidBrush(cBtn)) g.FillPath(b, cp);
                            string ex = has ? Path.GetExtension(list[i]).TrimStart('.').ToUpperInvariant() : "...";
                            TextRenderer.DrawText(g, ex, fb, r, cMuted, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
                        }
                        if (moreCell)
                        {
                            using (SolidBrush b = new SolidBrush(Color.FromArgb(190, 17, 18, 24))) g.FillPath(b, cp);
                            using (Font fm = PxFont("Segoe UI", 9f, FontStyle.Bold))
                                TextRenderer.DrawText(g, "+" + (list.Count - cap + 1), fm, r, cText,
                                    TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
                            continue;
                        }
                        if (i == hover) using (Pen pen = new Pen(cAccentHover, 2f)) g.DrawPath(pen, cp);
                    }
                    // Varyasyon numarası (kanallar bu sırayla eşleşir)
                    string num = (i + 1).ToString();
                    Rectangle nb = new Rectangle(r.X + 2, r.Bottom - 15, num.Length > 1 ? 18 : 13, 13);
                    using (GraphicsPath bp = RoundRect(nb, 4))
                    using (SolidBrush b = new SolidBrush(Color.FromArgb(200, 17, 18, 24))) g.FillPath(b, bp);
                    TextRenderer.DrawText(g, num, fb, nb, cText, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
                    if (i == hover)
                    {
                        Rectangle xr = XRect(r);
                        using (SolidBrush b = new SolidBrush(cDanger)) g.FillEllipse(b, xr);
                        using (Pen pen = new Pen(Color.White, 1.5f))
                        {
                            g.DrawLine(pen, xr.X + 4.5f, xr.Y + 4.5f, xr.Right - 4.5f, xr.Bottom - 4.5f);
                            g.DrawLine(pen, xr.Right - 4.5f, xr.Y + 4.5f, xr.X + 4.5f, xr.Bottom - 4.5f);
                        }
                    }
                }
            }
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            base.OnMouseMove(e);
            int h = HitCell(e.Location);
            if (h == hover) return;
            hover = h;
            Invalidate();
            List<string> list = Items;
            string tip = h >= 0 && h < list.Count ? (h + 1) + ".  " + Path.GetFileName(list[h]) + "\n" + Path.GetDirectoryName(list[h])
                : (ch < 0 ? "Drop image files or a folder." : "Drop images here or click to browse.");
            f.tips.SetToolTip(this, tip);
        }

        protected override void OnMouseLeave(EventArgs e)
        {
            base.OnMouseLeave(e);
            if (hover != -1) { hover = -1; Invalidate(); }
        }

        protected override void OnMouseClick(MouseEventArgs e)
        {
            base.OnMouseClick(e);
            if (execDepth > 0) return;
            List<string> list = Items;
            int h = HitCell(e.Location);
            bool more = h == Cap - 1 && list.Count > Cap;
            if (h >= 0 && !more)
            {
                if (e.Button == MouseButtons.Right || XRect(CellRect(h)).Contains(e.Location)) { hover = -1; f.MtxRemove(ch, h); }
                return;
            }
            if (e.Button == MouseButtons.Left) f.MtxBrowse(ch);
        }

        protected override void OnDragEnter(DragEventArgs e)
        {
            base.OnDragEnter(e);
            if (e.Data.GetDataPresent(DataFormats.FileDrop)) { e.Effect = DragDropEffects.Copy; dragOver = true; Invalidate(); }
            else e.Effect = DragDropEffects.None;
        }

        protected override void OnDragLeave(EventArgs e)
        {
            base.OnDragLeave(e);
            dragOver = false;
            Invalidate();
        }

        protected override void OnDragDrop(DragEventArgs e)
        {
            base.OnDragDrop(e);
            dragOver = false;
            Invalidate();
            string[] paths = e.Data.GetData(DataFormats.FileDrop) as string[];
            if (paths != null && paths.Length > 0) f.MtxAdd(ch, paths);
        }
    }

    // ================= Macros sayfası =================
    // 3ds Max'in Macro Recorder'ı ile kayıt: Record bölmeye işaret yazıp kaydediciyi açar, Stop işaretten sonrasını okur.
    // Kayıt MAXScript tarafında temizlenir (seçili / yeni objeler göreli hale gelir), burada düzenlenip kaydedilir.
    const int MacroPage = 8;
    TextBox mcCode;
    ListBox mcList;
    Label mcRecBtn, mcStopBtn;
    Panel mcDot;

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [System.Runtime.InteropServices.DllImport("uxtheme.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
    static extern int SetWindowTheme(IntPtr h, string app, string idList);

    delegate bool EnumWinProc(IntPtr h, IntPtr l);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool EnumWindows(EnumWinProc cb, IntPtr l);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool EnumChildWindows(IntPtr parent, EnumWinProc cb, IntPtr l);
    [System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
    static extern int GetClassName(IntPtr h, System.Text.StringBuilder sb, int max);

    // Bu Max sürecinin Scintilla bölmeleri (Listener + Macro Recorder). Yalnızca kendi pencerelerimiz gezilir ve sınıf adı
    // mesajsız okunur: önceki sürüm masaüstündeki TÜM pencerelerin metnini soruyordu; render alan başka bir Max cevap
    // veremeyince bu Max kilitlenip kapandı.
    List<IntPtr> OwnScintillas()
    {
        uint me = (uint)System.Diagnostics.Process.GetCurrentProcess().Id;
        List<IntPtr> tops = new List<IntPtr>();
        EnumWinProc topCb = delegate (IntPtr h, IntPtr l)
        {
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if (pid == me) tops.Add(h);
            return true;
        };
        EnumWindows(topCb, IntPtr.Zero);
        List<IntPtr> res = new List<IntPtr>();
        System.Text.StringBuilder sb = new System.Text.StringBuilder(64);
        EnumWinProc childCb = delegate (IntPtr h, IntPtr l)
        {
            sb.Length = 0;
            GetClassName(h, sb, 64);
            if (sb.ToString() == "MXS_Scintilla" && !res.Contains(h)) res.Add(h);
            return true;
        };
        foreach (IntPtr t in tops) EnumChildWindows(t, childCb, IntPtr.Zero);
        GC.KeepAlive(topCb);
        GC.KeepAlive(childCb);
        return res;
    }

    [System.Runtime.InteropServices.DllImport("user32.dll", EntryPoint = "SendMessageTimeoutW")]
    static extern IntPtr SendMessageTimeoutW(IntPtr h, int m, IntPtr w, IntPtr l, int flags, int timeout, out IntPtr result);

    // Bölme metni: Unicode WM_GETTEXTLENGTH / WM_GETTEXT, zaman aşımlı. Max'in Scintilla'sı metni UTF-16 verir
    // (karakter başına 2 bayt): ilk sürüm bayt sayıp yarım tampon ayırdığı için bellek taşıyor ve Max çöküyordu.
    // UIAccessor.GetWindowText ise uzun metni kesiyordu.
    static string SciText(IntPtr hw)
    {
        const int SMTO_ABORTIFHUNG = 2, WM_GETTEXT = 0x0D, WM_GETTEXTLENGTH = 0x0E;
        IntPtr r;
        if (SendMessageTimeoutW(hw, WM_GETTEXTLENGTH, IntPtr.Zero, IntPtr.Zero, SMTO_ABORTIFHUNG, 1500, out r) == IntPtr.Zero) return string.Empty;
        int len = r.ToInt32();
        if (len <= 0) return string.Empty;
        IntPtr buf = System.Runtime.InteropServices.Marshal.AllocHGlobal((len + 1) * 2 + 64);
        try
        {
            if (SendMessageTimeoutW(hw, WM_GETTEXT, new IntPtr(len + 1), buf, SMTO_ABORTIFHUNG, 1500, out r) == IntPtr.Zero) return string.Empty;
            int got = Math.Max(0, Math.Min(len, r.ToInt32()));
            return System.Runtime.InteropServices.Marshal.PtrToStringUni(buf, got);
        }
        finally { System.Runtime.InteropServices.Marshal.FreeHGlobal(buf); }
    }

    // İşaret bu Max'in bir bölmesinde var mı
    public bool SciHas(string marker)
    {
        foreach (IntPtr h in OwnScintillas()) if (SciText(h).IndexOf(marker, StringComparison.Ordinal) >= 0) return true;
        return false;
    }

    // İşaretten sonraki metin (yoksa "")
    public string SciAfter(string marker)
    {
        foreach (IntPtr h in OwnScintillas())
        {
            string t = SciText(h);
            int i = t.LastIndexOf(marker, StringComparison.Ordinal);
            if (i >= 0) return t.Substring(i + marker.Length);
        }
        return string.Empty;
    }

    // Teşhis: bulunan bölme sayısı
    public int SciCount() { return OwnScintillas().Count; }

    // Teşhis: her bölmenin okunan uzunluğu ve başı
    public string SciDiag()
    {
        System.Text.StringBuilder sb = new System.Text.StringBuilder();
        foreach (IntPtr h in OwnScintillas())
        {
            string t = SciText(h);
            sb.Append(h.ToInt64() + ": " + t.Length + " [" +
                (t.Length > 30 ? t.Substring(0, 30) : t).Replace("\r", "\\r").Replace("\n", "\\n") + "]; ");
        }
        return sb.ToString();
    }

    public void MacroSetCode(string s)
    {
        if (mcCode == null) return;
        mcCode.Text = (s ?? "").Replace("\r\n", "\n").Replace("\n", "\r\n");
    }

    public void MacroSetName(string s)
    {
        TextBox tb;
        if (texts.TryGetValue("mcName", out tb)) tb.Text = s ?? "";
    }

    // "a|b|c" -> liste; sel: seçilecek ad (yoksa önceki seçim korunur)
    public void MacroSetList(string items, string sel)
    {
        if (mcList == null) return;
        string prev = sel;
        if (string.IsNullOrEmpty(prev) && mcList.SelectedItem != null) prev = mcList.SelectedItem.ToString();
        mcList.BeginUpdate();
        mcList.Items.Clear();
        if (!string.IsNullOrEmpty(items))
            foreach (string it in items.Split('|')) if (it.Length > 0) mcList.Items.Add(it);
        int i = prev == null ? -1 : mcList.Items.IndexOf(prev);
        if (i >= 0) mcList.SelectedIndex = i;
        else if (mcList.Items.Count > 0) mcList.SelectedIndex = 0;
        mcList.EndUpdate();
    }

    public string MacroSelected()
    {
        return (mcList != null && mcList.SelectedItem != null) ? mcList.SelectedItem.ToString() : string.Empty;
    }

    public void MacroSetRecording(bool on)
    {
        if (mcDot == null) return;
        mcDot.BackColor = on ? cErr : cFaint;
        SetLabelText("mcState", on ? "Recording...  do your steps, then press Stop." : "Not recording");
        SetBtnEnabled(mcRecBtn, !on);
        SetBtnEnabled(mcStopBtn, on);
    }

    void BuildMacroPage()
    {
        Panel pg = NewPage(MacroPage);

        Section(pg, "Record");
        Panel c = Card(pg, 1, "Recorder", "Uses 3ds Max's Macro Recorder", 216);
        Panel st = Pnl(c, 16, 62, 273, 34, cInput, 7);
        mcDot = Pnl(st, 12, 13, 8, 8, cFaint, 4);
        namedLabels["mcState"] = Lbl(st, "Not recording", 28, 0, 240, 34, 8.5f, false, cText, ContentAlignment.MiddleLeft, null);
        mcRecBtn = Btn(c, "●  Record", 16, 104, 132, 40, "mcRec", true);
        mcStopBtn = Btn(c, "■  Stop", 157, 104, 132, 40, "mcStop", false);
        SetBtnEnabled(mcStopBtn, false);
        Lbl(c, "Select the object first, then Record. Objects you had selected and objects created while " +
            "recording are replayed on the current selection.", 16, 152, 273, 48, 8f, false, cMuted, ContentAlignment.TopLeft, null);

        c = Card(pg, 2, "Recorded Steps", "MAXScript: edit freely before saving", 392);
        Panel cb = Pnl(c, 16, 62, 273, 220, cInput, 7);
        mcCode = new TextBox();
        mcCode.Multiline = true;
        mcCode.ScrollBars = ScrollBars.Both;
        mcCode.WordWrap = false;
        mcCode.AcceptsTab = true;
        mcCode.BorderStyle = BorderStyle.None;
        mcCode.BackColor = cInput;
        mcCode.ForeColor = cText;
        mcCode.Font = PxFont("Consolas", 8.5f);
        mcCode.SetBounds(8, 6, 259, 208);
        // Koyu kaydırma çubukları (Windows 10+; desteklenmezse varsayılan kalır)
        mcCode.HandleCreated += delegate { try { SetWindowTheme(mcCode.Handle, "DarkMode_Explorer", null); } catch { } };
        HookFocus(mcCode);
        cb.Controls.Add(mcCode);
        texts["mcCode"] = mcCode;
        Muted(c, "Name", 16, 290, 60, 28);
        Txt(c, 76, 290, 213, "mcName");
        Label tr = Btn(c, "Test on Selection", 16, 330, 132, 36, "mcTest", false);
        tips.SetToolTip(tr, "Runs the steps above on the selected objects (Ctrl+Z undoes it).");
        Btn(c, "Save Macro", 157, 330, 132, 36, "mcSave", true);

        Section(pg, "Library");
        c = Card(pg, 1, "My Macros", "Saved in your 3ds Max settings folder", 402);
        Panel lb = Pnl(c, 16, 62, 273, 200, cInput, 7);
        mcList = new ListBox();
        mcList.BorderStyle = BorderStyle.None;
        mcList.BackColor = cInput;
        mcList.ForeColor = cText;
        mcList.Font = PxFont("Segoe UI", 9f);
        mcList.IntegralHeight = false;
        mcList.DrawMode = DrawMode.OwnerDrawFixed;
        mcList.ItemHeight = 26;
        mcList.SetBounds(4, 4, 265, 192);
        mcList.DrawItem += DrawMacroItem;
        mcList.DoubleClick += delegate { if (execDepth == 0 && mcList.SelectedItem != null) Exec("MT_UIAction \"mcPlay\""); };
        HookFocus(mcList);
        lb.Controls.Add(mcList);
        Toggle(c, 16, 272, 273, "mcEach", "Run on each selected object", true);
        Label pl = Btn(c, "▶  Play", 16, 306, 273, 40, "mcPlay", true);
        tips.SetToolTip(pl, "Runs the selected macro (double-click also plays). Ctrl+Z undoes it.");
        Btn(c, "Edit", 16, 354, 86, 32, "mcEdit", false);
        Btn(c, "Delete", 109, 354, 86, 32, "mcDel", false);
        Label mb = Btn(c, "Make Button", 202, 354, 87, 32, "mcBtn", false);
        tips.SetToolTip(mb, "Creates a 3ds Max action (category \"MaxTools Macros\"):\n" +
            "Customize > Customize User Interface puts it on a toolbar, quad menu or hotkey.");
    }

    void DrawMacroItem(object sender, DrawItemEventArgs e)
    {
        if (e.Index < 0 || e.Index >= mcList.Items.Count) return;
        bool sel = (e.State & DrawItemState.Selected) != 0;
        using (SolidBrush bg = new SolidBrush(sel ? cNavActive : cInput))
            e.Graphics.FillRectangle(bg, e.Bounds);
        if (sel)
            using (SolidBrush ac = new SolidBrush(cAccent))
                e.Graphics.FillRectangle(ac, e.Bounds.X, e.Bounds.Y + 5, 3, e.Bounds.Height - 10);
        TextRenderer.DrawText(e.Graphics, "▶", mcList.Font, new Rectangle(e.Bounds.X + 8, e.Bounds.Y, 20, e.Bounds.Height),
            sel ? cAccent : cFaint, TextFormatFlags.VerticalCenter | TextFormatFlags.Left);
        TextRenderer.DrawText(e.Graphics, mcList.Items[e.Index].ToString(), mcList.Font,
            new Rectangle(e.Bounds.X + 28, e.Bounds.Y, e.Bounds.Width - 32, e.Bounds.Height), sel ? Color.White : cText,
            TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
    }

    static List<Panel>[] MakePanelLists()
    {
        List<Panel>[] a = new List<Panel>[PageCount];
        for (int i = 0; i < PageCount; i++) a[i] = new List<Panel>();
        return a;
    }

    // Sayfalar kurulduktan sonra: her bölüm için menüde bir alt madde ve sayfa adının yanında aç/kapa oku
    void BuildNavSubs()
    {
        for (int i = 0; i < PageCount; i++)
        {
            int pi = i;
            foreach (Panel sec in pageSections[i])
            {
                Panel target = sec;
                Panel row = Pnl(side, 12, 0, 166, 26, cSide, 7);
                Pnl(row, 27, 4, 1, 18, cBorder, 0);   // girinti çizgisi
                Label l = Lbl(row, sec.AccessibleName, 40, 0, 124, 26, 8.5f, false, cMuted, ContentAlignment.MiddleLeft, null);
                row.Visible = false;
                foreach (Control c in new Control[] { row, l })
                {
                    c.Cursor = Cursors.Hand;
                    c.MouseEnter += delegate { AnimColor(row, cNavHover); l.ForeColor = cText; };
                    c.MouseLeave += delegate { AnimColor(row, cSide); l.ForeColor = cMuted; };
                    c.Click += delegate { ScrollToSection(pi, target); };
                }
                navSubs[i].Add(row);
            }
            if (navSubs[i].Count > 0)
            {
                Label ch = Lbl(navs[i], "▾", 138, 0, 24, 40, 8f, false, cFaint, ContentAlignment.MiddleCenter, null);
                ch.Cursor = Cursors.Hand;
                ch.Click += delegate { if (page == pi + 1) ToggleNavOpen(pi); else ShowPage(pi + 1); };
                navChev[i] = ch;
            }
        }
    }

    // Menü öğelerini dikey dizer: aktif ve açık sayfanın bölümleri kendi adının altına girer
    void LayoutNav()
    {
        int y = 102;
        for (int i = 0; i < PageCount; i++)
        {
            topTo.Remove(navs[i]);
            navs[i].Top = y;
            y += 46;
            bool open = !compact && navOpen[i] && page == i + 1;
            foreach (Panel row in navSubs[i])
            {
                row.Visible = open;
                if (open) { row.Top = y - 6; y += 28; }
            }
            if (open && navSubs[i].Count > 0) y += 4;
            if (navChev[i] != null)
            {
                navChev[i].Visible = !compact;
                navChev[i].Text = (navOpen[i] && page == i + 1) ? "▾" : "▸";
            }
        }
    }

    void ToggleNavOpen(int i)
    {
        if (navSubs[i].Count == 0) return;
        navOpen[i] = !navOpen[i];
        LayoutNav();
        AnimTop(indicator, navs[page - 1].Top + 10);
    }

    void ScrollToSection(int p, Panel sec)
    {
        if (page != p + 1) ShowPage(p + 1);
        Panel pg = pages[p];
        // Top kaydırılmış konuma göredir; mutlak konum = Top + kaydırma miktarı
        scrollTarget = Math.Max(0, sec.Top - pg.AutoScrollPosition.Y - 4);
        scrollPg = pg;
        anim.Start();
    }

    void BuildModelPage()
    {
        Panel pg = NewPage(1);

        // Parçalama / birleştirme / gruplama
        Section(pg, "Split & Merge");
        Panel c = Card(pg, 1, "Attach / Detach", "Meshes and splines: split apart or merge into one", 202);
        Btn(c, "Detach Elements", 16, 62, 273, 36, "detach", true);
        Btn(c, "Attach + Center Pivot", 16, 106, 273, 36, "attach", false);
        Btn(c, "Detach Splines", 16, 150, 132, 36, "splDetach", false);
        Btn(c, "Attach Splines", 157, 150, 132, 36, "splAttach", false);

        // Kenarlar: köşelerde üçgen bırakmayan chamfer
        Section(pg, "Edges");
        c = Card(pg, 1, "Quad Chamfer", "Flat chamfer, every corner one quad (no triangles)", 248);
        TileRow(c, 62, "Amount", "chfAmt", "0.5cm", "Chamfer width.");
        TileNum(c, 98, "Min angle °", "chfAng", 30, 1, 179,
            "Object mode: only edges sharper than this are chamfered (flat areas stay untouched).");
        Label qb = Btn(c, "Quad Chamfer", 16, 136, 273, 36, "qch", true);
        tips.SetToolTip(qb, "Edge mode with edges selected: only those edges.\n" +
            "Object mode: all sharp edges of the selected Editable Poly objects.\n" +
            "Like doing it by hand: top / bottom edges first, then the vertical edges, so each corner is one quad.");
        Lbl(c, "Edge mode: selected edges only. Object mode: all sharp edges. Corners become a single quad. " +
            "Editable Poly without modifiers.", 16, 182, 273, 48, 8f, false, cMuted, ContentAlignment.TopLeft, null);

        // Poligonlar: iç halkası kendi üstüne katlanmayan grup inset
        Section(pg, "Polygons");
        c = Card(pg, 1, "Clean Inset", "Group inset that keeps the outer frame, no overlapping verts", 212);
        TileRow(c, 62, "Amount", "insAmt", "1cm", "Inset distance.");
        Label ib = Btn(c, "Inset", 16, 100, 132, 36, "cins", true);
        tips.SetToolTip(ib, "Group inset of the selected polygons. Where a curved border is tighter than the amount,\n" +
            "the inner verts that would cross each other are merged into one point instead.");
        Label fb = Btn(c, "Fix Selected Inset", 157, 100, 132, 36, "cinsFix", false);
        tips.SetToolTip(fb, "Already did a normal Inset? Keep the inner polygons selected and press this:\n" +
            "the crossed inner verts are merged, the amount is read from the existing inset.");
        Lbl(c, "Polygon mode, Editable Poly without modifiers. Outer border never moves; tight curves turn into " +
            "a fan to one point.", 16, 146, 273, 48, 8f, false, cMuted, ContentAlignment.TopLeft, null);

        // Gruplar
        Section(pg, "Group");
        c = Card(pg, 1, "Group", "The new group is selected right away", 246);
        Btn(c, "Group", 16, 62, 132, 36, "group", true);
        Btn(c, "Ungroup", 157, 62, 132, 36, "ungroup", false);
        Btn(c, "Open", 16, 106, 132, 36, "grpOpen", false);
        Btn(c, "Open Recursively", 157, 106, 132, 36, "grpOpenR", false);
        Label ga = Btn(c, "Attach", 16, 150, 132, 36, "grpAttach", false);
        tips.SetToolTip(ga, "Add the selected objects to a group: click the group in a viewport.");
        Label gd = Btn(c, "Detach", 157, 150, 132, 36, "grpDetach", false);
        tips.SetToolTip(gd, "Remove the selected objects from their (open) group.");
        Btn(c, "Close", 16, 194, 273, 36, "grpClose", false);

        // Instance araçları
        Section(pg, "Instances");
        c = Card(pg, 1, "Make Instances", "Replace objects or lights with instances of a source", 228);
        Panel srcBox = Pnl(c, 16, 62, 273, 30, cInput, 7);
        namedLabels["instSrc"] = Lbl(srcBox, "Source:  none (select one object, Pick Source)", 10, 0, 255, 30, 8.5f, false, cText,
            ContentAlignment.MiddleLeft, null);
        Btn(c, "Pick Source", 16, 100, 132, 36, "instSrc", false);
        Btn(c, "Select Instances", 157, 100, 132, 36, "instSel", false);
        Toggle(c, 16, 144, 273, "instMat", "Also copy material", true);
        Btn(c, "Make Instances", 16, 176, 273, 36, "instMake", true);

        // Dönüşüm ve konum
        Section(pg, "Transform");
        c = Card(pg, 1, "Pivot", "Move the pivot to a side of the object", 316);
        PivotPicker(c, 16, 62);
        Segment(c, 16, 192, 273, "pvSpace", new string[] { "Local (object's own axes)", "World" }, 1);
        Toggle(c, 16, 228, 273, "pvGroups", "Affect objects inside groups", false);
        Btn(c, "Set Pivot", 16, 264, 132, 36, "pvSet", true);
        Btn(c, "Pivot to World 0", 157, 264, 132, 36, "pvWorld", false);

        c = Card(pg, 2, "Reset XForm", "Also works on objects inside groups", 212);
        Segment(c, 16, 62, 273, "rxScope", new string[] { "Selection", "Whole Scene" }, 1);
        Toggle(c, 16, 100, 273, "rxGroups", "Include objects inside groups", true);
        Toggle(c, 16, 128, 273, "rxCollapse", "Collapse (if no other modifiers)", true);
        Btn(c, "Reset XForm", 16, 162, 273, 36, "rxReset", true);

        c = Card(pg, 2, "Drop to Ground", "Groups are treated as a single object", 152);
        Segment(c, 16, 62, 273, "dropMode", new string[] { "World Z = 0", "Surface Below" }, 1);
        Btn(c, "Drop to Ground", 16, 100, 273, 36, "drop", true);

        // UV
        Section(pg, "UV");
        c = Card(pg, 1, "UVW Map", "Preset type and size in one click", 256);
        Segment(c, 16, 62, 273, "uvwType", new string[] { "Box", "Planar", "Cylinder", "Sphere" }, 1);
        Segment(c, 16, 100, 273, "uvwSize", new string[] { "100", "200", "300", "Custom" }, 1);
        Muted(c, "Custom size", 16, 136, 130, 28);
        Num(c, 157, 136, "uvwCustom", 150, 1, 99999, 132);
        LiveToggle(c, 172, "uvwLive", "Updates the UVW Map of the selected objects as you change settings.");
        Btn(c, "Apply UVW Map", 16, 204, 273, 36, "uvwApply", true);

        c = Card(pg, 2, "UV Shifter", "Randomly offset UVs to break texture tiling", 114);
        Btn(c, "All Elements", 16, 62, 132, 36, "uvAll", false);
        Btn(c, "Selected Elements", 157, 62, 132, 36, "uvSel", false);

        // Materyal ID ve görünüm rengi
        Section(pg, "Material & Color");
        c = Card(pg, 1, "Random Material ID", "Random IDs per element or per object", 188);
        Segment(c, 16, 62, 273, "mtidMode", new string[] { "Per Element", "Per Object" }, 1);
        Muted(c, "IDs from 1 to", 16, 100, 130, 28);
        Num(c, 157, 100, "mtidMax", 5, 1, 100, 132);
        Btn(c, "Randomize IDs", 16, 136, 273, 36, "mtidRand", true);

        c = Card(pg, 2, "Random Wirecolor", "Readable random object colors", 186);
        Segment(c, 16, 62, 273, "wcScope", new string[] { "Selection", "Whole Scene" }, 1);
        Toggle(c, 16, 100, 273, "wcGroup", "Same color inside a group", true);
        Btn(c, "Random Wirecolor", 16, 134, 273, 36, "wcRand", true);

        // Sahne yardımcıları
        Section(pg, "Scene");
        c = Card(pg, 1, "Cross-Scene Copy / Paste", "Move objects between Max sessions", 114);
        Btn(c, "Copy", 16, 62, 132, 36, "copy", false);
        Btn(c, "Paste", 157, 62, 132, 36, "paste", false);

        c = Card(pg, 2, "Reference Image", "Creates a textured plane with correct aspect ratio", 114);
        Btn(c, "Pick Image and Add to Scene", 16, 62, 273, 36, "ref", false);

    }

    void BuildUVPage()
    {
        Panel pg = NewPage(2);
        Panel c = Card(pg, 1, "Seams", "Select edges in Unwrap UVW › Edge mode", 158);
        Btn(c, "Mark Seams", 16, 62, 132, 36, "seamAdd", true);
        Btn(c, "Remove Seams", 157, 62, 132, 36, "seamDel", false);
        Btn(c, "Clear Seams", 16, 106, 132, 36, "seamClear", false);
        Btn(c, "Unwrap Seams", 157, 106, 132, 36, "peel", false);

        c = Card(pg, 1, "Hard Edge", "From smoothing borders or by angle", 188);
        Segment(c, 16, 62, 273, "uvAutoMode", new string[] { "Smoothing", "By Angle" }, 1);
        Muted(c, "Angle", 16, 100, 40, 28);
        Num(c, 56, 100, "uvAngle", 30, 1, 179, 88);
        Muted(c, "° and above", 150, 100, 139, 28);
        Btn(c, "Select Hard Edges", 16, 136, 132, 36, "selHard", false);
        Btn(c, "Auto Unwrap", 157, 136, 132, 36, "autoUnwrap", true);

        c = Card(pg, 2, "Pack", "Shape-based: islands fill gaps too", 256);
        Muted(c, "Texture size", 16, 62, 130, 30);
        Segment(c, 157, 62, 132, "uvTex", new string[] { "512", "1K", "2K", "4K" }, 3);
        Muted(c, "Padding (px)", 16, 100, 130, 28);
        Num(c, 157, 100, "uvPad", 8, 0, 64, 132);
        Muted(c, "Rotation", 16, 134, 130, 30);
        Segment(c, 157, 134, 132, "uvRotMode", new string[] { "None", "90°", "Free" }, 2);
        Toggle(c, 16, 170, 273, "uvEq", "Equalize texel density", true);
        Btn(c, "Pack", 16, 204, 273, 36, "pack", true);

        c = Card(pg, 2, "Straighten", "Align shells, rectangularize strips", 186);
        Segment(c, 16, 62, 273, "uvDir", new string[] { "Auto", "Horizontal", "Vertical" }, 1);
        Toggle(c, 16, 100, 273, "uvRect", "Rectangularize strips", true);
        Btn(c, "Straighten Shells", 16, 134, 273, 36, "straight", false);

        c = Card(pg, 2, "RizomUV Bridge", "Round trip: UVs come back onto the same objects", 232);
        Muted(c, "Map channel", 16, 62, 130, 28);
        Num(c, 157, 62, "rzCh", 1, 1, 99, 132);
        Label rs = Btn(c, "Send to RizomUV", 16, 98, 132, 36, "rzSend", true);
        tips.SetToolTip(rs, "Sends the selected objects (as you see them, modifiers included) to RizomUV\n" +
            "with the UVs of this map channel. Starts RizomUV, or reuses the one opened by MaxTools.");
        Label rg = Btn(c, "Get from RizomUV", 157, 98, 132, 36, "rzGet", false);
        tips.SetToolTip(rg, "Saves the model in RizomUV and writes its UVs to the channel that was sent, on the same objects.\n" +
            "Objects with modifiers are collapsed to Editable Poly (asks first).");
        Btn(c, "RizomUV Path...", 16, 142, 273, 30, "rzPath", false);
        Lbl(c, "Edit only UVs in RizomUV: cutting or welding geometry there breaks the match.",
            16, 182, 273, 32, 8f, false, cMuted, ContentAlignment.TopLeft, null);

        c = Card(pg, 1, "Lightmap UV", "Channel 1 islands, packed into 0..1 (Unreal)", 220);
        Muted(c, "Lightmap channel", 16, 62, 130, 28);
        Num(c, 157, 62, "lmCh", 2, 2, 99, 132);
        Muted(c, "Lightmap size", 16, 96, 130, 30);
        Segment(c, 157, 96, 132, "lmRes", new string[] { "64", "128", "256", "512" }, 2);
        Muted(c, "Padding (px)", 16, 134, 130, 28);
        Num(c, 157, 134, "lmPad", 4, 1, 32, 132);
        Label lb = Btn(c, "Create Lightmap UV", 16, 170, 273, 36, "lmMake", true);
        tips.SetToolTip(lb, "Copies your channel 1 UVs to the lightmap channel, equalizes texel density and packs\n" +
            "the islands into 0..1 without overlaps. Channel 1 is not touched. Pressing again rebuilds it.\n" +
            "Unreal: Light Map Coordinate Index = channel - 1; turn off Generate Lightmap UVs on import.");

        c = Card(pg, 1, "UV to Flat Mesh", "Lay the model out flat by its UVs", 248);
        Muted(c, "Map channel", 16, 62, 130, 28);
        Num(c, 157, 62, "uvfCh", 1, 1, 99, 132);
        Toggle(c, 16, 98, 273, "uvfReal", "Real-world size (match surface area)", true);
        Toggle(c, 16, 126, 273, "uvfMorph", "Add Morpher (flat ↔ original shape)", true);
        Label fb = Btn(c, "Create Flat Mesh", 16, 162, 273, 36, "uvFlat", true);
        tips.SetToolTip(fb, "Creates <object>_UVFlat next to each selected object. Model details on the flat mesh,\n" +
            "add Skin Wrap to them (control object: the flat mesh), then set the Morpher to 100%.");
        Lbl(c, "UV seams split vertices: a hidden <object>_UVFlat_3D twin with the same topology is the morph target.",
            16, 204, 273, 32, 8f, false, cMuted, ContentAlignment.TopLeft, null);
    }

    void BuildNamePage()
    {
        Panel pg = NewPage(3);
        Panel c = Card(pg, 1, "Prefix / Suffix", "Skips if already present", 186);
        Muted(c, "Prefix", 16, 62, 50, 28);
        Txt(c, 66, 62, 114, "nmPre");
        Combo(c, 189, 62, 100, new string[] { "Presets...", "SM_", "SK_", "SM_Env_", "BP_", "M_", "MI_", "T_" }, "nmPre");
        Muted(c, "Suffix", 16, 98, 50, 28);
        Txt(c, 66, 98, 114, "nmSuf");
        Combo(c, 189, 98, 100, new string[] { "Presets...", "_LOD0", "_Low", "_High", "_Col", "_Mid" }, "nmSuf");
        Btn(c, "Add", 16, 134, 273, 36, "nameFix", true);

        c = Card(pg, 1, "Clean Names", "Fixes accented characters, spaces and symbols", 114);
        Btn(c, "Clean", 16, 62, 273, 36, "nameClean", false);

        c = Card(pg, 2, "Rename + Number", "Name_01, Name_02 ...", 186);
        Muted(c, "Name", 16, 62, 50, 28);
        Txt(c, 66, 62, 223, "nmBase");
        Muted(c, "Start", 16, 98, 50, 28);
        Num(c, 66, 98, "nmStart", 1, 0, 9999, 96);
        Muted(c, "Digits", 172, 98, 40, 28);
        Num(c, 213, 98, "nmPad", 2, 1, 6, 76);
        Btn(c, "Rename", 16, 134, 273, 36, "nameRen", true);

        c = Card(pg, 2, "Find / Replace", "Case sensitive", 186);
        Muted(c, "Find", 16, 62, 50, 28);
        Txt(c, 66, 62, 223, "nmFind");
        Muted(c, "New", 16, 98, 50, 28);
        Txt(c, 66, 98, 223, "nmRepl");
        Btn(c, "Replace", 16, 134, 273, 36, "nameRep", false);
    }

    void BuildGamePage()
    {
        Panel pg = NewPage(4);
        Panel c = Card(pg, 1, "Auto LOD", "Polygon reduction preserving borders and UVs", 462);
        Muted(c, "LOD count", 16, 62, 130, 28);
        Num(c, 157, 62, "lodCount", 3, 1, 4, 132);
        Muted(c, "LOD1 %", 16, 98, 60, 28);
        Num(c, 70, 98, "lodP1", 50, 1, 99, 78);
        Muted(c, "LOD2 %", 157, 98, 60, 28);
        Num(c, 211, 98, "lodP2", 25, 1, 99, 78);
        Muted(c, "LOD3 %", 16, 134, 60, 28);
        Num(c, 70, 134, "lodP3", 12, 1, 99, 78);
        Muted(c, "LOD4 %", 157, 134, 60, 28);
        Num(c, 211, 134, "lodP4", 6, 1, 99, 78);
        Muted(c, "Open edges", 16, 170, 130, 28);
        Segment(c, 157, 168, 132, "lodBorder", new string[] { "Lock", "Protect", "Free" }, 1);
        Toggle(c, 16, 206, 273, "lodUV", "Preserve UV seams", true);
        Toggle(c, 16, 234, 273, "lodNorm", "Preserve normals / hard edges", true);
        Toggle(c, 16, 262, 273, "lodMat", "Preserve material ID borders", true);
        Toggle(c, 16, 290, 273, "lodL0", "Rename original to _LOD0", true);
        Toggle(c, 16, 318, 273, "lodColl", "Convert result to Editable Poly", true);
        Toggle(c, 16, 346, 273, "lodOff", "Lay out side by side", false);
        LiveToggle(c, 374, "lodLive", "Rebuilds the LODs of the selected object as you change settings (can be slow on heavy meshes).");
        Btn(c, "Create LODs", 16, 410, 273, 36, "lod", true);

        c = Card(pg, 2, "Collision Generator", "Unreal naming: UCX_ / UBX_ / USP_", 332);
        Segment(c, 16, 62, 273, "colType", new string[] { "Convex", "Parts", "Box", "Sphere" }, 1);
        Muted(c, "Convex detail", 16, 100, 130, 28);
        Num(c, 157, 100, "colDetail", 24, 6, 64, 132);
        Muted(c, "Parts resolution", 16, 136, 130, 28);
        Num(c, 157, 136, "colGrid", 32, 4, 64, 132);
        Toggle(c, 16, 170, 273, "colMerge", "Merge parts into one object", true);
        Lbl(c, "Convex: solid objects (rocks, barrels, furniture).\nParts: walls with door/window openings.",
            16, 204, 273, 36, 8f, false, cMuted, ContentAlignment.TopLeft, null);
        LiveToggle(c, 244, "colLive", "Rebuilds the collision of the selected object as you change settings.");
        Btn(c, "Create Collision", 16, 280, 273, 36, "col", true);

        c = Card(pg, 2, "Unreal FBX Export", "Exports at 0,0,0, then puts objects back", 316);
        Segment(c, 16, 62, 273, "uexMode", new string[] { "File per object", "One file" }, 1);
        Muted(c, "File name", 16, 100, 80, 28);
        Txt(c, 100, 100, 189, "uexName");
        Muted(c, "Folder", 16, 136, 80, 28);
        Txt(c, 100, 136, 145, "uexDir");
        Btn(c, "...", 253, 136, 36, 28, "uexBrowse", false);
        Toggle(c, 16, 172, 273, "uexCol", "Include collision (UCX_ / UBX_ / USP_)", true);
        Lbl(c, "Pivot goes to 0,0,0 (rotation, scale unchanged).\nEmpty name = object names; per object: Name_1, _2...\nEmpty folder = scene folder.",
            16, 204, 273, 50, 8f, false, cMuted, ContentAlignment.TopLeft, null);
        Btn(c, "Export to Unreal", 16, 264, 273, 36, "uex", true);
    }

    // MAXScript'in metin kutusunu doldurması (ör. seçilen klasör)
    public void SetText(string name, string v)
    {
        TextBox tb;
        if (texts.TryGetValue(name, out tb)) tb.Text = v;
    }

    // ================= Kablo sayfası =================
    const int CablePage = 5;
    ListBox cblList;
    Panel cblRouteBox;
    Label cblGenBtn, cblEditLbl, cblRouteTxt;
    readonly List<int> cblRouteNums = new List<int>();
    readonly Dictionary<string, Label> cblDots = new Dictionary<string, Label>();
    readonly string[] cblArgs = new string[] { "", "" };
    readonly ToolTip tips = new ToolTip();
    bool cblFilling;

    class CableItem
    {
        public string Name;
        public bool Ov;
        public override string ToString() { return Name; }
    }

    void BuildCablePage()
    {
        Panel pg = NewPage(CablePage);

        // --- Rota ve noktalar ---
        Panel c = Card(pg, 1, "Route", "Cables follow the points in list order", 566);
        // Rota seçici: kendi çizdiğimiz açılır menü (Max temasında ComboBox beyaz/boş görünüyordu)
        cblRouteBox = Pnl(c, 16, 62, 137, 28, cInput, 6);
        cblRouteTxt = Lbl(cblRouteBox, "Route 1", 10, 0, 100, 28, 9f, false, cText, ContentAlignment.MiddleLeft, null);
        Label arrow = Lbl(cblRouteBox, "▾", 112, 0, 22, 28, 9f, false, cMuted, ContentAlignment.MiddleCenter, null);
        foreach (Control rc in new Control[] { cblRouteBox, cblRouteTxt, arrow })
        {
            rc.Cursor = Cursors.Hand;
            rc.Click += delegate { ShowRouteMenu(); };
        }
        states["cblRoute"] = 1;
        Btn(c, "New", 159, 62, 62, 28, "cblRouteNew", false);
        Btn(c, "Delete", 227, 62, 62, 28, "cblRouteDel", false);

        Panel lbg = Pnl(c, 16, 100, 273, 330, cInput, 8);
        cblList = new ListBox();
        cblList.BorderStyle = BorderStyle.None;
        cblList.BackColor = cInput;
        cblList.ForeColor = cText;
        cblList.Font = PxFont("Segoe UI", 9f);
        cblList.IntegralHeight = false;
        cblList.DrawMode = DrawMode.OwnerDrawFixed;
        cblList.ItemHeight = 24;
        cblList.SelectionMode = SelectionMode.MultiExtended;
        cblList.SetBounds(4, 4, 265, 322);
        cblList.DrawItem += DrawCableItem;
        cblList.SelectedIndexChanged += delegate
        {
            if (cblFilling || execDepth > 0) return;
            Exec("MT_UIAction \"cblSel\"");
        };
        // Boş alana tıklayınca seçim kalkar (ayarlar rota geneline döner)
        cblList.MouseDown += delegate (object s, MouseEventArgs e)
        {
            int i = cblList.IndexFromPoint(e.Location);
            bool onItem = i >= 0 && i < cblList.Items.Count && cblList.GetItemRectangle(i).Contains(e.Location);
            if (!onItem && cblList.SelectedIndices.Count > 0) cblList.ClearSelected();
        };
        cblList.DoubleClick += delegate { if (execDepth == 0) Exec("MT_UIAction \"cblZoom\""); };
        cblList.KeyDown += delegate (object s, KeyEventArgs e)
        {
            if (e.KeyCode == Keys.Delete && execDepth == 0) { e.Handled = true; Exec("MT_UIAction \"cblRemove\""); }
        };
        HookFocus(cblList);
        lbg.Controls.Add(cblList);

        Btn(c, "Add Points", 16, 440, 132, 34, "cblAdd", true);
        Btn(c, "Remove", 157, 440, 132, 34, "cblRemove", false);
        Label up = Btn(c, "▲  Up", 16, 482, 86, 32, null, false);
        Label dn = Btn(c, "▼  Down", 109, 482, 86, 32, null, false);
        up.Click += delegate { CableMove(-1); };
        dn.Click += delegate { CableMove(1); };
        Btn(c, "Refresh", 203, 482, 86, 32, "cblRefresh", false);
        Lbl(c, "Add Points: click in a viewport, right-click to finish.\nNew points go after the selected point.",
            16, 522, 273, 34, 8f, false, cMuted, ContentAlignment.TopLeft, null);

        // --- Şekil (noktaya özel olabilir) ---
        c = Card(pg, 2, "Shape", "", 330);
        cblEditLbl = Lbl(c, "", 16, 36, 280, 18, 8.5f, false, cMuted, ContentAlignment.MiddleLeft, null);
        CableRow(c, 62, "Sag %", "cSag", 10, 0, 100, "Extra cable length over the straight distance. 0 = tight.");
        CableRow(c, 98, "Stiffness", "cStiff", 30, 0, 100, "Stiff cables make wider bends and sag less.");
        CableRow(c, 134, "Tangle", "cTangle", 20, 0, 100, "How messy the cables are. Blends smoothly between points.");
        CableRow(c, 170, "Twist (turns)", "cTwist", 0, 0, 50, "Full turns of the bundle until the next point.");
        CableRow(c, 206, "Spread %", "cSpread", 100, 0, 400, "Bundle width. 100 = cables touching.");
        Label sl = Muted(c, "Surface", 16, 242, 60, 30);
        tips.SetToolTip(sl, "Auto: on the ground if the point sits on a surface. Ground: lies on the surface below. Air: hangs freely.");
        Segment(c, 80, 242, 187, "cSurf", new string[] { "Auto", "Ground", "Air" }, 1);
        CableDot(c, 242, "cSurf");
        Label rp = Btn(c, "Reset Points", 16, 284, 132, 32, "cblReset", false);
        tips.SetToolTip(rp, "Selected points go back to the route settings.");
        Label rd = Btn(c, "Reset Defaults", 157, 284, 132, 32, "cblDefaults", false);
        tips.SetToolTip(rd, "All settings of this route go back to the defaults.");

        // --- Kablo (bütün rota) ---
        c = Card(pg, 2, "Cable", "Shared by the whole route", 392);
        Muted(c, "Cable count", 16, 62, 130, 28);
        Num(c, 157, 62, "cCount", 4, 1, 50, 132);
        Label tl = Muted(c, "Thickness", 16, 98, 130, 28);
        tips.SetToolTip(tl, "Cable diameter or tape width. Examples: 1cm, 8mm, 0.5 (scene units).");
        Txt(c, 157, 98, 132, "cThick").Text = "1cm";
        Muted(c, "Sides", 16, 134, 130, 28);
        Num(c, 157, 134, "cSides", 6, 3, 24, 132);
        Muted(c, "Section", 16, 170, 130, 30);
        Segment(c, 157, 170, 132, "cSect", new string[] { "Round", "Flat" }, 1);
        Muted(c, "Seed", 16, 206, 130, 28);
        Num(c, 157, 206, "cSeed", 1, 1, 9999, 132);
        Label dl = Muted(c, "Detail", 16, 242, 130, 28);
        tips.SetToolTip(dl, "Points along the cable. Higher = smoother, heavier.");
        Num(c, 157, 242, "cDetail", 4, 1, 10, 132);
        Toggle(c, 16, 276, 273, "cPoly", "Convert to Editable Poly", false);
        LiveToggle(c, 304, "cblLive", "Regenerates the cables of this route as you change any setting.");
        cblGenBtn = Btn(c, "Generate Cables", 16, 340, 273, 36, "cblGen", true);
        SetBtnEnabled(cblGenBtn, false);

        foreach (string k in new string[] { "cSag", "cStiff", "cTangle", "cTwist", "cSpread", "cSurf",
                                            "cCount", "cThick", "cSides", "cSect", "cSeed", "cDetail", "cPoly" })
            notify.Add(k);
    }

    void CableRow(Panel c, int y, string label, string name, int val, int mn, int mx, string tip)
    {
        Label l = Muted(c, label, 16, y, 130, 28);
        tips.SetToolTip(l, tip);
        Num(c, 157, y, name, val, mn, mx, 110);
        CableDot(c, y, name);
    }

    // Noktaya özel değer işareti: tıklanınca o ayarı seçili noktalardan kaldırır
    void CableDot(Panel c, int y, string name)
    {
        Label d = Lbl(c, "●", 271, y, 20, 28, 9f, false, cAccent, ContentAlignment.MiddleCenter, null);
        d.Visible = false;
        d.Cursor = Cursors.Hand;
        tips.SetToolTip(d, "Overridden on the selected point(s). Click to use the route value.");
        d.Click += delegate
        {
            if (execDepth > 0) return;
            cblArgs[0] = name;
            Exec("MT_UIAction \"cblClear\"");
        };
        cblDots[name] = d;
    }

    void DrawCableItem(object sender, DrawItemEventArgs e)
    {
        if (e.Index < 0 || e.Index >= cblList.Items.Count) return;
        CableItem it = (CableItem)cblList.Items[e.Index];
        bool sel = (e.State & DrawItemState.Selected) != 0;
        using (SolidBrush bg = new SolidBrush(sel ? cNavActive : cInput))
            e.Graphics.FillRectangle(bg, e.Bounds);
        if (sel)
            using (SolidBrush ac = new SolidBrush(cAccent))
                e.Graphics.FillRectangle(ac, e.Bounds.X, e.Bounds.Y + 4, 3, e.Bounds.Height - 8);
        TextRenderer.DrawText(e.Graphics, (e.Index + 1).ToString("00"), cblList.Font,
            new Rectangle(e.Bounds.X + 8, e.Bounds.Y, 26, e.Bounds.Height), cFaint, TextFormatFlags.VerticalCenter | TextFormatFlags.Left);
        TextRenderer.DrawText(e.Graphics, it.Name, cblList.Font,
            new Rectangle(e.Bounds.X + 36, e.Bounds.Y, e.Bounds.Width - 56, e.Bounds.Height), sel ? Color.White : cText,
            TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.EndEllipsis);
        if (it.Ov)
            TextRenderer.DrawText(e.Graphics, "●", cblList.Font,
                new Rectangle(e.Bounds.Right - 20, e.Bounds.Y, 16, e.Bounds.Height), cAccent, TextFormatFlags.VerticalCenter | TextFormatFlags.HorizontalCenter);
    }

    // Seçili noktaları listede bir yukarı / aşağı taşır, yeni sırayı MAXScript'e bildirir
    void CableMove(int dir)
    {
        if (execDepth > 0 || cblList.SelectedIndices.Count == 0) return;
        List<int> idx = new List<int>();
        foreach (int i in cblList.SelectedIndices) idx.Add(i);
        idx.Sort();
        int n = cblList.Items.Count;
        if ((dir < 0 && idx[0] == 0) || (dir > 0 && idx[idx.Count - 1] == n - 1)) return;
        List<object> items = new List<object>();
        foreach (object o in cblList.Items) items.Add(o);
        if (dir > 0) idx.Reverse();
        List<int> moved = new List<int>();
        foreach (int i in idx)
        {
            object t = items[i]; items[i] = items[i + dir]; items[i + dir] = t;
            moved.Add(i + dir);
        }
        cblFilling = true;
        cblList.BeginUpdate();
        cblList.Items.Clear();
        foreach (object o in items) cblList.Items.Add(o);
        foreach (int i in moved) cblList.SetSelected(i, true);
        cblList.EndUpdate();
        cblFilling = false;
        Exec("MT_UIAction \"cblOrder\"");
    }

    // Panel öne gelince / sayfa açılınca listeyi sahneden yenile (MAXScript çağrısının içinden değil, sonra)
    void CableRefreshLater()
    {
        RunOnUI(delegate { if (execDepth == 0 && !IsDisposed) Exec("MT_UIAction \"cblRefresh\""); });
    }

    // Kablo noktası taşındı (MAXScript change handler): fare bırakılınca rotayı bir kez yeniden üret
    readonly Timer moveTimer = new Timer();

    public void CablePointMoved()
    {
        int on;
        if (!states.TryGetValue("cblLive", out on) || on != 1) return;
        if (moveTimer.Interval != 250)
        {
            moveTimer.Interval = 250;
            moveTimer.Tick += delegate
            {
                if (Control.MouseButtons != MouseButtons.None) return;   // hâlâ sürükleniyor: bekle
                moveTimer.Stop();
                if (IsDisposed) return;
                if (execDepth > 0) { moveTimer.Start(); return; }
                Exec("MT_UIAction \"cblMovedLive\"");
            };
        }
        moveTimer.Stop();
        moveTimer.Start();
    }

    // ----- MAXScript'in kablo sayfası için çağırdıkları -----
    public string CableArg(int i) { return (i >= 0 && i < cblArgs.Length) ? cblArgs[i] : ""; }

    // csv: "1,2,3,"  cur: seçili rota (csv boşsa yalnızca seçili rota değişir)
    public void CableSetRoutes(string csv, int cur)
    {
        states["cblRoute"] = cur;
        cblRouteTxt.Text = "Route " + cur;
        if (string.IsNullOrEmpty(csv)) return;
        cblRouteNums.Clear();
        foreach (string s in csv.Split(new char[] { ',' }, StringSplitOptions.RemoveEmptyEntries))
        {
            int r;
            if (int.TryParse(s.Trim(), out r)) cblRouteNums.Add(r);
        }
    }

    // Koyu temalı açılır rota menüsü
    class DarkMenuColors : ProfessionalColorTable
    {
        public override Color ToolStripDropDownBackground { get { return cCard; } }
        public override Color MenuBorder { get { return cBorder; } }
        public override Color MenuItemBorder { get { return cBtnHover; } }
        public override Color MenuItemSelected { get { return cBtnHover; } }
        public override Color ImageMarginGradientBegin { get { return cCard; } }
        public override Color ImageMarginGradientMiddle { get { return cCard; } }
        public override Color ImageMarginGradientEnd { get { return cCard; } }
    }

    void ShowRouteMenu()
    {
        if (execDepth > 0) return;
        CommitEdit();
        ContextMenuStrip m = new ContextMenuStrip();
        m.Renderer = new ToolStripProfessionalRenderer(new DarkMenuColors());
        m.ShowImageMargin = false;
        m.BackColor = cCard;
        m.Font = PxFont("Segoe UI", 9f);
        int cur = states["cblRoute"];
        foreach (int r in cblRouteNums)
        {
            int rr = r;
            ToolStripMenuItem it = new ToolStripMenuItem("Route " + r);
            it.ForeColor = r == cur ? Color.White : cText;
            if (r == cur) it.Font = PxFont("Segoe UI", 9f, FontStyle.Bold);
            it.AutoSize = false;
            it.Size = new Size(cblRouteBox.Width, 26);
            it.Click += delegate { SelectRoute(rr); };
            m.Items.Add(it);
        }
        m.Show(cblRouteBox, new Point(0, cblRouteBox.Height + 2));
    }

    void SelectRoute(int r)
    {
        if (execDepth > 0 || states["cblRoute"] == r) return;
        states["cblRoute"] = r;
        cblRouteTxt.Text = "Route " + r;
        cblFilling = true;
        cblList.ClearSelected();
        cblFilling = false;
        Exec("MT_UIAction \"cblRoute\"");
    }

    // items: satır başına "ad|özelAyarVar(0/1)". Önceki seçim adlarla korunur.
    public void CableSetList(string items)
    {
        List<string> keep = new List<string>();
        foreach (object o in cblList.SelectedItems) keep.Add(((CableItem)o).Name);
        int top = cblList.TopIndex;
        cblFilling = true;
        cblList.BeginUpdate();
        cblList.Items.Clear();
        foreach (string line in items.Split(new char[] { '\n', '\r' }, StringSplitOptions.RemoveEmptyEntries))
        {
            string[] p = line.Split('|');
            CableItem it = new CableItem();
            it.Name = p[0];
            it.Ov = p.Length > 1 && p[1] == "1";
            cblList.Items.Add(it);
            if (keep.Contains(it.Name)) cblList.SetSelected(cblList.Items.Count - 1, true);
        }
        if (top < cblList.Items.Count) cblList.TopIndex = top;
        cblList.EndUpdate();
        cblFilling = false;
        SetBtnEnabled(cblGenBtn, cblList.Items.Count >= 2);
    }

    public string CableSelNames()
    {
        List<string> l = new List<string>();
        foreach (object o in cblList.SelectedItems) l.Add(((CableItem)o).Name);
        return string.Join("\n", l.ToArray());
    }

    public string CableNames()
    {
        List<string> l = new List<string>();
        foreach (object o in cblList.Items) l.Add(((CableItem)o).Name);
        return string.Join("\n", l.ToArray());
    }

    // data: "anahtar=değer=bayrak;..." bayrak 0 rotadan, 1 noktaya özel, 2 seçili noktalarda farklı
    public void CableShow(string data, string label, bool pointMode)
    {
        suppressNotify = true;
        foreach (string part in data.Split(new char[] { ';' }, StringSplitOptions.RemoveEmptyEntries))
        {
            string[] kv = part.Split('=');
            if (kv.Length < 3) continue;
            string k = kv[0], v = kv[1];
            int fl, iv;
            int.TryParse(kv[2], out fl);
            TextBox tb;
            if (texts.TryGetValue(k, out tb))
            {
                if (tb.Text != v) tb.Text = v;
                tb.ForeColor = (pointMode && cblDots.ContainsKey(k) && fl == 0) ? cMuted : cText;
            }
            else if (segLabels.ContainsKey(k) && int.TryParse(v, out iv)) SegSelect(k, iv);
            else if (toggles.ContainsKey(k)) SetToggle(k, v == "1");
            Label dot;
            if (cblDots.TryGetValue(k, out dot))
            {
                dot.Visible = pointMode && fl > 0;
                dot.ForeColor = fl == 2 ? cWarn : cAccent;
            }
        }
        cblEditLbl.Text = label;
        cblEditLbl.ForeColor = pointMode ? cAccentHover : cMuted;
        suppressNotify = false;
    }

    // ================= Spline Array (9. sayfa) =================
    // RailClone benzeri katmanlı dizi. Katmanlar burada (C#) tutulur; MAXScript tanımı SaDef() ile okur:
    // "genel~katman~katman" (kayıt "anahtar:değer|..."). Sonuç objesi tanımı MT_ArrayDef'te saklar, SaApply geri yükler.
    // Katman kontrolleri ortak adlar kullanır (saH, saRW...): katman seçilince değerler kontrollere yüklenir,
    // kontrol değişince (ValueChanged -> SaStore) seçili katmana yazılır.
    const int SaPage = 9;

    class SaLayer
    {
        public bool Rail;
        public Dictionary<string, string> V;
    }

    readonly List<SaLayer> saLayers = new List<SaLayer>();
    int saCur = -1;
    bool saFilling;
    ListBox saList;
    Panel saLayerCard, saRailPnl, saPostPnl;
    Label saLayerHint, saPickObj, saPickAcc, saPickCObj, saPickShp, saPickSurf;
    string saSurfH = "", saSurfN = "";
    readonly Timer saMoveTimer = new Timer();

    static readonly string[] SaLayerKeys = { "saNm", "saOn", "saH", "saOff", "saId",
        "saProf", "saRW", "saRD", "saSides", "saTs", "saTe",
        "saDef", "saPW", "saPD", "saLen", "saFit", "saDrop", "saPlace", "saSp", "saClr", "saEnds", "saCorn", "saEven",
        "saAccE", "saAlign", "saRot", "saCDir", "saCRot" };
    static readonly string[] SaGlobalKeys = { "saDetail", "saCAng", "saProj", "saStep" };
    const int SaCardTop = 238;

    static Dictionary<string, string> SaDefaults(bool rail)
    {
        Dictionary<string, string> d = new Dictionary<string, string>();
        d["saNm"] = rail ? "Rail" : "Posts"; d["saOn"] = "1"; d["saH"] = rail ? "100.0cm" : "0.0cm"; d["saOff"] = "0.0cm"; d["saId"] = "1";
        if (rail)
        {
            d["saProf"] = "1"; d["saRW"] = "5.0cm"; d["saRD"] = "5.0cm"; d["saSides"] = "12";
            d["saTs"] = "0.0cm"; d["saTe"] = "0.0cm"; d["saShp"] = ""; d["saShpN"] = "";
        }
        else
        {
            d["saDef"] = "1"; d["saPW"] = "5.0cm"; d["saPD"] = "5.0cm"; d["saLen"] = "100.0cm"; d["saFit"] = "0"; d["saDrop"] = "0";
            d["saPlace"] = "1"; d["saSp"] = "100.0cm"; d["saClr"] = "0.0cm"; d["saEnds"] = "1"; d["saCorn"] = "1"; d["saEven"] = "1";
            d["saAccE"] = "0"; d["saAlign"] = "1"; d["saRot"] = "0"; d["saCDir"] = "1"; d["saCRot"] = "0";
            d["saObj"] = ""; d["saObjN"] = ""; d["saAcc"] = ""; d["saAccN"] = ""; d["saCObj"] = ""; d["saCObjN"] = "";
        }
        return d;
    }

    static SaLayer SaNew(bool rail, string name, params string[] kv)
    {
        SaLayer L = new SaLayer();
        L.Rail = rail;
        L.V = SaDefaults(rail);
        L.V["saNm"] = name;
        for (int i = 0; i + 1 < kv.Length; i += 2) L.V[kv[i]] = kv[i + 1];
        return L;
    }

    void BuildSaPage()
    {
        Panel pg = NewPage(SaPage);
        Section(pg, "Layers");

        // --- Katman listesi ---
        Panel c = Card(pg, 1, "Layers", "Built in list order (Fill uses the posts above it)", 470);
        Panel lbg = Pnl(c, 16, 62, 273, 226, cInput, 8);
        saList = new ListBox();
        saList.BorderStyle = BorderStyle.None;
        saList.BackColor = cInput;
        saList.ForeColor = cText;
        saList.Font = PxFont("Segoe UI", 9f);
        saList.IntegralHeight = false;
        saList.DrawMode = DrawMode.OwnerDrawFixed;
        saList.ItemHeight = 36;
        saList.SetBounds(4, 4, 265, 218);
        saList.DrawItem += DrawSaItem;
        saList.SelectedIndexChanged += delegate { if (!saFilling) SaSelect(saList.SelectedIndex); };
        saList.KeyDown += delegate (object s, KeyEventArgs e) { if (e.KeyCode == Keys.Delete) { e.Handled = true; SaDelete(); } };
        HookFocus(saList);
        lbg.Controls.Add(saList);

        Label b = Btn(c, "+ Rail", 16, 298, 86, 32, null, false);
        b.Click += delegate { SaAdd(true); };
        tips.SetToolTip(b, "Horizontal part swept along the path (handrail, bottom rail...).");
        b = Btn(c, "+ Posts", 109, 298, 86, 32, null, false);
        b.Click += delegate { SaAdd(false); };
        tips.SetToolTip(b, "Object repeated along the path (posts, balusters, lamps...).");
        b = Btn(c, "Delete", 203, 298, 86, 32, null, false);
        b.Click += delegate { SaDelete(); };
        b = Btn(c, "▲  Up", 16, 338, 86, 32, null, false);
        b.Click += delegate { SaMove(-1); };
        b = Btn(c, "▼  Down", 109, 338, 86, 32, null, false);
        b.Click += delegate { SaMove(1); };
        b = Btn(c, "Duplicate", 203, 338, 86, 32, null, false);
        b.Click += delegate { SaDuplicate(); };
        b = Btn(c, "Railing Preset", 16, 378, 132, 32, null, false);
        b.Click += delegate { SaPreset(true); SetStatus("Spline Array  ·  Railing preset: posts, balusters, top and bottom rail.", 1); };
        tips.SetToolTip(b, "Replaces the layers with a ready railing: posts at ends / corners / every 150cm,\n" +
            "balusters filling between them, a top rail and a bottom rail.");
        b = Btn(c, "Clear All", 157, 378, 132, 32, null, false);
        b.Click += delegate { saLayers.Clear(); SaRefreshList(-1); LiveTrigger("saLayers"); };
        Lbl(c, "Select a spline and press Generate. Stairs: turn on\nProject onto surface, and Drop to surface on balusters.",
            16, 418, 273, 40, 8f, false, cMuted, ContentAlignment.TopLeft, null);

        // --- Yol ve üretim (bütün katmanlar) ---
        c = Card(pg, 1, "Path & Generate", "Shared by all layers", 412);
        TileNum(c, 62, "Curve detail", "saDetail", 8, 1, 32, "Steps per curved spline segment. Straight segments are never split.");
        TileNum(c, 98, "Corner angle °", "saCAng", 5, 1, 90,
            "Turns sharper than this are corners (corner posts, hard edges). Slope changes count too:\n" +
            "the start and end of a stair run get a corner post. Points closer than 1cm (broken\n" +
            "splines meeting) are one corner with one corner part.");
        Toggle(c, 16, 134, 273, "saProj", "Project path onto surface below", false);
        foreach (Control ch in c.Controls)
            if (ch is Label && ((Label)ch).Text == "Project path onto surface below")
                tips.SetToolTip(ch, "The path is dropped onto the geometry below it (ramps, stairs, terrain).\n" +
                    "Draw the path flat in the Top view over the stairs.");
        TileRow(c, 166, "Step smoothing", "saStep", "25.0cm",
            "With projection: steps are smoothed into the line over the step noses. Use a bit more than\n" +
            "the riser height (e.g. 25cm). 0 = follow the surface exactly (ramps, terrain).");
        Muted(c, "Surface", 16, 202, 80, 28);
        saPickSurf = Btn(c, "All objects", 100, 202, 160, 28, "saPickSurf", false);
        tips.SetToolTip(saPickSurf, "Object used by Project / Drop to surface. Not picked: any visible object below.");
        SaClearBtn(c, 202, "saSurf");
        LiveToggle(c, 240, "saLive", "Rebuilds the selected array as you change settings, and updates arrays when their path is edited.");
        Label ld = Btn(c, "Load from Selected", 16, 278, 132, 32, "saLoad", false);
        tips.SetToolTip(ld, "Puts the layers of the selected array back into the panel. Changes then update that array.");
        Label rl = Btn(c, "Release Selected", 157, 278, 132, 32, "saRelease", false);
        tips.SetToolTip(rl, "Unlinks the selected arrays: they become normal objects, the path no longer changes them.");
        Btn(c, "Generate Array", 16, 320, 273, 40, "saGen", true);
        Lbl(c, "Result: <path>_Array, one mesh. Material IDs per layer.", 16, 368, 273, 30, 8f, false, cMuted, ContentAlignment.TopLeft, null);

        // --- Seçili katman ---
        c = Card(pg, 2, "Layer", "Settings of the selected layer", 500);
        saLayerCard = c;
        saLayerHint = Lbl(c, "", 16, 36, 280, 18, 8.5f, false, cAccentHover, ContentAlignment.MiddleLeft, null);
        Muted(c, "Name", 16, 62, 130, 28);
        Txt(c, 157, 62, 132, "saNm");
        Toggle(c, 16, 98, 273, "saOn", "Enabled", true);
        TileRow(c, 130, "Height", "saH", "0.0cm",
            "Vertical distance from the path. Rail: centre of the profile. Posts: bottom of the part.");
        TileRow(c, 166, "Side offset", "saOff", "0.0cm", "Horizontal shift to the right of the path direction (negative = left).");
        TileNum(c, 202, "Material ID", "saId", 1, 0, 99, "Material ID of this layer. 0 = keep the picked object's own IDs.");

        // Rail ayarları
        c = Pnl(saLayerCard, 0, SaCardTop, CardW, 254, cCard, 0);
        saRailPnl = c;
        Muted(c, "Profile", 16, 0, 80, 30);
        Segment(c, 100, 0, 189, "saProf", new string[] { "Rect", "Round", "Shape" }, 1);
        TileRow(c, 38, "Width / Diameter", "saRW", "5.0cm", "Rect: width. Round: diameter.");
        TileRow(c, 74, "Thickness", "saRD", "5.0cm", "Rect: height of the profile.");
        TileNum(c, 110, "Round sides", "saSides", 12, 3, 64, "Sides of the round profile.");
        Muted(c, "Shape", 16, 146, 80, 28);
        saPickShp = Btn(c, "Pick shape...", 100, 146, 160, 28, "saPickShp", false);
        tips.SetToolTip(saPickShp, "Profile = a closed spline (first spline). Drawn in its local XY, placed by its pivot.\n" +
            "Local X goes to the right of the path, Y up.");
        SaClearBtn(c, 146, "saShp");
        TileRow(c, 182, "Trim start", "saTs", "0.0cm", "Shortens the rail at the start of an open path.");
        TileRow(c, 218, "Trim end", "saTe", "0.0cm", "Shortens the rail at the end of an open path.");

        // Posts ayarları
        c = Pnl(saLayerCard, 0, SaCardTop, CardW, 700, cCard, 0);
        saPostPnl = c;
        Muted(c, "Object", 16, 0, 80, 28);
        saPickObj = Btn(c, "Default part", 100, 0, 160, 28, "saPickObj", false);
        tips.SetToolTip(saPickObj, "Part placed between the corners. It stands on its bottom, its local X follows the path.\n" +
            "Not picked: a box / cylinder with the size below.");
        SaClearBtn(c, 0, "saObj");
        Muted(c, "Default", 16, 36, 80, 30);
        Segment(c, 100, 36, 189, "saDef", new string[] { "Box", "Cylinder" }, 1);
        TileRow(c, 74, "Width / Diameter", "saPW", "5.0cm", "Default part width (cylinder: diameter).");
        TileRow(c, 110, "Depth", "saPD", "5.0cm", "Default box depth.");
        TileRow(c, 146, "Height", "saLen", "100.0cm", "Default part height (and the target height for Stretch / Drop).");
        Toggle(c, 16, 180, 273, "saFit", "Stretch picked object to Height", false);
        Toggle(c, 16, 208, 273, "saDrop", "Drop to surface (stairs)", false);
        foreach (Control ch in c.Controls)
            if (ch is Label && ((Label)ch).Text == "Drop to surface (stairs)")
                tips.SetToolTip(ch, "The bottom goes down to the surface below (each step), the top stays at\n" +
                    "path + Height + part height: balusters reach the handrail on every step.");
        Muted(c, "Place", 16, 242, 80, 30);
        Segment(c, 100, 242, 189, "saPlace", new string[] { "Spacing", "Fill", "None" }, 1);
        foreach (Label sl in segLabels["saPlace"])
            tips.SetToolTip(sl, "Spacing: along each run between corners / ends (never on them).\n" +
                "Fill: between the posts of the layers above (balusters).\nNone: only the corner parts.");
        TileRow(c, 280, "Spacing", "saSp", "100.0cm", "Distance between parts.");
        TileRow(c, 316, "Clearance", "saClr", "0.0cm", "Keeps parts this far away from the span ends (posts, corners).");
        Toggle(c, 16, 350, 273, "saEven", "Even spacing (fit each span)", true);
        TileNum(c, 384, "Rotation °", "saRot", 0, 0, 359, "Extra turn of the parts between the corners around their vertical axis.\n" +
            "Corner parts have their own rotation below.");
        Muted(c, "Align", 16, 420, 80, 30);
        Segment(c, 100, 420, 189, "saAlign", new string[] { "Upright", "Follow slope" }, 1);
        foreach (Label sl in segLabels["saAlign"])
            tips.SetToolTip(sl, "Parts between the corners: Upright (default) or tilted with the slope.\nCorner parts always stand upright.");

        // Köşe / uç parçası (ayrı obje, ayrı yön ve dönüş)
        Lbl(c, "CORNERS & ENDS", 16, 462, 273, 18, 8f, true, cMuted, ContentAlignment.MiddleLeft, null);
        Muted(c, "Corner obj.", 16, 486, 80, 28);
        saPickCObj = Btn(c, "Same as Object", 100, 486, 160, 28, "saPickCObj", false);
        tips.SetToolTip(saPickCObj, "Part placed only on corners (and on open ends if At ends is on), e.g. a thick corner post.\n" +
            "Not picked: the Object above.");
        SaClearBtn(c, 486, "saCObj");
        Toggle(c, 16, 520, 130, "saEnds", "At ends", true);
        Toggle(c, 157, 520, 132, "saCorn", "At corners", true);
        Muted(c, "Facing", 16, 554, 80, 30);
        Segment(c, 100, 554, 189, "saCDir", new string[] { "Incoming", "Bisector", "World" }, 1);
        foreach (Label sl in segLabels["saCDir"])
            tips.SetToolTip(sl, "Incoming: turned to the run coming in (a square post fits both runs at 90°).\n" +
                "Bisector: halfway between the two runs.  World: world X axis.\nCorner parts always stand upright.");
        TileNum(c, 592, "Corner rotation °", "saCRot", 0, 0, 359, "Extra turn of the corner parts only.");
        Muted(c, "Accent", 16, 630, 80, 28);
        saPickAcc = Btn(c, "Pick object...", 100, 630, 160, 28, "saPickAcc", false);
        tips.SetToolTip(saPickAcc, "A different part that replaces every Nth part between the corners (decorative baluster, lamp...).");
        SaClearBtn(c, 630, "saAcc");
        TileNum(c, 666, "Accent every Nth", "saAccE", 0, 0, 999, "Every Nth part becomes the accent object (0 = off).");

        saMoveTimer.Interval = 250;
        saMoveTimer.Tick += delegate
        {
            if (Control.MouseButtons != MouseButtons.None) return;   // hâlâ sürükleniyor
            saMoveTimer.Stop();
            if (IsDisposed) return;
            if (execDepth > 0) { saMoveTimer.Start(); return; }
            Exec("MT_UIAction \"saMovedLive\"");
        };
        SaPreset(false);   // açılışta Live tetiklenmez (seçili sonucu presetle ezmesin)
    }

    // Seçili objeyi temizleyen küçük × butonu
    void SaClearBtn(Panel c, int y, string key)
    {
        Label x = Btn(c, "×", 265, y, 24, 28, null, false);
        tips.SetToolTip(x, "Clear");
        x.Click += delegate { if (execDepth == 0) SaSetObj(key, "", ""); };
    }

    void DrawSaItem(object sender, DrawItemEventArgs e)
    {
        if (e.Index < 0 || e.Index >= saLayers.Count) return;
        SaLayer L = saLayers[e.Index];
        bool sel = (e.State & DrawItemState.Selected) != 0;
        bool on = SaV(L, "saOn") == "1";
        using (SolidBrush bg = new SolidBrush(sel ? cNavActive : cInput))
            e.Graphics.FillRectangle(bg, e.Bounds);
        if (sel)
            using (SolidBrush ac = new SolidBrush(cAccent))
                e.Graphics.FillRectangle(ac, e.Bounds.X, e.Bounds.Y + 5, 3, e.Bounds.Height - 10);
        Rectangle ib = new Rectangle(e.Bounds.X + 10, e.Bounds.Y + 9, 18, 18);
        using (Pen pen = new Pen(on ? cAccent : cFaint, 3f))
        {
            if (L.Rail) { e.Graphics.DrawLine(pen, ib.Left, ib.Top + 6, ib.Right, ib.Top + 6); e.Graphics.DrawLine(pen, ib.Left, ib.Bottom - 4, ib.Right, ib.Bottom - 4); }
            else { e.Graphics.DrawLine(pen, ib.Left + 4, ib.Top, ib.Left + 4, ib.Bottom); e.Graphics.DrawLine(pen, ib.Right - 4, ib.Top, ib.Right - 4, ib.Bottom); }
        }
        Color tc = !on ? cFaint : sel ? Color.White : cText;
        TextRenderer.DrawText(e.Graphics, SaV(L, "saNm"), saList.Font,
            new Rectangle(e.Bounds.X + 36, e.Bounds.Y + 2, e.Bounds.Width - 40, 18), tc,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
        using (Font sf = PxFont("Segoe UI", 7.5f))
            TextRenderer.DrawText(e.Graphics, SaSummary(L), sf,
                new Rectangle(e.Bounds.X + 36, e.Bounds.Y + 18, e.Bounds.Width - 40, 16), on ? cMuted : cFaint,
                TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
    }

    static string SaV(SaLayer L, string k)
    {
        string v;
        return L.V.TryGetValue(k, out v) ? v : "";
    }

    static string SaSummary(SaLayer L)
    {
        if (L.Rail)
        {
            string p = SaV(L, "saProf");
            string prof = p == "2" ? "Round Ø" + SaV(L, "saRW")
                        : p == "3" ? "Shape " + (SaV(L, "saShpN") == "" ? "(not picked)" : SaV(L, "saShpN"))
                        : "Rect " + SaV(L, "saRW") + " × " + SaV(L, "saRD");
            return prof + "  ·  h " + SaV(L, "saH");
        }
        string pl = SaV(L, "saPlace");
        string where = pl == "2" ? "Fill " + SaV(L, "saSp") : pl == "3" ? "Ends / corners" : "Every " + SaV(L, "saSp");
        string obj = SaV(L, "saObjN");
        if (obj == "") obj = SaV(L, "saDef") == "2" ? "Cylinder" : "Box";
        return where + "  ·  " + obj + (SaV(L, "saDrop") == "1" ? "  ·  drop" : "");
    }

    void SaRefreshList(int sel)
    {
        saFilling = true;
        saList.BeginUpdate();
        saList.Items.Clear();
        for (int i = 0; i < saLayers.Count; i++) saList.Items.Add(i);
        if (sel >= saLayers.Count) sel = saLayers.Count - 1;
        if (sel >= 0) saList.SelectedIndex = sel;
        saList.EndUpdate();
        saFilling = false;
        saCur = sel;
        SaLoadPanel();
    }

    void SaSelect(int i)
    {
        saCur = (i >= 0 && i < saLayers.Count) ? i : -1;
        SaLoadPanel();
    }

    // Seçili katmanın değerlerini kontrollere yükler, türüne göre alt paneli gösterir
    void SaLoadPanel()
    {
        bool has = saCur >= 0 && saCur < saLayers.Count;
        foreach (Control ch in saLayerCard.Controls)
            if (ch != saRailPnl && ch != saPostPnl && ch.Top >= 60) ch.Visible = has;
        saRailPnl.Visible = has && saLayers[saCur].Rail;
        saPostPnl.Visible = has && !saLayers[saCur].Rail;
        int h = !has ? 100 : SaCardTop + (saLayers[saCur].Rail ? saRailPnl.Height : saPostPnl.Height) + 8;
        if (saLayerCard.Height != h)
        {
            saLayerCard.Height = h;
            Round(saLayerCard, 12);
            LayoutCards(SaPage - 1);
        }
        if (!has)
        {
            saLayerHint.Text = "Add a layer (or press Railing Preset).";
            return;
        }
        SaLayer L = saLayers[saCur];
        saLayerHint.Text = (L.Rail ? "Rail" : "Posts") + "  ·  layer " + (saCur + 1) + " of " + saLayers.Count;
        suppressNotify = true;
        foreach (string k in SaLayerKeys)
        {
            string v;
            if (L.V.TryGetValue(k, out v)) SetPanelValue(k, v);
        }
        suppressNotify = false;
        SaShowObjs();
    }

    void SaShowObjs()
    {
        bool has = saCur >= 0 && saCur < saLayers.Count;
        string o = has ? SaV(saLayers[saCur], "saObjN") : "";
        string a = has ? SaV(saLayers[saCur], "saAccN") : "";
        string co = has ? SaV(saLayers[saCur], "saCObjN") : "";
        saPickCObj.Text = co == "" ? "Same as Object" : co;
        string s = has ? SaV(saLayers[saCur], "saShpN") : "";
        saPickObj.Text = o == "" ? "Default part" : o;
        saPickAcc.Text = a == "" ? "Pick object..." : a;
        saPickShp.Text = s == "" ? "Pick shape..." : s;
        saPickSurf.Text = saSurfN == "" ? "All objects" : saSurfN;
    }

    // Kontrol değişti: seçili katmana yaz
    void SaStore(string name)
    {
        if (saCur < 0 || saCur >= saLayers.Count || Array.IndexOf(SaLayerKeys, name) < 0) return;
        saLayers[saCur].V[name] = ValueOf(name);
        saList.Invalidate();
    }

    void SaAdd(bool rail)
    {
        CommitEdit();
        int n = 1;
        foreach (SaLayer x in saLayers) if (x.Rail == rail) n++;
        SaLayer L = SaNew(rail, (rail ? "Rail " : "Posts ") + n);
        int at = saCur >= 0 ? saCur + 1 : saLayers.Count;
        saLayers.Insert(at, L);
        SaRefreshList(at);
        LiveTrigger("saLayers");
    }

    void SaDelete()
    {
        if (saCur < 0 || saCur >= saLayers.Count) return;
        saLayers.RemoveAt(saCur);
        SaRefreshList(Math.Min(saCur, saLayers.Count - 1));
        LiveTrigger("saLayers");
    }

    void SaDuplicate()
    {
        if (saCur < 0 || saCur >= saLayers.Count) return;
        CommitEdit();
        SaLayer src = saLayers[saCur];
        SaLayer L = new SaLayer();
        L.Rail = src.Rail;
        L.V = new Dictionary<string, string>(src.V);
        L.V["saNm"] = SaV(src, "saNm") + " copy";
        saLayers.Insert(saCur + 1, L);
        SaRefreshList(saCur + 1);
        LiveTrigger("saLayers");
    }

    void SaMove(int dir)
    {
        int j = saCur + dir;
        if (saCur < 0 || j < 0 || j >= saLayers.Count) return;
        CommitEdit();
        SaLayer t = saLayers[saCur];
        saLayers[saCur] = saLayers[j];
        saLayers[j] = t;
        SaRefreshList(j);
        LiveTrigger("saLayers");
    }

    // Hazır korkuluk: dikmeler (uç / köşe / 150cm), aralarını dolduran çubuklar, üst ve alt küpeşte
    void SaPreset(bool live)
    {
        CommitEdit();
        saLayers.Clear();
        saLayers.Add(SaNew(false, "Posts", "saPW", "6.0cm", "saPD", "6.0cm", "saLen", "100.0cm", "saSp", "150.0cm", "saId", "1"));
        saLayers.Add(SaNew(false, "Balusters", "saPW", "2.0cm", "saPD", "2.0cm", "saH", "10.0cm", "saLen", "86.0cm",
            "saPlace", "2", "saSp", "12.0cm", "saEnds", "0", "saCorn", "0", "saId", "2"));
        saLayers.Add(SaNew(true, "Top rail", "saRW", "6.0cm", "saRD", "4.0cm", "saH", "98.0cm", "saId", "3"));
        saLayers.Add(SaNew(true, "Bottom rail", "saRW", "4.0cm", "saRD", "4.0cm", "saH", "10.0cm", "saId", "3"));
        SaRefreshList(0);
        if (live) LiveTrigger("saLayers");
    }

    static string SaClean(string s)
    {
        return (s ?? "").Replace("~", "").Replace("|", "").Replace(":", "").Replace("=", "").Replace("\"", "")
                        .Replace("\\", "").Replace("\r", "").Replace("\n", "");
    }

    // ----- MAXScript'in çağırdıkları -----
    public string SaDef()
    {
        List<string> recs = new List<string>();
        List<string> g = new List<string>();
        foreach (string k in SaGlobalKeys) g.Add(k + ":" + SaClean(ValueOf(k)));
        g.Add("saSurf:" + SaClean(saSurfH));
        g.Add("saSurfN:" + SaClean(saSurfN));
        recs.Add(string.Join("|", g.ToArray()));
        foreach (SaLayer L in saLayers)
        {
            List<string> f = new List<string>();
            f.Add("t:" + (L.Rail ? "rail" : "post"));
            foreach (KeyValuePair<string, string> kv in L.V) f.Add(kv.Key + ":" + SaClean(kv.Value));
            recs.Add(string.Join("|", f.ToArray()));
        }
        return string.Join("~", recs.ToArray());
    }

    // Kayıtlı tanımı panele yükler (Live tetiklenmez); katman sayısını döndürür
    public int SaApply(string def)
    {
        if (string.IsNullOrEmpty(def)) return 0;
        string[] recs = def.Split('~');
        saLayers.Clear();
        suppressNotify = true;
        for (int r = 0; r < recs.Length; r++)
        {
            Dictionary<string, string> d = new Dictionary<string, string>();
            foreach (string p in recs[r].Split('|'))
            {
                int i = p.IndexOf(':');
                if (i > 0) d[p.Substring(0, i)] = p.Substring(i + 1);
            }
            if (r == 0)
            {
                foreach (KeyValuePair<string, string> kv in d)
                {
                    if (kv.Key == "saSurf") saSurfH = kv.Value;
                    else if (kv.Key == "saSurfN") saSurfN = kv.Value;
                    else if (Array.IndexOf(SaGlobalKeys, kv.Key) >= 0) SetPanelValue(kv.Key, kv.Value);
                }
                continue;
            }
            string t;
            d.TryGetValue("t", out t);
            SaLayer L = new SaLayer();
            L.Rail = t == "rail";
            L.V = SaDefaults(L.Rail);
            foreach (KeyValuePair<string, string> kv in d) if (kv.Key != "t") L.V[kv.Key] = kv.Value;
            saLayers.Add(L);
        }
        suppressNotify = false;
        SaRefreshList(saLayers.Count > 0 ? 0 : -1);
        liveTimer.Stop();
        return saLayers.Count;
    }

    // Seçilen obje: key saObj / saAcc / saCObj / saShp (seçili katman) ya da saSurf (genel); handle "" = temizle
    public void SaSetObj(string key, string handle, string name)
    {
        name = SaClean(name);
        if (key == "saSurf") { saSurfH = handle; saSurfN = name; }
        else if (saCur >= 0 && saCur < saLayers.Count)
        {
            saLayers[saCur].V[key] = handle;
            saLayers[saCur].V[key + "N"] = name;
            if (key == "saShp" && handle != "") { saLayers[saCur].V["saProf"] = "3"; SegSelect("saProf", 3); }
            saList.Invalidate();
        }
        SaShowObjs();
        LiveTrigger(key);
    }

    // Yol düzenlendi (MAXScript change handler): fare bırakılınca bir kez güncelle
    public void SaPathMoved()
    {
        int on;
        if (!states.TryGetValue("saLive", out on) || on != 1) return;
        saMoveTimer.Stop();
        saMoveTimer.Start();
    }

    void ShowPage(int i)
    {
        for (int k = 1; k <= PageCount; k++)
        {
            if (pages[k - 1] != null) pages[k - 1].Visible = (k == i);
            AnimColor(navs[k - 1], k == i ? cNavActive : cSide);
            navTxt[k - 1].ForeColor = k == i ? cText : cMuted;
            navIco[k - 1].ForeColor = k == i ? cAccent : cMuted;
        }
        page = i;
        ActiveControl = null;
        title.Text = PageInfo[i - 1][0];
        subtitle.Text = PageInfo[i - 1][1];
        LayoutNav();
        AnimTop(indicator, navs[i - 1].Top + 10);
        if (i == CablePage) CableRefreshLater();
    }

    // ================= Kontroller =================
    // Yazı tipleri piksel cinsinden: Windows ölçekleme (125% / 150%) yazıları büyütüp sabit boyutlu kutulardan
    // taşırmasın. Boyut 96 DPI'daki punto karşılığıdır (9 pt = 12 px), yani %100'deki görünüm aynen korunur.
    static Font PxFont(string family, float pt) { return PxFont(family, pt, FontStyle.Regular); }
    static Font PxFont(string family, float pt, FontStyle style) { return new Font(family, pt * 96f / 72f, style, GraphicsUnit.Pixel); }

    static void Round(Control c, int r)
    {
        int w = c.Width, h = c.Height, d = r * 2;
        if (d <= 0 || w <= 0 || h <= 0) return;
        using (GraphicsPath gp = new GraphicsPath())
        {
            gp.AddArc(0, 0, d, d, 180, 90);
            gp.AddArc(w - d, 0, d, d, 270, 90);
            gp.AddArc(w - d, h - d, d, d, 0, 90);
            gp.AddArc(0, h - d, d, d, 90, 90);
            gp.CloseFigure();
            c.Region = new Region(gp);
        }
    }

    static Panel Pnl(Control par, int x, int y, int w, int h, Color col, int radius)
    {
        Panel p = new Panel();
        p.SetBounds(x, y, w, h);
        p.BackColor = col;
        if (radius > 0) Round(p, radius);
        par.Controls.Add(p);
        return p;
    }

    static Label Lbl(Control par, string txt, int x, int y, int w, int h, float size, bool bold, Color col, ContentAlignment align, string family)
    {
        Label l = new Label();
        l.AutoSize = false;
        l.UseMnemonic = false;
        l.SetBounds(x, y, w, h);
        l.Text = txt;
        l.Font = PxFont(family ?? "Segoe UI", size, bold ? FontStyle.Bold : FontStyle.Regular);
        l.ForeColor = col;
        l.BackColor = Color.Transparent;
        l.TextAlign = align;
        par.Controls.Add(l);
        return l;
    }

    static Label Muted(Control par, string txt, int x, int y, int w, int h)
    {
        return Lbl(par, txt, x, y, w, h, 9f, false, cMuted, ContentAlignment.MiddleLeft, null);
    }

    void Drag(Control c)
    {
        c.MouseDown += delegate (object s, MouseEventArgs e)
        {
            if (e.Button != MouseButtons.Left) return;
            dragging = true;
            dragOff = new Point(Cursor.Position.X - Left, Cursor.Position.Y - Top);
        };
        c.MouseMove += delegate (object s, MouseEventArgs e)
        {
            if (dragging) Location = new Point(Cursor.Position.X - dragOff.X, Cursor.Position.Y - dragOff.Y);
        };
        c.MouseUp += delegate { dragging = false; };
    }

    // action null ise buton yalnızca C# tarafında işlenir (Click ayrıca bağlanır)
    Label Btn(Control par, string txt, int x, int y, int w, int h, string action, bool primary)
    {
        Label b = Lbl(par, txt, x, y, w, h, 9f, primary, primary ? Color.White : cText, ContentAlignment.MiddleCenter, null);
        Color baseC = primary ? cAccent : cBtn;
        Color hoverC = primary ? cAccentHover : cBtnHover;
        Color pressC = primary ? cAccentPress : cBtnPress;
        b.BackColor = baseC;
        b.Cursor = Cursors.Hand;
        b.Tag = primary;
        Round(b, 7);
        b.MouseEnter += delegate { if (!disabledBtns.Contains(b)) AnimColor(b, hoverC); };
        b.MouseLeave += delegate { if (!disabledBtns.Contains(b)) AnimColor(b, baseC); };
        b.MouseDown += delegate { if (!disabledBtns.Contains(b)) { colorTo.Remove(b); b.BackColor = pressC; } };
        b.MouseUp += delegate { if (!disabledBtns.Contains(b)) AnimColor(b, hoverC); };
        if (action != null)
            b.Click += delegate
            {
                if (execDepth > 0 || disabledBtns.Contains(b)) return;
                SetProgress(0);
                Exec("MT_UIAction \"" + action + "\"");
            };
        return b;
    }

    readonly List<Label> disabledBtns = new List<Label>();

    void SetBtnEnabled(Label b, bool en)
    {
        bool primary = (b.Tag is bool) && (bool)b.Tag;
        disabledBtns.Remove(b);
        if (!en) disabledBtns.Add(b);
        colorTo.Remove(b);
        b.BackColor = en ? (primary ? cAccent : cBtn) : cBtnPress;
        b.ForeColor = en ? (primary ? Color.White : cText) : cFaint;
        b.Cursor = en ? Cursors.Hand : Cursors.Default;
    }

    // ----- Değer değişikliği bildirimi (yalnızca notify kümesindeki adlar MAXScript'e gönderilir) -----
    readonly List<string> notify = new List<string>();
    bool suppressNotify;

    string ValueOf(string name)
    {
        if (limits.ContainsKey(name)) return GetInt(name).ToString();
        TextBox tb;
        if (texts.TryGetValue(name, out tb)) return tb.Text.Replace("\"", "").Replace("\\", "").Replace(";", "").Replace("=", "").Trim();
        int s;
        return states.TryGetValue(name, out s) ? s.ToString() : "";
    }

    void ValueChanged(string name)
    {
        // Spline Array katman değeri seçili katmana yazılır (MAXScript çalışırken de: Generate'e basınca onaylanan kutu)
        if (!suppressNotify && name.StartsWith("sa")) SaStore(name);
        if (suppressNotify || execDepth > 0) return;
        if (notify.Contains(name))
        {
            cblArgs[0] = name;
            cblArgs[1] = ValueOf(name);
            Exec("MT_UIAction \"cblSet\"");
        }
        LiveTrigger(name);
    }

    // ----- Live update: değer değişince ilgili üretici, kısa bir beklemeden sonra kendiliğinden yeniden çalışır -----
    readonly Timer liveTimer = new Timer();
    string liveAction;

    void LiveTrigger(string name)
    {
        if (name.EndsWith("Live")) return;
        string tg = null, act = null;
        if (name.StartsWith("tl")) { tg = "tlLive"; act = "tlGen"; }
        else if (name.StartsWith("uvw")) { tg = "uvwLive"; act = "uvwApply"; }
        else if (name.StartsWith("lod")) { tg = "lodLive"; act = "lod"; }
        else if (name.StartsWith("col")) { tg = "colLive"; act = "col"; }
        else if (name.StartsWith("sa")) { tg = "saLive"; act = "saGen"; }
        else if (notify.Contains(name)) { tg = "cblLive"; act = "cblGen"; }
        int on;
        if (tg == null || !states.TryGetValue(tg, out on) || on != 1) return;
        liveAction = act;
        liveTimer.Stop();
        liveTimer.Start();   // arka arkaya değişikliklerde yalnızca sonuncusundan sonra bir kez
    }

    void OnLiveTick(object sender, EventArgs e)
    {
        liveTimer.Stop();
        if (IsDisposed || liveAction == null) return;
        if (execDepth > 0) { liveTimer.Start(); return; }   // başka bir komut sürüyorsa biraz sonra
        SetProgress(0);
        Exec("MT_UIAction \"" + liveAction + "Live\"");
    }

    // ----- Spinner: basılı tutup yukarı / aşağı çekerek değer değiştirme (Shift: 10 kat), tıklama: üst +1, alt -1 -----
    // begin(): sürükleme başında başlangıç değerini sakla; delta(adım): başlangıca göre adım sayısı
    void Spinner(Panel bg, int x, MethodInvokerEx begin, Action<int> delta)
    {
        Panel sp = Pnl(bg, x, 0, 22, 28, cInput, 0);
        sp.Cursor = Cursors.SizeNS;
        bool down = false, moved = false, hover = false;
        int y0 = 0, last = 0;
        sp.Paint += delegate (object o, PaintEventArgs e)
        {
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            using (SolidBrush b = new SolidBrush(hover || down ? cText : cMuted))
            {
                int cx = sp.Width / 2;
                e.Graphics.FillPolygon(b, new Point[] { new Point(cx - 4, 12), new Point(cx + 4, 12), new Point(cx, 7) });
                e.Graphics.FillPolygon(b, new Point[] { new Point(cx - 4, 16), new Point(cx + 4, 16), new Point(cx, 21) });
            }
        };
        sp.MouseEnter += delegate { hover = true; sp.Invalidate(); };
        sp.MouseLeave += delegate { hover = false; sp.Invalidate(); };
        sp.MouseDown += delegate (object o, MouseEventArgs e)
        {
            if (e.Button != MouseButtons.Left || execDepth > 0) return;
            CommitEdit();
            down = true; moved = false; last = 0;
            y0 = Cursor.Position.Y;
            begin();
            sp.Capture = true;
            sp.Invalidate();
        };
        sp.MouseMove += delegate
        {
            if (!down) return;
            int steps = (y0 - Cursor.Position.Y) / 4;
            if (steps == last) return;
            moved = true;
            last = steps;
            delta(steps * ((ModifierKeys & Keys.Shift) != 0 ? 10 : 1));
        };
        sp.MouseUp += delegate (object o, MouseEventArgs e)
        {
            if (!down) return;
            down = false;
            sp.Capture = false;
            if (!moved) delta(e.Y < 14 ? 1 : -1);
            sp.Invalidate();
        };
    }

    public delegate void MethodInvokerEx();

    // Ondalıklı kutular (uzunluk, derece) için spinner; adım değerin büyüklüğüne göre
    static readonly string[] FloatFields = { "tlLen", "tlWid", "tlGrout", "tlBevel", "tlHeight", "tlOffU", "tlOffV", "cThick",
                                             "tlRotJit", "tlTilt", "mtxRLvl", "mtxIor", "mtxGloss", "mtxBStr", "mtxTile", "chfAmt",
                                             "saH", "saOff", "saRW", "saRD", "saTs", "saTe", "saPW", "saPD", "saLen", "saSp", "saClr", "saStep" };
    // Üst sınırı olan ondalık kutular (0..1 oranlar)
    static readonly string[] UnitFields = { "mtxRLvl", "mtxGloss" };

    void FloatSpinner(Panel bg, TextBox t, string name)
    {
        double start = 0, step = 1;
        string unit = "";
        bool len = lenFields.Contains(name);
        bool allowNeg = name == "tlOffU" || name == "tlOffV" || name == "saH" || name == "saOff";
        Spinner(bg, bg.Width - 24, delegate
        {
            string s = (t.Text ?? "").Trim().Replace(',', '.');
            int i = 0;
            while (i < s.Length && "0123456789.-+".IndexOf(s[i]) >= 0) i++;
            if (!double.TryParse(s.Substring(0, i), System.Globalization.NumberStyles.Float,
                    System.Globalization.CultureInfo.InvariantCulture, out start)) start = 0;
            unit = s.Substring(i).Trim();
            if (len && unit.Length == 0) unit = "cm";
            double a = Math.Abs(start);
            step = a >= 10 ? 1 : a >= 1 ? 0.1 : 0.01;
        }, delegate (int steps)
        {
            double v = Math.Round(start + steps * step, 4);
            if (!allowNeg && v < 0) v = 0;
            if (Array.IndexOf(UnitFields, name) >= 0 && v > 1) v = 1;
            string txt = v.ToString("0.0##", System.Globalization.CultureInfo.InvariantCulture) + unit;
            if (t.Text == txt) return;
            t.Text = txt;
            ValueChanged(name);
        });
    }

    // Odaktaki metin kutusundan çıkar (LostFocus -> değer onaylanır)
    void CommitEdit()
    {
        if (ActiveControl is TextBox) ActiveControl = null;
    }

    // Odak almayan kontroller (etiket, panel, buton) tıklanınca metin kutusunu bırak
    void HookCommitOnClick(Control root)
    {
        foreach (Control c in root.Controls)
        {
            if (!(c is TextBox) && !(c is ListBox) && !(c is ComboBox))
                c.MouseDown += delegate { CommitEdit(); };
            HookCommitOnClick(c);
        }
    }

    // Birimli uzunluk kutuları (odaktan çıkınca biçimlenir)
    readonly List<string> lenFields = new List<string>(new string[] {
        "tlLen", "tlWid", "tlGrout", "tlBevel", "tlHeight", "tlOffU", "tlOffV", "cThick", "chfAmt",
        "saH", "saOff", "saRW", "saRD", "saTs", "saTe", "saPW", "saPD", "saLen", "saSp", "saClr", "saStep" });

    // "1" -> "1.0cm", "0,35 mm" -> "0.35mm"; sayı okunamazsa metin olduğu gibi kalır
    static string NormLen(string s)
    {
        string t = (s ?? "").Trim().Replace(',', '.');
        int i = 0;
        while (i < t.Length && "0123456789.-+".IndexOf(t[i]) >= 0) i++;
        double v;
        if (!double.TryParse(t.Substring(0, i), System.Globalization.NumberStyles.Float,
                System.Globalization.CultureInfo.InvariantCulture, out v)) return s;
        string unit = t.Substring(i).Trim();
        if (unit.Length == 0) unit = "cm";
        return v.ToString("0.0##", System.Globalization.CultureInfo.InvariantCulture) + unit;
    }

    // Metin kutusu: odaktan çıkınca ya da Enter'da, değer değiştiyse bildir
    void HookCommit(TextBox t, string name)
    {
        string before = null;
        t.GotFocus += delegate { before = t.Text; };
        t.LostFocus += delegate
        {
            // Uzunluk kutuları: "1" -> "1.0cm", "0,35" -> "0.35cm" (birim yazılmışsa korunur)
            if (lenFields.Contains(name))
            {
                string n = NormLen(t.Text);
                if (n != t.Text) t.Text = n;
            }
            if (before != null && t.Text != before) { before = null; ValueChanged(name); }
        };
        t.KeyDown += delegate (object s, KeyEventArgs e)
        {
            if (e.KeyCode == Keys.Enter) { e.SuppressKeyPress = true; ActiveControl = null; }
        };
    }

    TextBox Txt(Control par, int x, int y, int w, string name)
    {
        Panel bg = Pnl(par, x, y, w, 28, cInput, 6);
        TextBox t = new TextBox();
        t.BorderStyle = BorderStyle.None;
        t.BackColor = cInput;
        t.ForeColor = cText;
        t.Font = PxFont("Segoe UI", 9.5f);
        bool spin = Array.IndexOf(FloatFields, name) >= 0;
        t.SetBounds(9, 6, w - (spin ? 36 : 18), 18);
        HookFocus(t);
        HookCommit(t, name);
        bg.Controls.Add(t);
        texts[name] = t;
        if (spin) FloatSpinner(bg, t, name);
        return t;
    }

    static void HookFocus(Control t)
    {
        t.GotFocus += delegate { Exec("enableAccelerators = false"); };
        t.LostFocus += delegate { Exec("enableAccelerators = true"); };
    }

    void Num(Control par, int x, int y, string name, int val, int mn, int mx, int w)
    {
        Panel bg = Pnl(par, x, y, w, 28, cInput, 6);
        TextBox t = new TextBox();
        t.BorderStyle = BorderStyle.None;
        t.BackColor = cInput;
        t.ForeColor = cText;
        t.Font = PxFont("Segoe UI", 9.5f);
        t.TextAlign = HorizontalAlignment.Center;
        t.SetBounds(10, 6, w - 36, 18);
        t.Text = val.ToString();
        HookFocus(t);
        HookCommit(t, name);
        bg.Controls.Add(t);
        texts[name] = t;
        limits[name] = new int[] { mn, mx };
        // Max spinner'ı gibi: basılı tut + yukarı / aşağı çek
        int start = val;
        Spinner(bg, w - 24, delegate { start = GetInt(name); }, delegate (int steps)
        {
            int v = Math.Max(mn, Math.Min(mx, start + steps));
            if (t.Text == v.ToString()) return;
            t.Text = v.ToString();
            ValueChanged(name);
        });
    }

    // Hazır değer kutusu: seçilen değeri hedef metin kutusuna yazar
    void Combo(Control par, int x, int y, int w, string[] items, string target)
    {
        ComboBox c = new ComboBox();
        c.DropDownStyle = ComboBoxStyle.DropDownList;
        c.FlatStyle = FlatStyle.Flat;
        c.BackColor = cInput;
        c.ForeColor = cText;
        c.Font = PxFont("Segoe UI", 9f);
        c.SetBounds(x, y + 2, w, 24);
        c.DrawMode = DrawMode.OwnerDrawFixed;
        c.Items.AddRange(items);
        c.SelectedIndex = 0;
        c.DrawItem += delegate (object s, DrawItemEventArgs e)
        {
            if (e.Index < 0) return;
            e.DrawBackground();
            using (SolidBrush br = new SolidBrush(cText))
                e.Graphics.DrawString(c.Items[e.Index].ToString(), c.Font, br, e.Bounds.X + 4, e.Bounds.Y + 3);
        };
        c.SelectedIndexChanged += delegate
        {
            if (c.SelectedIndex > 0)
            {
                TextBox tb;
                if (texts.TryGetValue(target, out tb)) tb.Text = c.SelectedItem.ToString();
                c.SelectedIndex = 0;
            }
        };
        par.Controls.Add(c);
    }

    void Toggle(Control par, int x, int y, int w, string name, string txt, bool on)
    {
        Panel trk = Pnl(par, x, y + 4, 34, 18, on ? cAccent : cBtn, 9);
        Panel knob = Pnl(trk, on ? 18 : 2, 2, 14, 14, Color.White, 7);
        Label lbl = Lbl(par, txt, x + 44, y, w - 44, 26, 9f, false, cText, ContentAlignment.MiddleLeft, null);
        states[name] = on ? 1 : 0;
        toggles[name] = new Panel[] { trk, knob };
        foreach (Control c in new Control[] { trk, knob, lbl })
        {
            c.Cursor = Cursors.Hand;
            c.Click += delegate
            {
                SetToggle(name, states[name] == 0);
                ValueChanged(name);
            };
        }
    }

    void SetToggle(string name, bool on)
    {
        Panel[] tg;
        if (!toggles.TryGetValue(name, out tg)) return;
        states[name] = on ? 1 : 0;
        AnimLeft(tg[1], on ? 18 : 2);
        AnimColor(tg[0], on ? cAccent : cBtn);
    }

    void Segment(Control par, int x, int y, int w, string name, string[] labels, int sel)
    {
        int n = labels.Length;
        Panel bg = Pnl(par, x, y, w, 30, cInput, 7);
        int sw = (w - 4) / n;
        List<Label> list = new List<Label>();
        for (int i = 0; i < n; i++)
        {
            int idx = i + 1;
            Label s = Lbl(bg, labels[i], 2 + i * sw, 2, sw, 26, 8.5f, false, idx == sel ? Color.White : cMuted, ContentAlignment.MiddleCenter, null);
            s.BackColor = idx == sel ? cAccent : cInput;
            s.Cursor = Cursors.Hand;
            Round(s, 6);
            s.MouseEnter += delegate { if (states[name] != idx) AnimColor(s, cBtn); };
            s.MouseLeave += delegate { if (states[name] != idx) AnimColor(s, cInput); };
            s.Click += delegate
            {
                if (states[name] == idx) return;
                SegSelect(name, idx);
                ValueChanged(name);
            };
            list.Add(s);
        }
        segLabels[name] = list;
        states[name] = sel;
    }

    void SegSelect(string name, int idx)
    {
        List<Label> list = segLabels[name];
        if (idx < 1 || idx > list.Count) return;
        states[name] = idx;
        for (int i = 0; i < list.Count; i++)
        {
            bool on = (i + 1) == idx;
            AnimColor(list[i], on ? cAccent : cInput);
            list[i].ForeColor = on ? Color.White : cMuted;
        }
    }

    // Kart: başlık + açıklama; içerik y=62'den başlar. Sütun yüksekliği otomatik izlenir.
    // Kart yeri Relayout'ta hesaplanır; col = 2 sütunlu düzendeki tercih edilen sütun
    Panel Card(Panel pg, int col, string titleTxt, string sub, int h)
    {
        Panel c = Pnl(pg, 0, 0, CardW, h, cCard, 12);
        c.Tag = col;
        Pnl(c, 16, 17, 3, 16, cAccent, 1);
        Lbl(c, titleTxt, 26, 12, 265, 24, 10.5f, true, cText, ContentAlignment.MiddleLeft, null);
        Lbl(c, sub, 16, 36, 280, 18, 8.5f, false, cMuted, ContentAlignment.MiddleLeft, null);
        pageCards[buildingPage - 1].Add(c);
        return c;
    }

    // ================= Animasyon =================
    void AnimColor(Control c, Color to) { colorTo[c] = to; anim.Start(); }
    void AnimLeft(Control c, int to) { leftTo[c] = to; anim.Start(); }
    void AnimTop(Control c, int to) { topTo[c] = to; anim.Start(); }

    static int Step(int cur, int tgt)
    {
        int d = tgt - cur;
        if (Math.Abs(d) <= 1) return tgt;
        int s = (int)(d * 0.28);
        if (s == 0) s = d > 0 ? 1 : -1;
        return cur + s;
    }

    void OnAnimTick(object sender, EventArgs e)
    {
        if (IsDisposed) { anim.Stop(); return; }
        foreach (Control c in new List<Control>(colorTo.Keys))
        {
            Color cur = c.BackColor, t = colorTo[c];
            Color nc = Color.FromArgb(Step(cur.R, t.R), Step(cur.G, t.G), Step(cur.B, t.B));
            c.BackColor = nc;
            if (nc.R == t.R && nc.G == t.G && nc.B == t.B) colorTo.Remove(c);
        }
        foreach (Control c in new List<Control>(leftTo.Keys))
        {
            c.Left = Step(c.Left, leftTo[c]);
            if (c.Left == leftTo[c]) leftTo.Remove(c);
        }
        foreach (Control c in new List<Control>(topTo.Keys))
        {
            c.Top = Step(c.Top, topTo[c]);
            if (c.Top == topTo[c]) topTo.Remove(c);
        }
        // Bölüme yumuşak kaydırma
        if (scrollPg != null)
        {
            int cur = -scrollPg.AutoScrollPosition.Y;
            int nx = Step(cur, scrollTarget);
            scrollPg.AutoScrollPosition = new Point(0, nx);
            int now = -scrollPg.AutoScrollPosition.Y;
            if (now == scrollTarget || now == cur) scrollPg = null;   // hedefe vardı ya da daha fazla kaymıyor (sayfa sonu)
        }
        if (colorTo.Count == 0 && leftTo.Count == 0 && topTo.Count == 0 && scrollPg == null) anim.Stop();
    }
}
