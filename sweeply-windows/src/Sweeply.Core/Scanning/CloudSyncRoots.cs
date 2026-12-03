using System.Text.Json;
using Microsoft.Win32;

namespace Sweeply.Core;

/// <summary>
/// OneDrive가 아닌 클라우드 동기화 루트(Dropbox · Google Drive · iCloud · Box · 그 밖의 Cloud Files 공급자)를 찾는다.
/// 모두 읽기만 하고 동기화 폴더 안의 파일은 열지 않는다. 찾은 루트 아래는 정크 · 큰 파일 · 휴지통 어디서도 보지도 지우지도 않는다
/// (완전히 내려받은 파일은 placeholder 속성이 없어서 속성만으로는 못 거른다 — 지우면 클라우드에서도 지워진다).
/// <list type="number">
/// <item>Cloud Files API로 등록된 모든 동기화 루트: <c>HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\SyncRootManager\*\UserSyncRoots</c>의 값
///   (<c>StorageProviderSyncRootManager</c>가 쓰는 곳. OneDrive · iCloud · 최신 Dropbox · Box Drive 등).</item>
/// <item>Dropbox: <c>%APPDATA%\Dropbox\info.json</c> · <c>%LOCALAPPDATA%\Dropbox\info.json</c>의 <c>path</c>(개인 · 팀 계정 모두).</item>
/// <item>Google Drive(DriveFS) 미러 폴더 · Box · iCloud 등은 프로필 바로 아래 잘 알려진 폴더 이름으로도 잡는다(열지 않고 이름만).</item>
/// </list>
/// 폴더 하나하나에 대해서는 따로, 열거 정보의 속성(<c>RECALL_ON_*</c> · <c>OFFLINE</c> · <c>PINNED</c> · <c>UNPINNED</c> · 클라우드 reparse tag)으로
/// placeholder를 열지 않고 거른다(<see cref="Native.Win32.IsCloudOrOffline"/>).
/// </summary>
public static class CloudSyncRoots
{
    internal const string SyncRootManagerKey = @"SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\SyncRootManager";

    /// <summary>프로필 바로 아래에 있으면 동기화 루트로 보는 폴더 이름(앞부분 일치, 대소문자 무시).</summary>
    internal static readonly string[] WellKnownFolderPrefixes =
    [
        "Dropbox", "Google Drive", "My Drive", "GoogleDrive", "Box", "Box Sync", "iCloudDrive", "iCloud Drive", "iCloud Photos",
        "pCloud Drive", "MEGA", "MEGAsync", "Nextcloud", "ownCloud", "Creative Cloud Files", "Sync", "Tresorit", "Yandex.Disk",
        "SynologyDrive", "Proton Drive",
    ];

    /// <summary>실제 PC에서 찾는다.</summary>
    public static IReadOnlyList<string> Find(string profile, string roamingAppData, string localAppData) =>
        Find(profile, roamingAppData, localAppData, RegisteredSyncRoots());

    /// <summary>등록된 루트 목록을 받아 합친다(시험은 가짜 목록을 넣는다).</summary>
    public static IReadOnlyList<string> Find(string profile, string roamingAppData, string localAppData, IEnumerable<string> registered)
    {
        var roots = new List<string>();
        roots.AddRange(registered.Where(r => !string.IsNullOrWhiteSpace(r)));
        foreach (var dir in new[] { roamingAppData, localAppData })
            roots.AddRange(DropboxRoots(Path.Combine(dir, "Dropbox", "info.json")));
        roots.AddRange(WellKnownFolders(profile));
        return roots.Select(r => r.Trim().TrimEnd('\\'))
            .Where(r => Path.IsPathFullyQualified(r) && r.Length > 3)
            .Distinct(StringComparer.OrdinalIgnoreCase).ToList();
    }

    /// <summary>SyncRootManager 레지스트리(읽기 전용)의 모든 사용자 동기화 루트 경로.</summary>
    public static List<string> RegisteredSyncRoots()
    {
        var list = new List<string>();
        try
        {
            using var hklm = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64);
            using var mgr = hklm.OpenSubKey(SyncRootManagerKey);
            if (mgr is null) return list;
            foreach (var id in mgr.GetSubKeyNames())
            {
                try
                {
                    using var users = mgr.OpenSubKey(id + @"\UserSyncRoots");
                    if (users is null) continue;
                    foreach (var sid in users.GetValueNames())
                        if (users.GetValue(sid) is string path && path.Length > 0) list.Add(path);
                }
                catch (Exception e) when (e is System.Security.SecurityException or UnauthorizedAccessException or IOException)
                {
                }
            }
        }
        catch (Exception e) when (e is System.Security.SecurityException or UnauthorizedAccessException or IOException)
        {
        }
        return list;
    }

    /// <summary>Dropbox <c>info.json</c>의 <c>{"personal":{"path":…},"business":{"path":…}}</c>. 없거나 깨졌으면 빈 목록.</summary>
    public static List<string> DropboxRoots(string infoJsonPath)
    {
        var list = new List<string>();
        try
        {
            var fi = new FileInfo(infoJsonPath);
            if (!fi.Exists || fi.Length > 64 * 1024) return list;
            list.AddRange(ParseDropboxInfo(File.ReadAllText(infoJsonPath)));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
        }
        return list;
    }

    public static List<string> ParseDropboxInfo(string json)
    {
        var list = new List<string>();
        try
        {
            using var doc = JsonDocument.Parse(json);
            if (doc.RootElement.ValueKind != JsonValueKind.Object) return list;
            foreach (var account in doc.RootElement.EnumerateObject())
            {
                if (account.Value.ValueKind == JsonValueKind.Object
                    && account.Value.TryGetProperty("path", out var p) && p.ValueKind == JsonValueKind.String
                    && p.GetString() is { Length: > 0 } path)
                    list.Add(path);
            }
        }
        catch (JsonException)
        {
        }
        return list;
    }

    /// <summary>프로필 바로 아래의 잘 알려진 동기화 폴더(이름만 본다 — 열지 않는다).</summary>
    public static List<string> WellKnownFolders(string profile)
    {
        var list = new List<string>();
        try
        {
            foreach (var dir in Directory.EnumerateDirectories(profile))
            {
                string name = Path.GetFileName(dir);
                if (WellKnownFolderPrefixes.Any(p => name.Equals(p, StringComparison.OrdinalIgnoreCase)
                                                     || name.StartsWith(p + " ", StringComparison.OrdinalIgnoreCase)
                                                     || name.StartsWith(p + "(", StringComparison.OrdinalIgnoreCase)))
                    list.Add(dir);
            }
        }
        catch (Exception e) when (e is UnauthorizedAccessException or IOException)
        {
        }
        return list;
    }
}
