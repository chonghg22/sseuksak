using System.Text.RegularExpressions;

namespace Sweeply.Core.Tests;

/// <summary>저장소 규칙: 지우는 코드는 Cleaner 한 곳, CLI는 읽기 전용. (빌드 단계 강제는 BannedApiAnalyzers + CI 카나리아)</summary>
public class SafetyRulesTests
{
    private static string WindowsDir()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !File.Exists(Path.Combine(dir.FullName, "Sweeply.slnx"))) dir = dir.Parent;
        return dir?.FullName ?? throw new InvalidOperationException("sweeply-windows 폴더를 찾지 못함");
    }

    private static IEnumerable<(string Rel, string Text)> Sources(string sub)
    {
        var root = WindowsDir();
        foreach (var f in Directory.EnumerateFiles(Path.Combine(root, sub), "*.cs", SearchOption.AllDirectories))
        {
            if (f.Contains($"{Path.DirectorySeparatorChar}obj{Path.DirectorySeparatorChar}") || f.Contains($"{Path.DirectorySeparatorChar}bin{Path.DirectorySeparatorChar}")) continue;
            yield return (Path.GetRelativePath(root, f), File.ReadAllText(f));
        }
    }

    private static readonly Regex DeletingApis = new(
        @"SetFileInformationByHandle|DeleteFile|RemoveDirectory|IFileOperation\b|SHFileOperation|SHEmptyRecycleBin|MoveFileEx|MoveFileW|FileDisposition|"
        + @"File\.Delete|Directory\.Delete|File\.Move|Directory\.Move|\.MoveTo\(|File\.Replace|DeleteOnClose|RemovePackageAsync|Process\.Start|FileIO\.FileSystem",
        RegexOptions.Compiled);

    [Fact]
    public void DeletingApisAppearOnlyInCleanerFiles()
    {
        var offenders = Sources("src")
            .Where(s => !Regex.IsMatch(s.Rel, @"^src[\\/]Sweeply\.Core[\\/]Cleaning[\\/]Cleaner[^\\/]*\.cs$"))
            .SelectMany(s => s.Text.Split('\n').Select((line, i) => (s.Rel, Line: i + 1, Text: line)))
            .Where(x => !x.Text.TrimStart().StartsWith("//") && !x.Text.TrimStart().StartsWith("///") && DeletingApis.IsMatch(x.Text))
            .Select(x => $"{x.Rel}:{x.Line}: {x.Text.Trim()}")
            .ToList();
        Assert.True(offenders.Count == 0, "Cleaner 밖에서 지우기 · 옮기기 API:\n" + string.Join('\n', offenders));
    }

    [Fact]
    public void BannedApiRuleIsNeverSuppressedInSources()
    {
        var hits = Sources("src").Where(s => s.Text.Contains("RS0030")).Select(s => s.Rel).ToList();
        Assert.Empty(hits);
        var props = File.ReadAllText(Path.Combine(WindowsDir(), "Directory.Build.props"));
        Assert.Contains("Microsoft.CodeAnalysis.BannedApiAnalyzers", props);
        Assert.Contains("<TreatWarningsAsErrors>true</TreatWarningsAsErrors>", props);
        Assert.DoesNotContain("NoWarn", props);
        var banned = File.ReadAllText(Path.Combine(WindowsDir(), "BannedSymbols.txt"));
        foreach (var s in new[] { "M:System.IO.File.Delete(System.String)", "M:System.IO.Directory.Delete(System.String,System.Boolean)",
                     "M:System.IO.FileInfo.Delete", "M:System.IO.File.Move(System.String,System.String)", "T:Microsoft.VisualBasic.FileIO.FileSystem",
                     "M:System.Diagnostics.Process.Start(System.Diagnostics.ProcessStartInfo)" })
            Assert.Contains(s, banned);
    }

    [Fact]
    public void ScanCliNeverReferencesTheCleaner()
    {
        foreach (var (rel, all) in Sources(Path.Combine("src", "Sweeply.Scan")))
        {
            var text = string.Join('\n', all.Split('\n').Where(l => !l.TrimStart().StartsWith("//")));
            Assert.DoesNotContain("Cleaner", text);
            Assert.DoesNotContain("Trasher", text);
            Assert.DoesNotContain("GuardAccess.Delete", text);
        }
        // 어셈블리 수준으로도: CLI가 Cleaner 형식을 참조하지 않는다
        var cli = typeof(Sweeply.Scan.Program).Assembly;
        var refsCleaner = cli.GetTypes().SelectMany(t => t.GetMethods(System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.Static
                                                                         | System.Reflection.BindingFlags.Public | System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.DeclaredOnly))
            .Any(m => m.ReturnType == typeof(Cleaner) || m.GetParameters().Any(p => p.ParameterType == typeof(Cleaner)));
        Assert.False(refsCleaner);
    }
}
