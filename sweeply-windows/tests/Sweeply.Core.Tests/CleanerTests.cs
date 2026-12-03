namespace Sweeply.Core.Tests;

/// <summary>
/// 실제로 파일을 지우는 시험. 모두 <see cref="FakeProfile"/>(임시 폴더) 안에서만 지운다.
/// 바깥 표식 파일(<c>outside\keep.txt</c>, 문서 · OneDrive · 정션 대상)이 그대로인지 확인한다.
/// </summary>
public class CleanerTests
{
    private static readonly DateTime Old = DateTime.Now.AddDays(-30);

    /// <summary>가짜 프로필에 정크와 함정을 깐다.</summary>
    private static Dictionary<string, string> Seed(FakeProfile fp)
    {
        var m = new Dictionary<string, string>();
        // 브라우저: Chrome은 Default가 없고 Local State에 "Profile 1"
        var chromeUd = fp.Local(@"Google\Chrome\User Data");
        fp.Write(Path.Combine(chromeUd, "Local State"), """{"profile":{"info_cache":{"Profile 1":{"name":"me"}}}}""");
        m["chromeCache"] = fp.Write(Path.Combine(chromeUd, @"Profile 1\Cache\Cache_Data\data_0"), new string('c', 5000));
        m["chromeCookies"] = fp.Write(Path.Combine(chromeUd, @"Profile 1\Network\Cookies"), "cookie");
        m["chromeHistory"] = fp.Write(Path.Combine(chromeUd, @"Profile 1\History"), "history");
        m["edgeGpu"] = fp.Write(fp.Local(@"Microsoft\Edge\User Data\Default\GPUCache\data_1"), new string('e', 3000));
        // 앱 캐시(Electron) — 읽기 전용 파일 포함
        m["codeCache"] = fp.Write(fp.Roaming(@"Code\Cache\Cache_Data\f_000001"), new string('v', 2000));
        File.SetAttributes(m["codeCache"], FileAttributes.ReadOnly);
        m["codeSettings"] = fp.Write(fp.Roaming(@"Code\User\settings.json"), "{}");
        // Temp: 오래된 것 / 최근 것 / 최근 파일이 든 오래된 폴더
        m["tempOld"] = fp.Write(fp.Local(@"Temp\old.tmp"), new string('o', 1000), Old);
        m["tempNew"] = fp.Write(fp.Local(@"Temp\new.tmp"), "n");
        m["tempMixedOld"] = fp.Write(fp.Local(@"Temp\mixed\a.tmp"), "a", Old);
        m["tempMixedNew"] = fp.Write(fp.Local(@"Temp\mixed\b.tmp"), "b");
        Directory.SetLastWriteTime(fp.Local(@"Temp\mixed"), Old);
        m["tempOldDirFile"] = fp.Write(fp.Local(@"Temp\olddir\x.tmp"), "x", Old);
        Directory.SetLastWriteTime(fp.Local(@"Temp\olddir"), Old);
        // 썸네일: thumbcache만, iconcache는 아님
        m["thumb"] = fp.Write(fp.Local(@"Microsoft\Windows\Explorer\thumbcache_256.db"), new string('t', 4000));
        m["iconcache"] = fp.Write(fp.Local(@"Microsoft\Windows\Explorer\iconcache_256.db"), "icon");
        // 덤프 · npm(주의) · pnpm(안내)
        m["dump"] = fp.Write(fp.Local(@"CrashDumps\app.exe.123.dmp"), new string('d', 6000));
        m["npm"] = fp.Write(fp.Local(@"npm-cache\_cacache\content-v2\sha512\ab\cd"), new string('n', 7000));
        m["npmLogs"] = fp.Write(fp.Local(@"npm-cache\_logs\debug.log"), "log");
        m["pnpm"] = fp.Write(fp.Local(@"pnpm\store\v3\files\00\abc"), new string('p', 900));
        // 바깥 표식
        m["outsideKeep"] = fp.Write(Path.Combine(fp.Outside, "keep.txt"), "keep");
        m["docs"] = fp.Write(fp.P(@"Documents\보고서.docx"), "report");
        m["onedrive"] = fp.Write(fp.P(@"OneDrive\사진\photo.jpg"), "photo");
        // 캐시 안의 정션 → 바깥 폴더(정리하면 링크만 사라지고 바깥은 그대로)
        Links.Junction(Path.Combine(chromeUd, @"Profile 1\Cache\evil-junction"), fp.Outside);
        return m;
    }

