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
        if (Environment.GetEnvironmentVariable("SHOTBASE_EDITOR_SCENARIO")=="1")
        {
            int x=Width/2-440, y=Height/2-220;
            var g=e.Graphics;
            using(var title=new Font("Segoe UI",15,FontStyle.Bold))
            using(var body=new Font("Segoe UI",11))
            using(var paper=new SolidBrush(Color.FromArgb(244,247,250)))
            using(var ink=new SolidBrush(Color.FromArgb(25,51,75)))
            {
                var theme=Environment.GetEnvironmentVariable("SHOTBASE_TEST_THEME");
                if(theme=="dark"){
                    paper.Color=Color.FromArgb(20,28,41);
                    ink.Color=Color.FromArgb(207,221,243);
                }
                g.FillRectangle(paper,x,y,880,458);
                if(theme=="contrast"){
                    using(var hatch=new System.Drawing.Drawing2D.HatchBrush(
                        System.Drawing.Drawing2D.HatchStyle.DiagonalCross,Color.SlateGray,Color.LightSteelBlue))
                        g.FillRectangle(hatch,x,y+306,880,152);
                }
                g.FillRectangle(Brushes.MidnightBlue,x,y,880,64);
                g.DrawString("Sample workspace     /     Design review",title,Brushes.White,x+24,y+14);
                g.DrawString("Attachment  04",title,ink,x+24,y+125);
                g.DrawString("Colour calibration\n\nSynthetic reference\n256 x 192 px",body,ink,x+24,y+174);
                g.DrawString("Internal note",title,ink,x+620,y+125);
                g.DrawString("Hide the middle band\nbefore sharing.\n\nStatus: Draft",body,ink,x+620,y+174);
            }
        }
        e.Graphics.DrawImageUnscaled(pattern,Width/2-128,Height/2-96);
        e.Graphics.DrawString("Shotbase    /    G1 synthetic pixel test",SystemFonts.CaptionFont,Brushes.White,50,40);
    }
}
