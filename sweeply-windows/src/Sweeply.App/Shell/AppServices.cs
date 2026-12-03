using Sweeply.App.Services;
using Sweeply.App.ViewModels;
using Sweeply.Core;

namespace Sweeply.App.Shell;

/// <summary>페이지들이 함께 쓰는 것. 뷰모델은 처음 쓸 때 만든다.</summary>
public sealed class AppServices
{
    private SmartScanViewModel? _scan;
    private LargeFilesViewModel? _large;
    private SettingsViewModel? _settings;

    public required ISweeplyEngine Engine { get; init; }
    public required IConfirmService Confirm { get; init; }
    public required ISystemLinks Links { get; init; }
    public required ISettingsStore SettingsStore { get; init; }
    public required IUpdateSource Updates { get; init; }

    public SmartScanViewModel SmartScan => _scan ??= new SmartScanViewModel(Engine, Confirm);
    public LargeFilesViewModel LargeFiles => _large ??= new LargeFilesViewModel(Engine, Confirm);
    public SettingsViewModel Settings => _settings ??= new SettingsViewModel(SettingsStore, Updates);

    /// <summary>실제 앱: 지금 사용자의 프로필을 보는 엔진(CoreEngine), 앱 안 확인 창</summary>
    public static AppServices CreateReal(IConfirmService confirm) => new()
    {
        Engine = new CoreEngine(UserLocations.Current),
        Confirm = confirm,
        Links = new SystemLinks(),
        SettingsStore = new JsonSettingsStore(),
        Updates = new GitHubReleases(),
    };
}