    [Fact]
    public void FakeProfileEndToEnd_CleansJunkAndKeepsEverythingElse()
    {
        using var fp = new FakeProfile();
        var m = Seed(fp);
        var scan = new JunkScanner(fp.Locations).Scan();

        // 스캔 결과: 분류 · 등급 · 기본 선택
        var chrome = Assert.Single(scan.Items, i => i.Name == "Chrome · Profile 1 · Cache");
        Assert.Equal(Safety.safe, chrome.Safety);
        Assert.Contains(scan.Items, i => i.Category == JunkCategory.appCaches && i.Name.StartsWith("VS Code"));
        var temp = Assert.Single(scan.ItemsIn(JunkCategory.tempFiles));
        Assert.Contains(m["tempOld"], temp.Targets);
        Assert.Contains(Path.GetDirectoryName(m["tempOldDirFile"])!, temp.Targets);
        Assert.DoesNotContain(m["tempNew"], temp.Targets);
        Assert.DoesNotContain(Path.GetDirectoryName(m["tempMixedNew"])!, temp.Targets);
        var thumb = Assert.Single(scan.ItemsIn(JunkCategory.thumbnailCache));
        Assert.Equal([m["thumb"]], thumb.Targets);
        var npm = Assert.Single(scan.Items, i => i.Name == "npm 캐시");
        Assert.Equal(Safety.caution, npm.Safety);
        Assert.DoesNotContain(npm.Id, scan.DefaultSelection);
        var pnpm = Assert.Single(scan.Items, i => i.Name == "pnpm 저장소");
        Assert.False(pnpm.IsRemovable);
        Assert.Empty(scan.ItemsIn(JunkCategory.recycleBin)); // 가짜 프로필은 PC 전체 정보를 읽지 않는다

        // 전부 선택(안내 항목 포함) → 정리
        var cleaner = new Cleaner(fp.Locations, new FakeTrasher(fp.Area.Dir("bin")));
        var report = cleaner.Clean(scan.Items.Select(i => i.Id).ToHashSet(), scan);

        foreach (var k in new[] { "chromeCache", "edgeGpu", "codeCache", "tempOld", "tempOldDirFile", "thumb", "dump", "npm" })
            Assert.False(File.Exists(m[k]), $"{k}가 지워져야 함");
        foreach (var k in new[] { "chromeCookies", "chromeHistory", "codeSettings", "tempNew", "tempMixedOld", "tempMixedNew",
                     "iconcache", "npmLogs", "pnpm", "outsideKeep", "docs", "onedrive" })
            Assert.True(File.Exists(m[k]), $"{k}는 남아야 함");
        Assert.False(Directory.Exists(Path.Combine(fp.Local(@"Google\Chrome\User Data"), @"Profile 1\Cache\evil-junction")));
        Assert.True(Directory.Exists(fp.Local(@"Google\Chrome\User Data\Profile 1\Cache")), "루트 자체는 남는다");
        Assert.True(report.FreedBytes >= 5000 + 3000 + 2000 + 1000 + 4000 + 6000 + 7000);
        Assert.Contains(report.SkippedItems, s => s.Path == "pnpm 저장소");
        Assert.Empty(report.PermanentlyDeleted);
    }

    [Fact]
    public void UnknownIdsAndInfoItemsAreSkipped()
    {
        using var fp = new FakeProfile();
        var m = Seed(fp);
        var scan = new JunkScanner(fp.Locations).Scan();
        var report = new Cleaner(fp.Locations, new FakeTrasher(fp.Area.Dir("bin")))
            .Clean(new HashSet<string> { @"browserCaches:C:\Windows", "nope" }, scan);
        Assert.Equal(0, report.ProcessedCount);
        Assert.Equal(2, report.SkippedItems.Count);
        Assert.True(File.Exists(m["chromeCache"]));
    }

