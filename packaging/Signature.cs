using System;
using System.IO;
using System.Drawing;
using System.Windows.Forms;
using System.Threading;
using System.Diagnostics;
using WixToolset.Dtf.WindowsInstaller;

public sealed class Signature : IEmbeddedUI
{
    readonly ManualResetEvent ready = new ManualResetEvent(false);
    Thread thread;
    SetupForm form;
    string code, failure;
    bool removing, started;
    long total, current, step;
    bool backwards;

    public bool Initialize(Session s, string path, ref InstallUIOptions level)
    {
        if ((level & (InstallUIOptions)7) != InstallUIOptions.Full || s["REINSTALL"] != "") return false;
        code = s["ProductCode"];
        var version = new Version(s["ProductVersion"]);
        Version previous = null;
        foreach (var item in ProductInstallation.GetRelatedProducts(s["UpgradeCode"]))
            if (item.IsInstalled && (previous == null || item.ProductVersion > previous))
                previous = item.ProductVersion;
        removing = new ProductInstallation(code).IsInstalled;
        if (removing) previous = version;
        if (!removing && s["REMOVE"] != "") throw new InstallCanceledException();
        thread = new Thread(delegate() {
            try {
                using (form = new SetupForm(version, previous, removing)) {
                    form.BeginSetup = delegate { started = true; ready.Set(); };
                    Application.Run(form);
                }
            } catch (Exception ex) {
                MessageBox.Show(ex.Message, "Shotbase Setup");
            } finally { ready.Set(); }
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        ready.WaitOne();
        if (!started) throw new InstallCanceledException();
        if (removing) {
            s["REMOVE"] = "ALL";
            s["REMOVEUSERDATA"] = form.Purge ? "1" : "";
        }
        level = InstallUIOptions.Silent | InstallUIOptions.SourceResolutionOnly;
        return true;
    }

    public MessageResult ProcessMessage(InstallMessage type, Record r, MessageButtons buttons,
                                        MessageIcon icon, MessageDefaultButton defaultButton)
    {
        if (form == null || form.IsDisposed) return MessageResult.None;
        if (form.CancelRequested && (type == InstallMessage.Progress || type == InstallMessage.ActionData)) {
            form.CancelRequested = false;
            return MessageResult.Cancel;
        }
        if (r == null) return MessageResult.None;
        if (type == InstallMessage.Error || type == InstallMessage.FatalExit) {
            failure = r.ToString();
            return MessageResult.None;
        }
        if (type == InstallMessage.ActionStart) {
            step = 0;
            string action = r.FieldCount >= 2 ? r.GetString(2) : "";
            if (String.IsNullOrEmpty(action)) action = r.GetString(1);
            form.BeginInvoke(new Action<string>(form.Status), action);
        }
        if (type == InstallMessage.Progress && r.FieldCount >= 2) {
            int value = r.GetInteger(2);
            switch (r.GetInteger(1)) {
                case 0: total = value; backwards = r.FieldCount >= 3 && r.GetInteger(3) != 0; current = backwards ? total : 0; step = 0; break;
                case 1: step = r.FieldCount >= 3 && r.GetInteger(3) == 1 ? value : 0; break;
                case 2: current += backwards ? -value : value; break;
                case 3: total += value; break;
            }
        } else if (type == InstallMessage.ActionData) {
            current += backwards ? -step : step;
            string line = r.ToString();
            if (!String.IsNullOrEmpty(line)) form.BeginInvoke(new Action<string>(form.Log), line);
        } else return MessageResult.None;
        if (total > 0) form.Percent = (int)Math.Max(0, Math.Min(99, current * 100 / total));
        return MessageResult.OK;
    }

    public void Shutdown()
    {
        if (!started || form.IsDisposed) return;
        bool ok = failure == null && new ProductInstallation(code).IsInstalled != removing;
        form.BeginInvoke(new Action(delegate { form.Complete(ok, failure); }));
        thread.Join();
    }
}

internal sealed class SetupForm : Form
{
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool AllowSetForegroundWindow(int processId);
    public Action BeginSetup;
    public volatile bool CancelRequested;
    public volatile int Percent;
    public bool Purge;
    readonly bool remove, upgrade;
    readonly Panel body = new Panel();
    readonly Panel footer = new Panel();
    readonly CheckBox option = new CheckBox();
    readonly TextBox details = new TextBox();
    readonly ProgressBar progress = new ProgressBar();
    readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();
    readonly string root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Programs","Shotbase");
    readonly Color ink = Color.FromArgb(24,35,68), blue = Color.FromArgb(38,75,190);
    Label status;
    bool busy;
    public SetupForm(Version version, Version previous, bool uninstall)
    {
        remove = uninstall;
        upgrade = !remove && previous != null && previous < version;
        AutoScaleMode = AutoScaleMode.None;
        Text = "Shotbase Setup";
        StartPosition = FormStartPosition.CenterScreen;
        FormBorderStyle = FormBorderStyle.FixedSingle;
        MaximizeBox = false;
        Font = new Font("Segoe UI", 10);
        BackColor = Color.White;
        ForeColor = ink;
        ClientSize = new Size(655,428);
        var assembly = typeof(SetupForm).Assembly;
        Icon = new Icon(assembly.GetManifestResourceStream("icon"));
        var logo = Image.FromStream(assembly.GetManifestResourceStream("logo"));
        var side = new Panel { BackColor = Color.FromArgb(18,25,67), Width=176, Dock=DockStyle.Left };
        side.Paint += delegate(object sender, PaintEventArgs e) {
            var g = e.Graphics;
            g.ScaleTransform(side.Width/176f,side.Height/428f);
            g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            g.DrawImage(logo,44,76,88,88);
            using(var pen = new Pen(Color.FromArgb(64,83,190)))
                for(int i=0;i<19;i++) g.DrawEllipse(pen,-160+7*i,238+6*i,340,255);
        };
        Controls.Add(side);
        foreach(bool name in new[]{true,false}) {
            var label = new Label { Text=name?"Shotbase":"Version "+version, ForeColor=Color.White,
                TextAlign=ContentAlignment.MiddleCenter, BackColor=Color.Transparent,
                Font=new Font("Segoe UI Semibold",name?17:10) };
            label.SetBounds(0,name?171:205,176,32);
            side.Controls.Add(label);
        }
        body.SetBounds(176,0,479,360);
        footer.SetBounds(176,360,479,68);
        footer.BackColor=Color.FromArgb(244,246,250);
        Controls.AddRange(new Control[]{body,footer});
        FormClosing += delegate(object sender, FormClosingEventArgs e) {
            if (busy) { e.Cancel=true; CancelInstall(); }
        };
        FormClosed += delegate { timer.Dispose(); logo.Dispose(); };
        if(remove) {
            Title("Uninstall Shotbase?");
            Copy("Setup will close Shotbase "+version+" and remove the app and its shortcuts. Your original screenshots will stay in their folders.",80,82);
            Option("Also delete local app data",false,178);
            Copy("This permanently deletes the index, cache, backups, preferences, favorites, collections and app labels. Portable copies sharing this data will also be affected.",218,122).ForeColor=Color.Firebrick;
        } else if(previous!=null) {
            Title(upgrade?"Upgrade Shotbase":previous>version?"Downgrade blocked":"Same version detected");
            Copy(upgrade?"An earlier version of Shotbase was found.":previous>version?"A newer version of Shotbase is already installed.":"Another build of this version is installed.",80,46).ForeColor=upgrade?blue:Color.Firebrick;
            Copy("   Installed version                         "+previous,133,46).BackColor=footer.BackColor;
            Copy("   Installer version                         "+version,179,46).BackColor=footer.BackColor;
            Copy(upgrade?"Setup will close Shotbase before updating it. Your screenshots, library and settings will be kept.":"Use a newer installer or uninstall the existing version from Windows Settings. No changes were made.",242,105);
            if(!upgrade) { AcceptButton=ButtonAt("Close",350,Close); return; }
        } else {
            Title("Install Shotbase");
            Copy("Setup will install Shotbase for your account.",78,40);
            Copy("Install location",125,26).ForeColor=blue;
            Copy(root,151,48);
            Copy("App data",204,26).ForeColor=blue;
            Copy(Environment.GetEnvironmentVariable("SHOTBASE_HOME") ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Shotbase"),230,48);
            Copy("The index, cache and preferences are stored here. Original screenshots stay in their folders.",279,72);
        }
        CancelButton=ButtonAt("Cancel",350,Close);
        var go=ButtonAt(remove?"Uninstall":upgrade?"Upgrade":"Install",235,Start);
        AcceptButton=remove?CancelButton:go;
    }
    Label Copy(string text,int y,int height)
    {
        var label=new Label { Text=text, UseMnemonic=false, TextAlign=ContentAlignment.MiddleLeft };
        label.SetBounds(30,y,419,height);
        body.Controls.Add(label);
        return label;
    }
    void Title(string text) { Copy(text,22,50).Font=new Font("Segoe UI Semibold",20); }
    void Option(string text,bool value,int y)
    {
        option.FlatStyle=FlatStyle.System;
        option.Text=text;
        option.Checked=value;
        option.SetBounds(33,y,412,34);
        body.Controls.Add(option);
    }
    Button ButtonAt(string text,int x,Action click)
    {
        var button=new Button {Text=text,BackColor=Color.White,FlatStyle=FlatStyle.Flat};
        button.FlatAppearance.BorderColor=text=="Cancel"?Color.Silver:blue;
        button.SetBounds(x,16,100,36);
        button.Click+=delegate { click(); };
        footer.Controls.Add(button);
        return button;
    }
    void ResetPage()
    {
        AcceptButton=CancelButton=null;
        body.Controls.Clear();
        footer.Controls.Clear();
    }
    bool Confirm(string message) {
        return MessageBox.Show(this,message,Text,MessageBoxButtons.YesNo,MessageBoxIcon.Warning,
            MessageBoxDefaultButton.Button2)==DialogResult.Yes;
    }
    void Start()
    {
        Purge=remove && option.Checked;
        if(Purge && !Confirm("Permanently delete Shotbase data, including shared favorites, collections and backups?")) return;
        busy=true;
        ResetPage();
        Title(remove?"Removing Shotbase":upgrade?"Updating Shotbase":"Installing Shotbase");
        status=Copy("Preparing setup...",75,45);
        progress.SetBounds(33,128,412,12);
        var link=new LinkLabel {Text="Show details",LinkColor=blue,LinkBehavior=LinkBehavior.HoverUnderline};
        link.SetBounds(30,157,180,30);
        details.SetBounds(33,193,412,148);
        details.Multiline=true;
        details.ReadOnly=true;
        details.ScrollBars=ScrollBars.Vertical;
        details.BackColor=footer.BackColor;
        details.Font=new Font("Consolas",9);
        details.Visible=false;
        link.LinkClicked+=delegate {
            details.Visible=!details.Visible;
            link.Text=details.Visible?"Hide details":"Show details";
            if(details.Visible) details.ScrollToCaret();
        };
        body.Controls.AddRange(new Control[]{progress,link,details});
        ButtonAt("Cancel",350,CancelInstall);
        timer.Tick+=delegate { progress.Value=Percent; };
        timer.Start();
        BeginSetup();
    }
    void CancelInstall()
    {
        if(!footer.Enabled) return;
        if(Confirm("Cancel setup and roll back changes?")) {
            CancelRequested=true;
            footer.Enabled=false;
        }
    }
    public void Status(string text) { status.Text=text; Log(text); }
    public void Log(string text)
    {
        if(details.TextLength>28000) details.Text=details.Text.Substring(14000);
        details.AppendText(text+Environment.NewLine);
    }
    public void Complete(bool ok,string error)
    {
        busy=false;
        timer.Stop();
        ResetPage();
        footer.Enabled=true;
        Title(!ok?"Setup did not complete":remove?"Shotbase removed":upgrade?"Update complete":"Shotbase is ready");
        Copy(ok?"\u2713":"!",92,62).ForeColor=ok?Color.SeaGreen:Color.Firebrick;
        body.Controls[1].Font=new Font("Segoe UI Symbol",26);
        Copy(!ok?error??"Setup was interrupted.":remove?"Shotbase has been uninstalled. Your original screenshots are unchanged.":"You can open Shotbase from your desktop or the Start menu.",157,96);
        if(ok && !remove) Option("Open Shotbase after installation",true,260);
        AcceptButton=ButtonAt("Finish",350,delegate {
            if(ok && !remove && option.Checked) {
                try {
                    using(var app=Process.Start(new ProcessStartInfo(Path.Combine(root,"Shotbase.exe")){WorkingDirectory=root,UseShellExecute=false}))
                        if(app!=null) AllowSetForegroundWindow(app.Id);
                }
                catch(Exception ex) { MessageBox.Show(this,ex.Message,Text); }
            }
            Close();
        });
    }
}
