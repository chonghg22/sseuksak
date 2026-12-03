using System.Text.Json;

namespace Sweeply.Core.Tests;

public class ScannerTests
{
    [Fact]
    public void ChromiumProfilesComeFromLocalStateAndFolders()
    {
        using var fp = new FakeProfile();
        var ud = fp.Local(@"Google\Chrome\User Data");
        fp.Write(Path.Combine(ud, "Local State"), """{"profile":{"info_cache":{"Profile 3":{},"..":{},"Work":{}}}}""");
        Directory.CreateDirectory(Path.Combine(ud, "Profile 7"));
        Directory.CreateDirectory(Path.Combine(ud, "Crashpad"));
        var names = JunkScanner.ChromiumProfiles(ud);
        Assert.Contains("Profile 3", names);
        Assert.Contains("Work", names);
        Assert.Contains("Profile 7", names);
        Assert.DoesNotContain("..", names);
        Assert.DoesNotContain("Crashpad", names);
    }

    [Fact]
    public void BrokenLocalStateFallsBackToFolders()
    {
        using var fp = new FakeProfile();
        var ud = fp.Local(@"Microsoft\Edge\User Data");
        fp.Write(Path.Combine(ud, "Local State"), "{not json");
        Directory.CreateDirectory(Path.Combine(ud, "Default"));
        Assert.Equal(["Default"], JunkScanner.ChromiumProfiles(ud));
    }

    [Fact]
    public void CacheRootThatIsAJunctionIsReportedAndSkipped()
    {
        using var fp = new FakeProfile();
        var docs = fp.P("Documents");
        fp.Write(Path.Combine(docs, "work.docx"), new string('w', 100));
        Links.Junction(fp.Local("CrashDumps"), docs);
        var scan = new JunkScanner(fp.Locations).Scan();
        Assert.Empty(scan.ItemsIn(JunkCategory.crashDumps));
        Assert.Contains(scan.SkippedRoots, s => s.Path.EndsWith("CrashDumps"));
    }

    [Fact]
    public void MovedCachesAreInfoOnly()
    {
        using var fp = new FakeProfile();
        var moved = fp.Area.Dir("npm-elsewhere");
        fp.Write(Path.Combine(moved, @"_cacache\x"), new string('n', 100));
        var loc = fp.Locations with { Overrides = new Dictionary<string, string> { ["npm_config_cache"] = moved } };
        var scan = new JunkScanner(loc).Scan();
        var npm = Assert.Single(scan.Items, i => i.Name == "npm 캐시");
        Assert.Equal(Safety.infoOnly, npm.Safety);
        Assert.False(npm.IsRemovable);
    }

    [Fact]
    public void JsonReportHasCategoryTotals()
    {
        using var fp = new FakeProfile();
        fp.Write(fp.Local(@"CrashDumps\a.dmp"), new string('d', 1234));
        fp.Write(fp.Local(@"npm-cache\_cacache\x"), new string('n', 100));
        var report = Sweeply.Scan.JunkReport.From(new JunkScanner(fp.Locations).Scan());
        var dumps = Assert.Single(report.Categories, c => c.Id == JunkCategory.crashDumps);
        Assert.Equal(1234, dumps.TotalBytes);
        Assert.Equal(1234, dumps.DefaultSelectedBytes);
        var dev = Assert.Single(report.Categories, c => c.Id == JunkCategory.developerCaches);
        Assert.Equal(100, dev.RemovableBytes);
        Assert.Equal(0, dev.DefaultSelectedBytes);
        Assert.True(report.ReadOnly);
    }
}

public class AppInventoryTests
{
    private static UninstallRecord R(string key, string name, string? uninstall, AppSource src = AppSource.win32Machine64,
        int system = 0, string? parent = null, string? release = null, string? publisher = "Pub") => new()
    {
        Source = src, KeyName = key, DisplayName = name, UninstallString = uninstall, SystemComponent = system,
        ParentKeyName = parent, ReleaseType = release, Publisher = publisher,
    };