    [Fact]
    public void ForgedScanResultCannotDeleteOutsideOrProtected()
    {
        using var fp = new FakeProfile();
        var m = Seed(fp);
        var root = fp.Local(@"CrashDumps");
        // 루트를 허용된 곳으로 두고 목표에 바깥 경로 · 정션 너머 · 루트 자체 · 상대 경로를 섞은 위조 결과
        var forged = new JunkScanResult
        {
            ScannedAt = DateTimeOffset.Now,
            Items =
            [
                new JunkItem
                {
                    Id = "x", Category = JunkCategory.crashDumps, Name = "forged", DisplayPath = "x", Safety = Safety.safe, Root = root,
                    Targets = [m["outsideKeep"], m["docs"], m["onedrive"], root, @"..\..\outside\keep.txt",
                        Path.Combine(fp.Local(@"Google\Chrome\User Data\Profile 1\Cache\evil-junction"), "keep.txt"), fp.Profile, @"C:\"],
                },
            ],
        };
        var report = new Cleaner(fp.Locations).Clean(new HashSet<string> { "x" }, forged);
        Assert.Equal(0, report.ProcessedCount);
        Assert.Equal(8, report.SkippedItems.Count);
        Assert.True(File.Exists(m["outsideKeep"]));
        Assert.True(File.Exists(m["docs"]));
        Assert.True(File.Exists(m["onedrive"]));
        Assert.True(File.Exists(m["dump"]));
    }

    private static JunkScanResult Forge(string root, params string[] targets) => new()
    {
        ScannedAt = DateTimeOffset.Now,
        Items =
        [
            new JunkItem
            {
                Id = "x", Category = JunkCategory.crashDumps, Name = "forged", DisplayPath = "x", Safety = Safety.safe,
                Root = root, Targets = targets,
            },
        ],
    };

    /// <summary>리뷰 B1 탐침: 위조한 결과의 Root를 문서 폴더 · 프로필 · AppData로 두면 그 아래를 지울 수 있었다.</summary>
    [Fact]
    public void ForgedRootIsNotTrusted_DocumentsProfileAppData()
    {
        using var fp = new FakeProfile();
        var m = Seed(fp);
        var cleaner = new Cleaner(fp.Locations);
        foreach (var (root, target) in new[]
                 {
                     (fp.P("Documents"), m["docs"]),
                     (fp.Profile, fp.P("Documents")),
                     (fp.Profile, fp.P("OneDrive")),
                     (Path.Combine(fp.Profile, "AppData"), fp.P(@"AppData\Roaming")),
                     (fp.Roaming("Code"), fp.Roaming(@"Code\User")),
                     (fp.Outside, m["outsideKeep"]),
                 })
        {
            var report = cleaner.Clean(new HashSet<string> { "x" }, Forge(root, target));
            Assert.Equal(0, report.ProcessedCount);
            Assert.Equal("스캐너가 정한 정크 폴더가 아님", Assert.Single(report.SkippedItems).Reason);
        }
        foreach (var k in new[] { "docs", "onedrive", "outsideKeep", "codeSettings", "chromeCookies" })
            Assert.True(File.Exists(m[k]), $"{k}는 남아야 함");
    }

    [Fact]
    public void ForgedTargetsUnderARealRootAreRecheckedAgainstTheCategoryRules()
    {
        using var fp = new FakeProfile();
        var m = Seed(fp);
        var nested = fp.Write(fp.Local(@"CrashDumps\sub\deep.dmp"), "deep");
        var cleaner = new Cleaner(fp.Locations);
        // 썸네일 루트에 iconcache(지우지 않는 항목)를 끼워 넣음
        var r1 = cleaner.Clean(new HashSet<string> { "x" }, Forge(fp.Local(@"Microsoft\Windows\Explorer"), m["iconcache"]));
        Assert.Equal("이 분류에서 지우는 항목이 아님", Assert.Single(r1.SkippedItems).Reason);
        // Temp 루트에 최근 항목을 끼워 넣음(7일 조건을 정리 때 다시 본다)
        var r2 = cleaner.Clean(new HashSet<string> { "x" }, Forge(fp.Locations.Temp, m["tempNew"], Path.GetDirectoryName(m["tempMixedNew"])!));
        Assert.Equal(2, r2.SkippedItems.Count);
        Assert.All(r2.SkippedItems, s => Assert.Equal("최근에 바뀐 임시 항목이라 건너뜀", s.Reason));
        // 루트 바로 아래가 아닌 깊은 경로
        var r3 = cleaner.Clean(new HashSet<string> { "x" }, Forge(fp.Local("CrashDumps"), nested));
        Assert.Equal("정크 폴더 바로 아래 항목이 아님", Assert.Single(r3.SkippedItems).Reason);
        foreach (var f in new[] { m["iconcache"], m["tempNew"], m["tempMixedNew"], nested }) Assert.True(File.Exists(f));
        // 진짜 항목은 그대로 지워진다
        var ok = cleaner.Clean(new HashSet<string> { "x" }, Forge(fp.Local("CrashDumps"), m["dump"]));
        Assert.Equal(1, ok.ProcessedCount);
        Assert.False(File.Exists(m["dump"]));
    }

    [Fact]
    public void TempPointingAtTheProfileIsNeverAJunkRoot()
    {
        using var fp = new FakeProfile();
        var docs = fp.Write(fp.P(@"Documents\보고서.docx"), "report", Old);
        var oldFile = fp.Write(fp.P("old.txt"), "old", Old);
        var loc = fp.Locations with { Temp = fp.Profile };
        var scan = new JunkScanner(loc).Scan();
        Assert.Empty(scan.ItemsIn(JunkCategory.tempFiles));
        Assert.Contains(scan.SkippedRoots, s => s.Reason.Contains("TEMP"));
        var report = new Cleaner(loc).Clean(new HashSet<string> { "x" }, Forge(fp.Profile, oldFile, fp.P("Documents")));
        Assert.Equal(0, report.ProcessedCount);
        Assert.True(File.Exists(docs));
        Assert.True(File.Exists(oldFile));
    }

    [Fact]
    public void SwappingAFolderForAJunctionAfterScanDeletesOnlyTheLink()
    {
        using var fp = new FakeProfile();
        var m = Seed(fp);
        var scan = new JunkScanner(fp.Locations).Scan();
        var item = Assert.Single(scan.ItemsIn(JunkCategory.crashDumps));
        // 스캔과 정리 사이에 목표 하나를 바깥 폴더로 가는 정션으로 바꿔치기
        var target = Assert.Single(item.Targets);
        File.Delete(target);
        Links.Junction(target, fp.Outside);
        var report = new Cleaner(fp.Locations).Clean(new HashSet<string> { item.Id }, scan);
        Assert.Equal(1, report.ProcessedCount);
        Assert.False(Directory.Exists(target));
        Assert.True(File.Exists(m["outsideKeep"]));
    }

    [Fact]
    public void SwappingTheRootForAJunctionAfterScanDeletesNothing()
    {
        using var fp = new FakeProfile();
        var m = Seed(fp);
        var scan = new JunkScanner(fp.Locations).Scan();
        var item = Assert.Single(scan.ItemsIn(JunkCategory.crashDumps));
        // 루트(CrashDumps)를 치우고 바깥 폴더(같은 이름의 파일이 있는)로 가는 정션으로 바꾼다
        var decoy = fp.Write(Path.Combine(fp.Outside, Path.GetFileName(item.Targets[0])), "decoy");
        File.Delete(item.Targets[0]);
        Directory.Delete(item.Root!);
        Links.Junction(item.Root!, fp.Outside);
        var report = new Cleaner(fp.Locations).Clean(new HashSet<string> { item.Id }, scan);
        Assert.Equal(0, report.ProcessedCount);
        Assert.True(File.Exists(decoy));
        Assert.True(File.Exists(m["outsideKeep"]));
    }

    [Fact]
    public void SymlinksInsideCacheAreRemovedAsLinksOnly()
    {
        using var fp = new FakeProfile();
        var root = fp.Local("CrashDumps");
        Directory.CreateDirectory(root);
        var keepFile = fp.Write(Path.Combine(fp.Outside, "keep.txt"));
        var keepDir = fp.Area.Dir("outside", "dir");
        var keepInDir = fp.Write(Path.Combine(keepDir, "inner.txt"));
        Links.RequireSymlink(Path.Combine(root, "file-link"), keepFile, directory: false);
        Links.RequireSymlink(Path.Combine(root, "dir-link"), keepDir, directory: true);
        fp.Write(Path.Combine(root, "real.dmp"), "dump");
        var scan = new JunkScanner(fp.Locations).Scan();
        var item = Assert.Single(scan.ItemsIn(JunkCategory.crashDumps));
        Assert.Equal(3, item.Targets.Count);
        var report = new Cleaner(fp.Locations).Clean(new HashSet<string> { item.Id }, scan);
        Assert.Equal(3, report.ProcessedCount);
        Assert.Empty(Directory.EnumerateFileSystemEntries(root));
        Assert.True(File.Exists(keepFile));
        Assert.True(File.Exists(keepInDir));
    }

    [Fact]
    public void LockedFilesAreSkippedAsInUse()
    {
        using var fp = new FakeProfile();
        var root = fp.Local("CrashDumps");
        var locked = fp.Write(Path.Combine(root, @"dir\locked.dmp"), "locked");
        var free = fp.Write(Path.Combine(root, @"dir\free.dmp"), "free");
        var lone = fp.Write(Path.Combine(root, "lone.dmp"), "lone");
        var scan = new JunkScanner(fp.Locations).Scan();
        var item = Assert.Single(scan.ItemsIn(JunkCategory.crashDumps));
        CleanReport report;
        using (new FileStream(locked, FileMode.Open, FileAccess.Read, FileShare.None))
            report = new Cleaner(fp.Locations).Clean(new HashSet<string> { item.Id }, scan);
        Assert.True(File.Exists(locked));
        Assert.False(File.Exists(free));
        Assert.False(File.Exists(lone));
        var skipped = Assert.Single(report.SkippedItems);
        Assert.Contains("사용 중", skipped.Reason);
        Assert.Equal(1, report.ProcessedCount);
    }

    [Fact]
    public void LongPathsInsideATargetAreDeleted()
    {
        using var fp = new FakeProfile();
        var root = fp.Local("CrashDumps");
        var deepDir = Path.Combine(root, "deep", new string('a', 100), new string('b', 100), new string('c', 100));
        Directory.CreateDirectory(deepDir);
        var deepFile = Path.Combine(deepDir, "f.dmp");
        File.WriteAllText(deepFile, "deep");
        Assert.True(deepFile.Length > 300);
        var scan = new JunkScanner(fp.Locations).Scan();
        var item = Assert.Single(scan.ItemsIn(JunkCategory.crashDumps));
        var report = new Cleaner(fp.Locations).Clean(new HashSet<string> { item.Id }, scan);
        Assert.Equal(1, report.ProcessedCount);
        Assert.False(Directory.Exists(Path.Combine(root, "deep")));
    }

    [Fact]
    public void LongPathTopLevelTargetIsSkipped()
    {
        using var fp = new FakeProfile();
        var root = fp.Local("CrashDumps");
        var longDir = Path.Combine(root, new string('x', 150), new string('y', 150));
        Directory.CreateDirectory(longDir);
        var cleaner = new Cleaner(fp.Locations);
        var report = cleaner.Remove([longDir], Cleaner.Mode.Delete, cleaner.DeleteGuard([root]));
        Assert.Contains(report.SkippedItems, s => s.Reason == "경로가 너무 김");
        Assert.True(Directory.Exists(longDir));
    }

    [Fact]
    public void CloudFilesAreNeitherCountedNorDeleted()
    {
        using var fp = new FakeProfile();
        var root = fp.Local("CrashDumps");
        var cloud = fp.Write(Path.Combine(root, "cloud.dmp"), new string('z', 500));
        File.SetAttributes(cloud, FileAttributes.Offline);
        var inDir = fp.Write(Path.Combine(root, @"d\cloud2.dmp"), new string('z', 500));
        File.SetAttributes(inDir, FileAttributes.Offline);
        fp.Write(Path.Combine(root, "real.dmp"), "r");
        var scan = new JunkScanner(fp.Locations).Scan();
        var item = Assert.Single(scan.ItemsIn(JunkCategory.crashDumps));
        Assert.DoesNotContain(cloud, item.Targets);
        Assert.Equal(1, item.Size); // real.dmp만 센다
        var report = new Cleaner(fp.Locations).Clean(new HashSet<string> { item.Id }, scan);
        Assert.True(File.Exists(cloud));
        Assert.True(File.Exists(inDir));
        Assert.Contains(report.SkippedItems, s => s.Reason.Contains("클라우드"));
    }

    [Fact]
    public void ModesRejectEachOthersRoots()
    {
        using var fp = new FakeProfile();
        var m = Seed(fp);
        var cleaner = new Cleaner(fp.Locations, new FakeTrasher(fp.Area.Dir("bin")));
        // 휴지통 모드: AppData(정크 루트) 안은 거부
        var t = cleaner.Remove([m["dump"]], Cleaner.Mode.MoveToRecycleBin, cleaner.TrashGuard());
        Assert.Equal(PathRejection.ExcludedArea.Describe(), Assert.Single(t.SkippedItems).Reason);
        // 정크 모드: 문서 파일은 정크 루트 밖이라 거부
        var d = cleaner.Remove([m["docs"]], Cleaner.Mode.Delete, cleaner.DeleteGuard([fp.Local("CrashDumps")]));
        Assert.Equal(PathRejection.OutsideAllowedRoots.Describe(), Assert.Single(d.SkippedItems).Reason);
        Assert.True(File.Exists(m["dump"]));
        Assert.True(File.Exists(m["docs"]));
    }
}

public class RecycleTests
{
    private static LargeFileScanResult LargeScan(FakeProfile fp, long min = 1000) =>
        new LargeFileScanner(fp.Locations, minimumSize: min).Scan();

