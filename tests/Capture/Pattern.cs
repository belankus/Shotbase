using System;
using System.Drawing;
using System.Windows.Forms;
using System.Runtime.InteropServices;
using System.IO;

class CapturePattern : Form
{
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr context);
    [STAThread] static void Main()
    {
        if (Environment.UserName != "WDAGUtilityAccount") return;
        SetProcessDpiAwarenessContext(new IntPtr(-4));
        Application.Run(new CapturePattern());
    }

    readonly Bitmap pattern = new Bitmap(256,192);
    CapturePattern()
    {
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        Bounds = Screen.PrimaryScreen.Bounds;
        Text = "Shotbase synthetic G1";
        BackColor = Color.FromArgb(22,41,59);
        for(int y=0;y<192;y++)
            for(int x=0;x<256;x++)
                pattern.SetPixel(x,y,Color.FromArgb(x,y,x^y));
        Shown += (s,e) => { Activate(); Cursor.Position = new Point(100,100); };
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        e.Graphics.DrawImageUnscaled(pattern,Width/2-128,Height/2-96);
        e.Graphics.DrawString("Shotbase    /    G1 synthetic pixel test",SystemFonts.CaptionFont,Brushes.White,50,40);
    }
}
