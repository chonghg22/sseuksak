namespace Sweeply.Core.Tests;

/// <summary>
/// 휴지통 비우기(스마트 스캔의 '주의' 항목). 실제 휴지통은 절대 비우지 않는다 — 모두 가짜 비우기(<see cref="FakeEmptier"/>)로 시험한다.
/// </summary>
public class RecycleBinEmptyTests
{
    private sealed class FakeEmptier : IRecycleBinEmptier
    {
        public Dictionary<string, long> Bins { get; } = new(StringComparer.OrdinalIgnoreCase);
        public List<string> Emptied { get; } = [];
        public int Result { get; set; }

        public (long Bytes, long Items)? Query(string driveRoot) => Bins.TryGetValue(driveRoot, out var b) ? (b, b > 0 ? 1 : 0) : null;

        public int Empty(string driveRoot)
        {
            Emptied.Add(driveRoot);
            if (Result >= 0) Bins[driveRoot] = 0;
            return Result;
        }
    }

    private static JunkItem Bin(string drive, long size = 1000) => new()
    {
        Id = $"recycleBin:{drive}",
        Category = JunkCategory.recycleBin,
        Name = $"휴지통({drive.TrimEnd('\\')})",
        DisplayPath = drive + "$Recycle.Bin",
        Safety = Safety.caution,
        Size = size,
    };

    private static (Cleaner Cleaner, FakeEmptier Emptier, FakeProfile Fp) Make(bool realUser = true)
    {
        var fp = new FakeProfile();
        var emptier = new FakeEmptier();
        var locations = fp.Locations with { IsRealUser = realUser };
        var cleaner = new Cleaner(locations, new FakeTrasher(fp.Area.Dir("bin")), emptier) { FixedDriveRoots = () => [@"C:\", @"D:\"] };
        return (cleaner, emptier, fp);
    }

    [Fact]
    public void RecycleBinItemIsRemovableButNotSelectedByDefault()
    {
        var item = Bin(@"C:\");
        Assert.True(item.IsRemovable);
        Assert.False(item.IsSelectedByDefault);
    }

    [Fact]
    public void EmptiesOnlyTheChosenFixedDriveAndReportsFreedBytes()
    {
        var (cleaner, emptier, fp) = Make();
        using var _ = fp;
        emptier.Bins[@"C:\"] = 5000;
        emptier.Bins[@"D:\"] = 7000;
        var result = new JunkScanResult { ScannedAt = DateTimeOffset.Now, Items = [Bin(@"C:\"), Bin(@"D:\")] };
        var report = cleaner.Clean(new HashSet<string> { @"recycleBin:C:\" }, result);
        Assert.Equal([@"C:\"], emptier.Emptied);
        Assert.Equal(5000, report.FreedBytes);
        Assert.Equal(1, report.ProcessedCount);
        Assert.Empty(report.SkippedItems);
        Assert.Equal(7000, emptier.Bins[@"D:\"]);
    }

    [Fact]
    public void ForgedDriveOrPathIsRefused()
    {
        var (cleaner, emptier, fp) = Make();
        using var _ = fp;
        emptier.Bins[@"Z:\"] = 5000;
        // 고정 드라이브가 아닌 Z:, 경로를 꾸민 ID, 이름만 휴지통인 다른 분류
        var forged = new JunkScanResult
        {
            ScannedAt = DateTimeOffset.Now,
            Items =
            [
                Bin(@"Z:\"),
                Bin(@"C:\Users\x\Documents\") with { Id = @"recycleBin:C:\Users\x\Documents\" },
            ],
        };
        var report = cleaner.Clean(new HashSet<string> { @"recycleBin:Z:\", @"recycleBin:C:\Users\x\Documents\" }, forged);
        Assert.Empty(emptier.Emptied);
        Assert.Equal(2, report.SkippedItems.Count);
        Assert.All(report.SkippedItems, s => Assert.Equal("고정 드라이브의 휴지통이 아님", s.Reason));
    }

    [Fact]
    public void FakeProfileNeverEmptiesTheRecycleBin()
    {
        var (cleaner, emptier, fp) = Make(realUser: false);
        using var _ = fp;
        emptier.Bins[@"C:\"] = 5000;
        var result = new JunkScanResult { ScannedAt = DateTimeOffset.Now, Items = [Bin(@"C:\")] };
        var report = cleaner.Clean(new HashSet<string> { @"recycleBin:C:\" }, result);
        Assert.Empty(emptier.Emptied);
        Assert.Single(report.SkippedItems);
    }

    [Fact]
    public void ShellFailureIsReportedNotHidden()
    {
        var (cleaner, emptier, fp) = Make();
        using var _ = fp;
        emptier.Bins[@"C:\"] = 5000;
        emptier.Result = unchecked((int)0x80004005);
        var result = new JunkScanResult { ScannedAt = DateTimeOffset.Now, Items = [Bin(@"C:\")] };
        var report = cleaner.Clean(new HashSet<string> { @"recycleBin:C:\" }, result);
        Assert.Equal(0, report.FreedBytes);
        Assert.Contains(report.SkippedItems, s => s.Reason.StartsWith("휴지통을 비우지 못함", StringComparison.Ordinal));
    }

    [Fact]
    public void AlreadyEmptyBinIsSkipped()
    {
        var (cleaner, emptier, fp) = Make();
        using var _ = fp;
        emptier.Bins[@"C:\"] = 0;
        var result = new JunkScanResult { ScannedAt = DateTimeOffset.Now, Items = [Bin(@"C:\")] };
        var report = cleaner.Clean(new HashSet<string> { @"recycleBin:C:\" }, result);
        Assert.Empty(emptier.Emptied);
        Assert.Equal("휴지통이 이미 비어 있음", Assert.Single(report.SkippedItems).Reason);
    }
}