    [Fact]
    public void FiltersSystemComponentsUpdatesAndMissingUninstallers()
    {
        var msiexec = @"MsiExec.exe /X{11111111-2222-3333-4444-555555555555}";
        var apps = AppInventory.Build(
        [
            R("a", "App A", msiexec),
            R("b", "Hidden", msiexec, system: 1),
            R("c", "KB123", msiexec, parent: "Office"),
            R("d", "Security Update", msiexec, release: "Security Update"),
            R("e", "No Uninstaller", null),
            R("f", "App A", msiexec, src: AppSource.win32Machine32),
            R("g", "", msiexec),
        ], []);
        var a = Assert.Single(apps);
        Assert.Equal("App A", a.Name);
        Assert.Equal(UninstallKind.msiexec, a.UninstallKind);
        Assert.Equal([AppSource.win32Machine32], a.AlsoIn);
    }

    [Theory]
    [InlineData(@"cmd /c del C:\x", UninstallKind.manual)]
    [InlineData(@"rundll32.exe dfshim.dll,ShArpMaintain app.application", UninstallKind.manual)]
    [InlineData(@"""C:\Program Files\X\uninst.bat""", UninstallKind.manual)]
    [InlineData(@"uninstall.exe /S", UninstallKind.manual)]
    [InlineData(@"""C:\Program Files\X\does-not-exist.exe"" /S", UninstallKind.manual)]
    [InlineData(@"""%SystemRoot%\System32\msiexec.exe"" /x {GUID}", UninstallKind.msiexec)]
    public void ClassifiesUninstallCommandsWithoutRunningThem(string cmd, UninstallKind expected)
    {
        Assert.Equal(expected, AppInventory.ClassifyUninstall(cmd, false).Kind);
    }

    [Fact]
    public void ExistingExeWithSpacesAndArgsIsExecutable()
    {
        var (kind, _) = AppInventory.ClassifyUninstall(@"""C:\Program Files\My App\unins000.exe"" /SILENT", false,
            p => p == @"C:\Program Files\My App\unins000.exe");
        Assert.Equal(UninstallKind.executable, kind);
        // 따옴표 없는 공백 경로는 첫 토큰이 C:\Program 이라 실행 파일이 아니다 → 안내만
        var (kind2, _) = AppInventory.ClassifyUninstall(@"C:\Program Files\My App\unins000.exe /SILENT", false, _ => true);
        Assert.Equal(UninstallKind.manual, kind2);
    }

    [Fact]
    public void MsixFrameworksAreHiddenAndSystemPackagesAreNotRemovable()
    {
        var apps = AppInventory.Build([],
        [
            new PackageRecord { FullName = "f", FamilyName = "f", DisplayName = "VCLibs", IsFramework = true },
            new PackageRecord { FullName = "r", FamilyName = "r", DisplayName = "Lang", IsResourcePackage = true },
            new PackageRecord { FullName = "s", FamilyName = "s", DisplayName = "Shell", IsSystemSigned = true },
            new PackageRecord { FullName = "b", FamilyName = "b", DisplayName = "Edge", InUninstallBlocklist = true },
            new PackageRecord { FullName = "n", FamilyName = "n", DisplayName = "Notes" },
        ]);
        Assert.Equal(3, apps.Count);
        Assert.Equal(UninstallKind.none, apps.Single(a => a.Name == "Shell").UninstallKind);
        Assert.Equal(UninstallKind.none, apps.Single(a => a.Name == "Edge").UninstallKind);
        Assert.Contains("차단", apps.Single(a => a.Name == "Edge").UninstallNote);
        Assert.Equal(UninstallKind.msixPackage, apps.Single(a => a.Name == "Notes").UninstallKind);
    }

    /// <summary>
    /// 이 PC(또는 CI 러너)의 실제 패키지에서 NonRemovable 판정이 <c>Get-AppxPackage</c>의 NonRemovable과 하나도 다르지 않은지(읽기만 한다).
    /// </summary>
    [Fact]
    public void MsixNonRemovableMatchesGetAppxPackageExactly()
    {
        var errors = new List<string>();
        var ours = AppInventory.ReadPackages(errors).ToDictionary(p => p.FullName, p => p.NonRemovable, StringComparer.OrdinalIgnoreCase);
        if (ours.Count == 0) Assert.Skip("이 환경에는 MSIX 패키지가 없음: " + string.Join("; ", errors));
        var (code, output) = Links.Run("powershell.exe", "-NoProfile", "-NonInteractive", "-Command",
            "Get-AppxPackage | ForEach-Object { $_.PackageFullName + '|' + $_.NonRemovable }");
        Assert.True(code == 0, output);
        var theirs = output.Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Select(l => l.Split('|')).Where(a => a.Length == 2)
            .ToDictionary(a => a[0], a => bool.Parse(a[1]), StringComparer.OrdinalIgnoreCase);
        var compared = ours.Keys.Intersect(theirs.Keys, StringComparer.OrdinalIgnoreCase).ToList();
        Assert.True(compared.Count > 0, "비교할 패키지가 없음");
        var diff = compared.Where(k => ours[k] != theirs[k]).Select(k => $"{k}: 우리 {ours[k]} / Get-AppxPackage {theirs[k]}").ToList();
        Assert.True(diff.Count == 0, string.Join("\n", diff));
        Assert.Contains(compared, k => theirs[k]); // 시스템 패키지가 적어도 하나는 있다
    }

    [Fact]
    public void RealInventoryReadsWithoutThrowing()
    {
        var r = AppInventory.Scan(includeMsix: true);
        Assert.NotNull(r.Apps);
        Assert.All(r.Apps, a => Assert.False(string.IsNullOrWhiteSpace(a.Name)));
    }
}

public class CliTests
{
    [Fact]
    public void UsageAndUnknownCommands()
    {
        var o = new StringWriter();
        var e = new StringWriter();
        Assert.Equal(2, Sweeply.Scan.Program.Run([], o, e));
        Assert.Equal(2, Sweeply.Scan.Program.Run(["delete"], o, e));
        Assert.Equal(2, Sweeply.Scan.Program.Run(["junk", "--force"], o, e));
        Assert.Equal(0, Sweeply.Scan.Program.Run(["--help"], o, e));
    }

    [Fact]
    public void AppsJsonIsValid()
    {
        var o = new StringWriter();
        Assert.Equal(0, Sweeply.Scan.Program.Run(["apps", "--json", "--no-msix"], o, new StringWriter()));
        using var doc = JsonDocument.Parse(o.ToString());
        Assert.Equal(JsonValueKind.Array, doc.RootElement.GetProperty("apps").ValueKind);
    }
}

/// <summary>
/// 이 PC 프로필의 실제 정션(사용자가 만든, 다른 드라이브로 가는 것)을 읽기 전용으로만 확인한다.
/// 정션 너머는 열지도 나열하지도 않는다. 그런 정션이 없으면(CI 등) 건너뛴다.
/// </summary>
public class RealProfileJunctionTests
{
    [Fact]
    public void RealProfileJunctionIsNotFollowed_ReadOnly()
    {
        var profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        // 프로필 맨 위의 reparse point 중 숨김 · 시스템이 아닌 것(호환용 정션이 아닌, 사용자가 만든 것)
        var links = (FileWalker.Children(profile) ?? [])
            .Where(c => c.IsReparsePoint && c.IsDirectory && !c.IsCloudOrOffline
                        && (c.Attributes & (Native.Win32.FILE_ATTRIBUTE_HIDDEN | Native.Win32.FILE_ATTRIBUTE_SYSTEM)) == 0
                        && !c.Name.StartsWith("OneDrive", StringComparison.OrdinalIgnoreCase))
            .ToList();
        if (links.Count == 0) Assert.Skip("이 PC 프로필에 사용자가 만든 정션이 없음");
        var guard = new PathGuard([profile], UserLocations.Current.ProtectedFolders(), UserLocations.Current.CloudRoots);
        foreach (var link in links)
        {
            // 정션 너머의 경로: 열기 전에 조상 검사에서 거부(정션 대상은 열지 않는다)
            var beyond = guard.Check(Path.Combine(link.FullPath, "sweeply-probe-that-does-not-exist"));
            Assert.Equal(PathRejection.AncestorReparsePoint, beyond.Rejection);
            // 정션 자체: 링크로 열린다(최종 경로가 대상 드라이브가 아니라 프로필 안의 링크 자신)
            var self = guard.Check(link.FullPath);
            Assert.True(self.Ok, self.Rejection.ToString());
            Assert.Equal(GuardedKind.ReparsePoint, self.Kind);
            Assert.StartsWith(profile, self.FinalPath!, StringComparison.OrdinalIgnoreCase);
            // 크기 재기 · 걷기도 들어가지 않는다
            var m = FileWalker.Measure(link.FullPath);
            Assert.Equal(0, m.Bytes);
            Assert.Equal(1, m.SkippedReparsePoints);
        }
    }
}
