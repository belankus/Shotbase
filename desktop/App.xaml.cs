using Microsoft.UI.Xaml;
namespace Shotbase;

public partial class App : Application
{
    Window window;
    public App() => InitializeComponent();
    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        window = new Gallery();
        window.Activate();
    }
}
