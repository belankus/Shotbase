#if DEBUG
using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Shotbase;
public sealed partial class Gallery
{
    // Exercise layout at effective pixel sizes without changing Windows display settings.
    void ConfigureTestDisplay()
    {
        if (!int.TryParse(Environment.GetEnvironmentVariable("SHOTBASE_TEST_SCALE"),out var scale)
            || scale is not (125 or 200)) return;
        Root.RequestedTheme = Enum.Parse<ElementTheme>(Environment.GetEnvironmentVariable("SHOTBASE_TEST_THEME"));
        var grid = Root;
        Content = null;
        grid.Width = 68000.0 / scale;
        grid.Height = 92000.0 / scale;
        Content = new Viewbox { Child=grid, Stretch=Stretch.Uniform };
        AppWindow.ResizeClient(new Windows.Graphics.SizeInt32(680,920));
    }
}
#endif