    [Fact]
    public void LargeFileScanSkipsAppDataHiddenLinksAndOneDrive()
    {
        using var fp = new FakeProfile();
        var big = fp.Write(fp.P(@"Downloads\movie.mkv"), new string('m', 5000));
        fp.Write(fp.P(@"Downloads\small.txt"), "s");
        fp.Write(fp.Local(@"Packages\x\big.bin"), new string('a', 5000));
        fp.Write(fp.P(@"OneDrive\big.bin"), new string('o', 5000));
        var hidden = fp.Write(fp.P(@"Documents\hidden.bin"), new string('h', 5000));
        File.SetAttributes(hidden, FileAttributes.Hidden);
        fp.Write(fp.P(@".gradle\big.bin"), new string('g', 5000));
        var outsideBig = fp.Write(Path.Combine(fp.Outside, "outside-big.bin"), new string('x', 5000));
        Links.Junction(fp.P("wishpay_admin_link"), fp.Outside);
        var cloud = fp.Write(fp.P(@"Documents\cloud.bin"), new string('c', 5000));
        File.SetAttributes(cloud, FileAttributes.Offline);

        var r = LargeScan(fp);
        var f = Assert.Single(r.Files);
        Assert.Equal(big, f.Path);
        Assert.Contains(r.Skipped, s => s.Path.EndsWith("wishpay_admin_link") && s.Reason.Contains("정션"));
        Assert.Contains(r.Skipped, s => s.Path.EndsWith("OneDrive"));
        Assert.True(File.Exists(outsideBig));
    }

