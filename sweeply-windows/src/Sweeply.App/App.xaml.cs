using System.Windows;
using Sweeply.App.Shell;

namespace Sweeply.App;

/// <summary>
/// Sweeply 앱. 인자(선택): <c>--theme light|dark</c>(기본은 Windows 설정을 따름), <c>--page scan|large|apps|ai|settings</c>.
/// 경로를 받는 인자는 없다.
/// </summary>
public partial class App : Application
{
    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        Configure(this, Arg(e.Args, "--theme"));
        var window = new MainWindow(AppServices.CreateReal, Arg(e.Args, "--page") is { } p && Pages.All.Any(x => x.Key == p) ? p : "scan");
        MainWindow = window;
        window.Show();
        _ = window.Services.Settings.CheckIfDueAsync();
    }

    /// <summary>Fluent 테마와 공용 스타일을 건다(스크린샷 도구도 같은 것을 쓴다).</summary>
    public static void Configure(Application app, string? theme)
    {
        app.ThemeMode = theme switch
        {
            "light" => ThemeMode.Light,
            "dark" => ThemeMode.Dark,
            _ => ThemeMode.System,
        };
        app.Resources.MergedDictionaries.Add(new ResourceDictionary { Source = new Uri("pack://application:,,,/Sweeply;component/Styles.xaml") });
    }

    private static string? Arg(string[] args, string name)
    {
        int i = Array.IndexOf(args, name);
        return i >= 0 && i + 1 < args.Length ? args[i + 1] : null;
    }
}
