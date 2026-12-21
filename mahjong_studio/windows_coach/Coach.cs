using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;

[assembly: System.Reflection.AssemblyVersion("0.2.10.0")]
[assembly: System.Reflection.AssemblyProduct("雀研 · 四川麻将悬浮指导")]

namespace Queyan {
    internal static class Desktop {
        [DllImport("dwmapi")] internal static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);
        internal delegate bool Visitor(IntPtr hwnd, IntPtr unused);
        [DllImport("user32")] internal static extern bool EnumDesktopWindows(IntPtr desktop, Visitor visitor, IntPtr unused);
        [DllImport("user32")] internal static extern IntPtr GetThreadDesktop(uint threadId);
        [DllImport("kernel32")] internal static extern uint GetCurrentThreadId();
        [DllImport("user32")] internal static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32")] internal static extern bool IsIconic(IntPtr hwnd);
        [DllImport("user32")] internal static extern bool IsHungAppWindow(IntPtr hwnd);
        [DllImport("user32", CharSet=CharSet.Unicode)] internal static extern int GetWindowText(IntPtr hwnd, StringBuilder name, int size);
        [DllImport("user32")] internal static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
        [DllImport("user32")] internal static extern bool PrintWindow(IntPtr hwnd, IntPtr dc, uint flags);
        [DllImport("user32")] internal static extern bool GetClientRect(IntPtr hwnd, out RectangleBounds bounds);
        [DllImport("user32")] internal static extern bool SetProcessDpiAwarenessContext(IntPtr mode);
        internal struct RectangleBounds { internal int left, top, right, bottom; }
        internal sealed class Window {
            internal IntPtr Handle;
            internal uint ProcessId;
            internal string Title;
            public override string ToString() { return Title; }
        }
        internal static List<Window> ListWindows() {
            var windows = new List<Window>();
            uint ownPid;
            using (var current = Process.GetCurrentProcess()) ownPid = (uint)current.Id;
            EnumDesktopWindows(GetThreadDesktop(GetCurrentThreadId()),delegate(IntPtr h, IntPtr unused) {
                uint pid;
                GetWindowThreadProcessId(h, out pid);
                var name = new StringBuilder(512);
                if (pid != ownPid && IsWindowVisible(h) &&
                    GetWindowText(h,name,name.Capacity) > 0) {
                    windows.Add(new Window {Handle=h, ProcessId=pid, Title=name.ToString()});
                }
                return true;
            }, IntPtr.Zero);
            return windows;
        }
        internal static byte[] Capture(Window selected, bool handOnly = false) {
            uint pid;
            GetWindowThreadProcessId(selected.Handle, out pid);
            RectangleBounds bounds;
            if (pid != selected.ProcessId || !IsWindowVisible(selected.Handle) || IsIconic(selected.Handle) ||
                IsHungAppWindow(selected.Handle) || !GetClientRect(selected.Handle, out bounds))
                throw new InvalidOperationException("游戏窗口已关闭、最小化或未响应。");
            if (bounds.right < 100 || bounds.bottom < 100 || bounds.right > 8192 || bounds.bottom > 8192)
                throw new InvalidOperationException("请调整游戏窗口大小。");
            using (var bitmap = new Bitmap(bounds.right, bounds.bottom, PixelFormat.Format24bppRgb))
            using (var graphics = Graphics.FromImage(bitmap)) {
                IntPtr dc = graphics.GetHdc();
                bool ok;
                try { ok = PrintWindow(selected.Handle,dc,3); }
                finally { graphics.ReleaseHdc(dc); }
                if (!ok) throw new InvalidOperationException("无法读取这个窗口。");
                using (var output = new MemoryStream()) {
                    if (handOnly) {
                        int top=(int)(bitmap.Height * .72);
                        using(var strip=bitmap.Clone(new Rectangle(0,top,bitmap.Width,bitmap.Height-top),PixelFormat.Format24bppRgb))
                            strip.Save(output,ImageFormat.Png);
                    } else bitmap.Save(output, ImageFormat.Png);
                    return output.ToArray();
                }
            }
        }
    }

    internal sealed class Engine : IDisposable {
        readonly Process process;
        readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength = 64000000 };
        internal Engine() {
            string folder=AppDomain.CurrentDomain.BaseDirectory;
            process=new Process {StartInfo=new ProcessStartInfo {
                FileName=Path.Combine(folder,"engine.exe"), Arguments="\""+Path.Combine(folder,"joypip-faces.json")+"\"",
                UseShellExecute=false, CreateNoWindow=true, RedirectStandardInput=true, RedirectStandardOutput=true,
                StandardOutputEncoding=new UTF8Encoding(false)
            }};
            process.Start();
        }
        byte[] lastImage;
        string lastRound, lastAfter;
        int? lastMissing;
        bool lastCropped;
        Dictionary<string,object> lastResult;

        static bool SameImage(byte[] a, byte[] b) {
            if (a == null || a.Length != b.Length) return false;
            for (int i = 0; i < a.Length; i++)
                if (a[i] != b[i]) return false;
            return true;
        }

        internal Dictionary<string,object> Advise(byte[] image, string round, int? missing, string after, bool cropped = false) {
            if (lastResult != null && round == lastRound && missing == lastMissing &&
                after == lastAfter && cropped == lastCropped && SameImage(lastImage, image))
                return lastResult;
            lastResult = null;
            var request=new {frame=Convert.ToBase64String(image), round=round, missing=missing, after=after, cropped=cropped};
            process.StandardInput.WriteLine(json.Serialize(request));
            process.StandardInput.Flush();
            string result=process.StandardOutput.ReadLine();
            if (result==null) throw new IOException("分析进程已退出，请重新连接。");
            var response = json.Deserialize<Dictionary<string,object>>(result);
            if (!string.IsNullOrEmpty(response["hand"] as string)) {
                lastImage = image;
                lastRound = round;
                lastAfter = after;
                lastMissing = missing;
                lastCropped = cropped;
                lastResult = response;
            }
            return response;
        }
        public void Dispose() {
            try { if (!process.HasExited) process.Kill(); } catch (InvalidOperationException) {}
            process.Dispose();
        }
    }

    internal sealed class Coach : Form {
        static readonly Color ink=Color.FromArgb(237,247,241), muted=Color.FromArgb(170,202,192),
            panel=Color.FromArgb(29,63,60), mint=Color.FromArgb(164,222,198);
        readonly ComboBox windows=new ComboBox(), suit=new ComboBox(), mode=new ComboBox();
        readonly CheckBox won=new CheckBox();
        readonly Button connect=new Button(), refresh=new Button();
        readonly Label headline=new Label(), detail=new Label(), status=new Label();
        readonly Timer timer=new Timer {Interval=200};
        Desktop.Window selected;
        Engine engine;
        bool busy, resetting;
        int revision;
        string round;
        public Coach() {
            Text="雀研 · 四川麻将悬浮指导"; Font=new Font("Microsoft YaHei UI",10);
            BackColor=Color.FromArgb(16,42,41); ForeColor=ink; ClientSize=new Size(420,366);
            Icon=Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            AutoScaleMode=AutoScaleMode.Dpi; FormBorderStyle=FormBorderStyle.FixedSingle; MaximizeBox=false;
            AddLabel("雀研",18,12,90,31,17,ink);
            AddLabel("四川麻将 · JoyPip",111,19,280,25,10,muted);
            SetupList(windows,18,55,287); SetupButton(refresh,"刷新窗口",312,54,90);
            SetupList(mode,18,103,132); mode.Items.AddRange(new object[]{"血战到底","血流成河"}); mode.SelectedIndex=0;
            SetupList(suit,157,103,125); suit.Items.AddRange(new object[]{"选择定缺","缺万","缺筒","缺条"}); suit.SelectedIndex=0;
            won.SetBounds(292,104,112,28); won.Text="我已胡牌"; Controls.Add(won);
            SetupButton(connect,"连接并悬浮",18,147,156); connect.BackColor=mint;connect.ForeColor=BackColor;
            var next=new Button();SetupButton(next,"新一局",183,147,105);
            AddLabel("出牌指导",18,198,380,23,10,muted);
            headline.SetBounds(18,226,385,64);headline.Font=new Font(Font.FontFamily,14,FontStyle.Bold);headline.ForeColor=ink;Controls.Add(headline);
            detail.SetBounds(18,293,385,28);detail.ForeColor=mint;Controls.Add(detail);
            status.SetBounds(18,327,385,27);status.ForeColor=muted;Controls.Add(status);
            headline.Text="选择游戏窗口后连接";status.Text="窗口可拖动，连接后保持置顶。";
            refresh.Click+=(s,e)=>ReloadWindows();
            connect.Click+=(s,e)=>{if(selected==null) Start();else Stop();};
            next.Click+=(s,e)=>{ ResetRound(); if(selected!=null) Tick(); };
            mode.SelectedIndexChanged+=(s,e)=>{ ResetRound(); if(selected!=null) Tick(); };
            suit.SelectedIndexChanged+=(s,e)=>SettingsChanged();
            won.CheckedChanged+=(s,e)=>SettingsChanged();
            timer.Tick+=(s,e)=>Tick(); FormClosed+=(s,e)=>{timer.Stop();if(engine!=null)engine.Dispose();};
            windows.AccessibleName="牌桌窗口";mode.AccessibleName="四川玩法";suit.AccessibleName="本局定缺";
            Shown+=(s,e)=>{
                int enabled=1;
                Desktop.DwmSetWindowAttribute(Handle,20,ref enabled,sizeof(int));
                ReloadWindows();
            };
        }
        Label AddLabel(string text,int x,int y,int w,int h,int points,Color color) {
            var l=new Label {Text=text,ForeColor=color,Font=new Font(Font.FontFamily,points)};
            l.SetBounds(x,y,w,h);Controls.Add(l);return l;
        }
        void SetupList(ComboBox c,int x,int y,int w) {
            c.DropDownStyle=ComboBoxStyle.DropDownList;c.FlatStyle=FlatStyle.Flat;c.SetBounds(x,y,w,32);
            c.BackColor=panel;c.ForeColor=ink;Controls.Add(c);
        }
        void SetupButton(Button b,string text,int x,int y,int w) {
            b.Text=text;b.SetBounds(x,y,w,35);b.FlatStyle=FlatStyle.Flat;b.FlatAppearance.BorderSize=0;b.BackColor=panel;b.ForeColor=ink;Controls.Add(b);
        }
        void ReloadWindows() {
            var list=Desktop.ListWindows(); windows.DataSource=list;windows.SelectedIndex=-1;
            for(int i=0;i<list.Count;i++) if(list[i].Title.IndexOf("JoyPip",StringComparison.OrdinalIgnoreCase)>=0) {windows.SelectedIndex=i;break;}
        }
        void ResetRound() {
            revision++;
            round = Guid.NewGuid().ToString();
            resetting = true;
            try { won.Checked = false; suit.SelectedIndex = 0; }
            finally { resetting = false; }
            headline.Text="等待新一局牌面"; detail.Text="";
        }
        void SettingsChanged() {if(resetting || selected==null)return;revision++;detail.Text="";headline.Text="正在核对当前牌面";Tick();}
        void Start() {
            var choice=windows.SelectedItem as Desktop.Window;
            if(choice==null) {status.Text="请先选择牌桌窗口。";return;}
            try {engine=new Engine();} catch(Exception error) {status.Text=error.Message;return;}
            selected=choice;round=Guid.NewGuid().ToString();revision++;TopMost=true;connect.Text="停止读取";
            windows.Enabled=false;refresh.Enabled=false;timer.Start();Tick();
        }
        void Stop() {
            timer.Stop();revision++;selected=null;TopMost=false;connect.Text="连接并悬浮";windows.Enabled=true;refresh.Enabled=true;
            var old=engine;engine=null;if(old!=null)old.Dispose();
            headline.Text="读取已停止";detail.Text="";status.Text="选择窗口可重新连接。";won.Checked=false;
        }
        static void ObserveLateReply(Task work) {
            work.ContinueWith(t=>{var ignored=t.Exception;},TaskContinuationOptions.OnlyOnFaulted);
        }
        async void Tick() {
            if(busy || selected==null || engine==null)return;
            busy=true;int token=revision;var target=selected;var worker=engine;var id=round;
            int? missing=suit.SelectedIndex>0?(int?)(suit.SelectedIndex-1):null;
            string after=won.Checked?(mode.SelectedIndex==0?"battle":"flow"):null;
            var clock=Stopwatch.StartNew();
            try {
                var pending=Task.Run(()=>worker.Advise(Desktop.Capture(target,true),id,missing,after,true));
                // PrintWindow and redirected pipes can both block. A late reply
                // must never be consumed as the answer to a different hand.
                if(await Task.WhenAny(pending,Task.Delay(1000))!=pending) {
                    if(token==revision && !IsDisposed) {
                        headline.Text="正在重新确认牌面";detail.Text="";
                    }
                    if(await Task.WhenAny(pending,Task.Delay(3000))!=pending) {
                        ObserveLateReply(pending);
                        if(!IsDisposed && engine==worker) {
                            Stop();status.Text="牌桌或分析进程响应超时，请重新连接。";
                        }
                        return;
                    }
                }
                var response=await pending;
                if(token!=revision || IsDisposed)return;
                headline.Text=(string)response["headline"];detail.Text=(string)response["detail"];
                status.Text="实时读取　·　本帧 "+clock.ElapsedMilliseconds+" 毫秒";
            } catch(Exception error) {
                if(token!=revision || IsDisposed)return;
                headline.Text="等待读取牌桌";detail.Text="";status.Text=error.Message;
            } finally {
                busy = false;
                if (token != revision && !IsDisposed && selected != null) Tick();
            }
        }
    }
    internal static class Program {
        [STAThread] static void Main() {
            Desktop.SetProcessDpiAwarenessContext(new IntPtr(-4));
            Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);Application.Run(new Coach());
        }
    }
}