    [Fact]
    public void MovesChosenFilesToTrashAndSkipsLinks()
    {
        using var fp = new FakeProfile();
        var big = fp.Write(fp.P(@"Downloads\movie.mkv"), new string('m', 5000));
        var scan = LargeScan(fp);
        var bin = fp.Area.Dir("bin");
        var trasher = new FakeTrasher(bin);
        var cleaner = new Cleaner(fp.Locations, trasher);
        var report = cleaner.MoveToRecycleBin(scan.Files.Select(f => f.Id).Append("forged").ToHashSet(), scan);
        Assert.Equal(1, report.ProcessedCount);
        Assert.Equal(5000, report.TrashedBytes);
        Assert.False(File.Exists(big));
        Assert.Single(Directory.GetFiles(bin));
        Assert.Contains(report.SkippedItems, s => s.Path == "forged");

        // 링크는 옮기지 않는다
        var target = fp.Write(Path.Combine(fp.Outside, "keep.txt"));
        Links.Junction(fp.P(@"Downloads\link"), fp.Outside);
        var r2 = cleaner.Remove([fp.P(@"Downloads\link")], Cleaner.Mode.MoveToRecycleBin, cleaner.TrashGuard());
        Assert.Contains("정션", Assert.Single(r2.SkippedItems).Reason);
        Assert.True(File.Exists(target));
    }

