using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Serialization;
using Sweeply.Core;

namespace Sweeply.Scan;

/// <summary>
/// sweeply-scan — 읽기 전용 스캔 CLI. 무엇도 지우거나 옮기지 않는다(Cleaner를 부르지 않는다. 시험 SafetyRulesTests가 확인).
/// <code>
/// sweeply-scan junk  [--json]
/// sweeply-scan large [--json] [--min-mb 100] [--root &lt;프로필 안 폴더&gt;] [--limit 50]
/// sweeply-scan apps  [--json] [--no-msix]
/// </code>
/// </summary>
public static class Program
{
    public const string Usage = """
        sweeply-scan — Sweeply 읽기 전용 스캔(아무것도 지우지 않음)

        사용법:
          sweeply-scan junk  [--json]
          sweeply-scan large [--json] [--min-mb 100] [--root <프로필 안 폴더>] [--limit 50]
          sweeply-scan apps  [--json] [--no-msix]
          sweeply-scan --version
        """;

    public static int Main(string[] args)
    {
        Console.OutputEncoding = Encoding.UTF8;
        try
        {
            return Run(args, Console.Out, Console.Error);
        }
        catch (ArgumentException e)
        {
            Console.Error.WriteLine($"오류: {e.Message}");
            return 2;
        }
    }

    public static int Run(string[] args, TextWriter stdout, TextWriter stderr)
    {
        if (args.Length == 0 || args[0] is "-h" or "--help" or "help")
        {
            stdout.WriteLine(Usage);
            return args.Length == 0 ? 2 : 0;
        }
        if (args[0] is "--version" or "-v")
        {
            stdout.WriteLine(typeof(Program).Assembly.GetName().Version?.ToString(3) ?? "0.0.0");
            return 0;
        }
        var opts = Options.Parse(args.Skip(1));
        if (opts.Error is not null)
        {
            stderr.WriteLine($"오류: {opts.Error}");
            stderr.WriteLine(Usage);
            return 2;
        }
        var loc = UserLocations.Current;
        switch (args[0])
        {
            case "junk":
            {
                var result = new JunkScanner(loc).Scan();
                if (opts.Json) stdout.WriteLine(JsonSerializer.Serialize(JunkReport.From(result), ScanJson.Relaxed.JunkReport));
                else WriteJunk(result, stdout);
                return 0;
            }
            case "large":
            {
                string? root = opts.Root;
                var result = new LargeFileScanner(loc, root, opts.MinMb * 1000L * 1000L).Scan();
                if (opts.Limit > 0 && result.Files.Count > opts.Limit) result = result with { Files = result.Files.Take(opts.Limit).ToList() };
                if (opts.Json) stdout.WriteLine(JsonSerializer.Serialize(result, ScanJson.Relaxed.LargeFileScanResult));
                else WriteLarge(result, stdout);
                return 0;
            }
            case "apps":
            {
                var result = AppInventory.Scan(includeMsix: !opts.NoMsix);
                if (opts.Json) stdout.WriteLine(JsonSerializer.Serialize(result, ScanJson.Relaxed.AppInventoryResult));
                else WriteApps(result, stdout);
                return 0;
            }
            default:
                stderr.WriteLine($"오류: 모르는 명령 '{args[0]}'");
                stderr.WriteLine(Usage);
                return 2;
        }
    }

    internal sealed record Options(bool Json, long MinMb, string? Root, int Limit, bool NoMsix, string? Error)
    {
        public static Options Parse(IEnumerable<string> args)
        {
            bool json = false, noMsix = false;
            long minMb = 100;
            int limit = 50;
            string? root = null;
            var list = args.ToList();
            for (int i = 0; i < list.Count; i++)
            {
                switch (list[i])
                {
                    case "--json": json = true; break;
                    case "--no-msix": noMsix = true; break;
                    case "--min-mb" when i + 1 < list.Count && long.TryParse(list[i + 1], out var m) && m > 0: minMb = m; i++; break;
                    case "--limit" when i + 1 < list.Count && int.TryParse(list[i + 1], out var l) && l >= 0: limit = l; i++; break;
                    case "--root" when i + 1 < list.Count: root = list[++i]; break;
                    default: return new(json, minMb, root, limit, noMsix, $"모르는 옵션 또는 값이 없음: {list[i]}");
                }
            }
            return new(json, minMb, root, limit, noMsix, null);
        }
    }

