using Microsoft.Win32;
using Sweeply.Core.Native;

namespace Sweeply.Core;

/// <summary>
/// 사용자 폴더 위치. 실제 사용자는 <see cref="Current"/>, 시험은 임시 폴더의 가짜 프로필로 만든다.
/// 가짜 프로필은 그 아래 <c>AppData\Local</c> · <c>AppData\Roaming</c> · <c>AppData\Local\Temp</c>를 쓴다.
/// </summary>
public sealed record UserLocations
{
    public required string Profile { get; init; }
    public required string LocalAppData { get; init; }
    public required string RoamingAppData { get; init; }
    public required string Temp { get; init; }
    /// <summary>
    /// 클라우드 동기화 루트들(OneDrive + Dropbox · Google Drive · iCloud · Box · 그 밖의 Cloud Files 공급자, <see cref="CloudSyncRoots"/>).
    /// 정크 · 큰 파일 · 휴지통 어디서도 그 안은 보지도 지우지도 않는다.
    /// </summary>
    public IReadOnlyList<string> CloudRoots { get; init; } = [];
    /// <summary>알려진 폴더(바탕 화면 · 문서 · 다운로드 …). 리디렉션되었으면 그 위치. 보호 목록에 들어간다.</summary>
    public IReadOnlyList<string> KnownFolders { get; init; } = [];
    /// <summary>환경변수로 옮긴 캐시 위치(npm_config_cache, GRADLE_USER_HOME …)</summary>
    public IReadOnlyDictionary<string, string> Overrides { get; init; } = new Dictionary<string, string>();
    /// <summary>실제 사용자 환경이면 true(휴지통 · 시스템 항목 · 앱 목록 같은 PC 전체 정보를 읽는다)</summary>
    public bool IsRealUser { get; init; }

    public static UserLocations Current { get; } = CreateCurrent();