    [Fact]
    public void RefusesWhenRecycleBinIsUnavailableAndReportsSilentPermanentDelete()
    {
        using var fp = new FakeProfile();
        var a = fp.Write(fp.P(@"Downloads\a.bin"), new string('a', 5000));
        var b = fp.Write(fp.P(@"Downloads\b.bin"), new string('b', 5000));
        var scan = LargeScan(fp);
        var trasher = new FakeTrasher(fp.Area.Dir("bin")) { Refuse = "이 드라이브는 휴지통이 꺼져 있어 옮기지 않음(영구 삭제 방지)" };
        var cleaner = new Cleaner(fp.Locations, trasher);
        var aId = scan.Files.Single(f => f.Path == a).Id;
        var r1 = cleaner.MoveToRecycleBin(new HashSet<string> { aId }, scan);
        Assert.Equal(0, r1.ProcessedCount);
        Assert.True(File.Exists(a)); // ① 미리 확인에서 거절되면 아무것도 하지 않는다

        trasher.Refuse = null;
        trasher.Outcome = TrashOutcome.DeletedPermanently; // ③ 셸이 휴지통 대신 영구 삭제한 경우
        var bId = scan.Files.Single(f => f.Path == b).Id;
        var r2 = cleaner.MoveToRecycleBin(new HashSet<string> { bId }, scan);
        Assert.Single(r2.PermanentlyDeleted);
        Assert.Contains(r2.Notes, n => n.Contains("영구 삭제"));
        Assert.Equal(0, r2.TrashedBytes);
    }

    [Fact]
    public void RealShellRecycleBin_CIOnly()
    {
        if (Environment.GetEnvironmentVariable("SWEEPLY_TEST_REAL_RECYCLE") != "1")
            Assert.Skip("실제 휴지통 시험은 CI에서만(SWEEPLY_TEST_REAL_RECYCLE=1). 사용자 휴지통을 어지럽히지 않는다.");
        using var fp = new FakeProfile();
        var file = fp.Write(fp.P(@"Downloads\sweeply-recycle-test.bin"), new string('r', 5000));
        var trasher = new ShellTrasher();
        Assert.Null(trasher.CanRecycle(file, 5000));
        var scan = LargeScan(fp);
        var report = new Cleaner(fp.Locations, trasher).MoveToRecycleBin(scan.Files.Select(f => f.Id).ToHashSet(), scan);
        Assert.True(report.ProcessedCount == 1,
            "건너뜀: " + string.Join("; ", report.SkippedItems.Select(s => $"{s.Path} → {s.Reason}")));
        Assert.Empty(report.PermanentlyDeleted);
        Assert.False(File.Exists(file));
    }
}