    private static void WriteJunk(JunkScanResult r, TextWriter o)
    {
        var report = JunkReport.From(r);
        o.WriteLine($"정크 스캔 {r.ScannedAt:yyyy-MM-dd HH:mm} (읽기 전용)");
        o.WriteLine();
        o.WriteLine($"{"분류",-24} {"합계",10} {"지울 수 있음",12} {"기본 선택",10}  항목");
        foreach (var c in report.Categories)
            o.WriteLine($"{c.Title,-24} {Format.Bytes(c.TotalBytes),10} {Format.Bytes(c.RemovableBytes),12} {Format.Bytes(c.DefaultSelectedBytes),10}  {c.ItemCount}");
        o.WriteLine();
        o.WriteLine($"지울 수 있음 합계 {Format.Bytes(report.RemovableBytes)} · 기본 선택(안전) {Format.Bytes(report.DefaultSelectedBytes)}");
        foreach (var item in r.Items.OrderByDescending(i => i.Size).Take(15))
            o.WriteLine($"  {item.Safety.Title(),-3} {Format.Bytes(item.Size),10}  {item.Category.Title()} · {item.Name}  ({item.DisplayPath})");
        if (r.Unreadable.Count > 0) o.WriteLine($"읽지 못한 곳 {r.Unreadable.Count}개(관리자 권한 필요 등)");
        if (r.SkippedRoots.Count > 0) o.WriteLine($"정션 · 링크라 쓰지 않은 폴더 {r.SkippedRoots.Count}개");
    }

    private static void WriteLarge(LargeFileScanResult r, TextWriter o)
    {
        o.WriteLine($"큰 파일({Format.Bytes(r.MinimumSize)} 이상) · {r.Root} (읽기 전용)");
        foreach (var f in r.Files) o.WriteLine($"{Format.Bytes(f.Size),10}  {f.Id}");
        o.WriteLine($"{r.Files.Count}개 · 건너뛴 정션 · 링크 · OneDrive {r.Skipped.Count}개");
    }

    private static void WriteApps(AppInventoryResult r, TextWriter o)
    {
        foreach (var a in r.Apps)
            o.WriteLine($"{a.Source,-15} {a.UninstallKind,-12} {a.Name} {a.Version}");
        o.WriteLine($"{r.Apps.Count}개 (Win32 {r.Apps.Count(a => a.Source != AppSource.msix)}, MSIX {r.Apps.Count(a => a.Source == AppSource.msix)})");
    }
}

/// <summary>junk --json 출력: 분류별 합계 + 항목.</summary>
public sealed record JunkReport
{
    public sealed record CategorySummary(JunkCategory Id, string Title, string Summary, long TotalBytes, long RemovableBytes,
        long DefaultSelectedBytes, int ItemCount);

    public required DateTimeOffset ScannedAt { get; init; }
    public required string Version { get; init; }
    public bool ReadOnly => true;
    public required long RemovableBytes { get; init; }
    public required long DefaultSelectedBytes { get; init; }
    public required IReadOnlyList<CategorySummary> Categories { get; init; }
    public required IReadOnlyList<JunkItemView> Items { get; init; }
    public required IReadOnlyList<string> Unreadable { get; init; }
    public required IReadOnlyList<SkippedRoot> SkippedRoots { get; init; }

    /// <summary>출력용 항목(지울 경로 목록은 개수만 — 출력이 커지지 않게)</summary>
    public sealed record JunkItemView(string Id, JunkCategory Category, string Name, string DisplayPath, Safety Safety,
        string? Note, long Size, int FileCount, int TargetCount, bool Removable, bool SelectedByDefault);

    public static JunkReport From(JunkScanResult r) => new()
    {
        ScannedAt = r.ScannedAt,
        Version = typeof(JunkReport).Assembly.GetName().Version?.ToString(3) ?? "0.0.0",
        RemovableBytes = r.Items.Where(i => i.IsRemovable).Sum(i => i.Size),
        DefaultSelectedBytes = r.Items.Where(i => i.IsSelectedByDefault).Sum(i => i.Size),
        Categories = Enum.GetValues<JunkCategory>().Select(c =>
        {
            var items = r.ItemsIn(c).ToList();
            return new CategorySummary(c, c.Title(), c.Summary(), items.Sum(i => i.Size),
                items.Where(i => i.IsRemovable).Sum(i => i.Size), items.Where(i => i.IsSelectedByDefault).Sum(i => i.Size), items.Count);
        }).Where(c => c.ItemCount > 0).ToList(),
        Items = r.Items.Select(i => new JunkItemView(i.Id, i.Category, i.Name, i.DisplayPath, i.Safety, i.Note, i.Size, i.FileCount,
            i.Targets.Count, i.IsRemovable, i.IsSelectedByDefault)).ToList(),
        Unreadable = r.Unreadable,
        SkippedRoots = r.SkippedRoots,
    };
}

[JsonSourceGenerationOptions(PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase, WriteIndented = true,
    DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull)]
[JsonSerializable(typeof(JunkReport))]
[JsonSerializable(typeof(LargeFileScanResult))]
[JsonSerializable(typeof(AppInventoryResult))]
internal sealed partial class ScanJson : JsonSerializerContext
{
    /// <summary>한글을 이스케이프하지 않는 출력용</summary>
    public static ScanJson Relaxed { get; } = new(new JsonSerializerOptions
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        WriteIndented = true,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
    });
}