    private static UserLocations CreateCurrent()
    {
        string profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        string roaming = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        string temp = Environment.GetEnvironmentVariable("TEMP") is { Length: > 0 } t ? t : Path.Combine(local, "Temp");
        var known = new[]
        {
            Win32.FOLDERID_Desktop, Win32.FOLDERID_Documents, Win32.FOLDERID_Downloads, Win32.FOLDERID_Pictures,
            Win32.FOLDERID_Music, Win32.FOLDERID_Videos,
        }.Select(Win32.KnownFolder).Where(p => !string.IsNullOrEmpty(p)).Select(p => p!).ToList();
        var overrides = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var name in new[] { "npm_config_cache", "GRADLE_USER_HOME", "NUGET_PACKAGES", "PIP_CACHE_DIR", "UV_CACHE_DIR", "CARGO_HOME", "GOCACHE", "PLAYWRIGHT_BROWSERS_PATH", "YARN_CACHE_FOLDER" })
        {
            if (Environment.GetEnvironmentVariable(name) is { Length: > 0 } v) overrides[name] = v;
        }
        return Build(profile, local, roaming, temp, known, overrides, CloudSyncRoots.RegisteredSyncRoots(), isRealUser: true);
    }

    /// <summary>
    /// 실제 앱의 위치 목록을 만드는 단 하나의 길(<see cref="Current"/>가 쓴다). 클라우드 루트는 OneDrive와
    /// <see cref="CloudSyncRoots.Find(string, string, string, IEnumerable{string})"/>(Dropbox · Google Drive · iCloud · Box · 등록된 동기화 루트)를 합친다.
    /// 시험은 가짜 프로필과 가짜 등록 목록으로 같은 길을 탄다.
    /// </summary>
    internal static UserLocations Build(string profile, string local, string roaming, string temp,
        IReadOnlyList<string> knownFolders, IReadOnlyDictionary<string, string> overrides,
        IEnumerable<string> registeredSyncRoots, bool isRealUser) => new()
    {
        Profile = profile,
        LocalAppData = local,
        RoamingAppData = roaming,
        Temp = temp,
        CloudRoots = FindOneDriveRoots(profile).Concat(CloudSyncRoots.Find(profile, roaming, local, registeredSyncRoots))
            .Distinct(StringComparer.OrdinalIgnoreCase).ToList(),
        KnownFolders = knownFolders,
        Overrides = overrides,
        IsRealUser = isRealUser,
    };

    /// <summary>가짜 프로필(시험용). <paramref name="profile"/> 아래 표준 구조를 쓴다.</summary>
    public static UserLocations Fake(string profile, IReadOnlyList<string>? cloudRoots = null) => new()
    {
        Profile = profile,
        LocalAppData = Path.Combine(profile, "AppData", "Local"),
        RoamingAppData = Path.Combine(profile, "AppData", "Roaming"),
        Temp = Path.Combine(profile, "AppData", "Local", "Temp"),
        CloudRoots = cloudRoots ?? [Path.Combine(profile, "OneDrive")],
        KnownFolders = new[] { "Desktop", "Documents", "Downloads", "Pictures", "Music", "Videos" }
            .Select(n => Path.Combine(profile, n)).ToList(),
        IsRealUser = false,
    };

    /// <summary>
    /// OneDrive 루트: 레지스트리 <c>HKCU\Software\Microsoft\OneDrive\Accounts\*\UserFolder</c> 전부 + 환경변수 + 알려진 폴더
    /// + 프로필 바로 아래 "OneDrive"로 시작하는 폴더(회사 · 개인 여러 계정).
    /// </summary>
    public static IReadOnlyList<string> FindOneDriveRoots(string profile)
    {
        var roots = new List<string>();
        try
        {
            using var accounts = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\OneDrive\Accounts");
            if (accounts is not null)
            {
                foreach (var name in accounts.GetSubKeyNames())
                {
                    using var k = accounts.OpenSubKey(name);
                    if (k?.GetValue("UserFolder") is string folder && folder.Length > 0) roots.Add(folder);
                }
            }
        }
        catch (Exception e) when (e is System.Security.SecurityException or UnauthorizedAccessException or IOException)
        {
        }
        foreach (var v in new[] { "OneDrive", "OneDriveConsumer", "OneDriveCommercial" })
            if (Environment.GetEnvironmentVariable(v) is { Length: > 0 } p) roots.Add(p);
        if (Win32.KnownFolder(Win32.FOLDERID_SkyDrive) is { Length: > 0 } sky) roots.Add(sky);
        try
        {
            foreach (var dir in Directory.EnumerateDirectories(profile, "OneDrive*"))
                roots.Add(dir);
        }
        catch (Exception e) when (e is UnauthorizedAccessException or IOException)
        {
        }
        roots.Add(Path.Combine(profile, "OneDrive"));
        return roots.Distinct(StringComparer.OrdinalIgnoreCase).ToList();
    }

    /// <summary>환경변수로 옮겼으면 그 위치, 아니면 기본 위치.</summary>
    public string Override(string name, string fallback) => Overrides.TryGetValue(name, out var v) ? v : fallback;

    /// <summary>보호 목록: 프로필, AppData 셋, 알려진 폴더, 클라우드 동기화 루트, Temp 자체.</summary>
    public IEnumerable<string> ProtectedFolders() => ProtectedFoldersExceptTemp().Append(Temp);

    /// <summary>Temp를 뺀 보호 목록(Temp가 이것들과 겹치는지 볼 때 쓴다)</summary>
    public IEnumerable<string> ProtectedFoldersExceptTemp()
    {
        yield return Profile;
        yield return Path.Combine(Profile, "AppData");
        yield return LocalAppData;
        yield return RoamingAppData;
        yield return Path.Combine(Profile, "AppData", "LocalLow");
        foreach (var k in KnownFolders) yield return k;
        foreach (var o in CloudRoots) yield return o;
    }

    /// <summary>표시용 경로: 프로필 아래면 <c>%USERPROFILE%\…</c></summary>
    public string Display(string path)
    {
        if (PathSyntax.IsSameOrUnder(path, Profile))
            return "%USERPROFILE%" + path[Profile.TrimEnd('\\').Length..];
        return path;
    }
}
