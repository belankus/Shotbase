// Compile as separate test applications. Only paint our own form into the fixture.
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Windows.Forms;
using System.Runtime.InteropServices;
using System.IO;

class ContextFixture : Form
{
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();

    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hwnd,int cmd);
    [STAThread]
    static void Main()
    {
        SetProcessDPIAware();
        Application.Run(new ContextFixture());
    }

    ContextFixture()
    {
        Text="T05-PRIVATE-TITLE";
        Shown+=(s,e)=>{ShowWindow(Handle,5); Activate();};
        ClientSize=new Size(360,220);
        StartPosition=FormStartPosition.CenterScreen;
        var name=Path.GetFileNameWithoutExtension(Application.ExecutablePath);
        if(name=="SnipFixture")
        {
            FormBorderStyle=FormBorderStyle.None;
            StartPosition=FormStartPosition.Manual;
            Bounds=SystemInformation.VirtualScreen;
            TopMost=true;
            BackColor=Color.FromArgb(27,96,125);
            Controls.Add(new Label {Text="Shotbase   /   Snipping Tool test",Dock=DockStyle.Fill,
                TextAlign=ContentAlignment.MiddleCenter,ForeColor=Color.White,Font=new Font("Segoe UI",20)});
            return;
        }
        Controls.Add(new Label {Text=name, Dock=DockStyle.Top, Height=40});
        if (name=="TestDraft") Controls.Add(new RichTextBox {Text="New document",Top=50});
        if (name=="TestLedger") Controls.Add(new DataGridView {ColumnCount=2,Top=50});
        if (name=="TestChat") Controls.Add(new ListBox {Items={"Hello","Hi!"},Top=50});
        if (name=="TestCanvas") Paint+=(s,e)=>e.Graphics.FillEllipse(Brushes.Teal,60,60,120,120);
    }

    protected override void WndProc(ref Message m)
    {
        if(m.Msg==0x8001) { SetForegroundWindow(m.LParam);return; }
        if(m.Msg==0x8002)
        {
            using(var image=new Bitmap(Width,Height))
            {
                DrawToBitmap(image,new Rectangle(0,0,Width,Height));
                image.Save(Path.Combine(Application.StartupPath,"Inbox",m.WParam+".png"),ImageFormat.Png);
            }
            return;
        }
        base.WndProc(ref m);
    }
}
