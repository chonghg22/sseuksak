using System.Diagnostics;
using System.Reflection;
using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Sweeply.Core;
using Sweeply.Core.Tests;

namespace Sweeply.Mcp.Tests;

/// <summary>
/// AI 요청 확인 창의 안전 약속을 고정한다:
/// 승인은 사람이 "지우기"를 눌렀을 때뿐 · 비대화형 세션은 무조건 거부 · 자동 승인 경로 없음 · 비대화형 세션의 휴지통 경고 정책.
/// </summary>
public class ConfirmationSafetyTests
{
    private static ConfirmationRequest Sample() => new()
    {
        ClientName = "시험", ActionTitle = "정크 정리", ConfirmLabel = "지우기", Permanent = true,
        Lines = [("x", "1 KB")], ItemCount = 1, TotalBytes = 1000, Timeout = TimeSpan.FromSeconds(40),
    };

    // ---- 대화 상자 결과 해석 ----

    [Fact]
    public void OnlyAnInTimeClickOnTheConfirmButtonIsApproval()
    {
        int[] hrs = [0, 1, unchecked((int)0x80004005), unchecked((int)0x80070057)];
        int[] buttons = [0, 1 /* IDOK */, TaskDialogConfirmer.IDCANCEL, 6 /* IDYES */, 7, 100, TaskDialogConfirmer.ConfirmButtonId, -1];
        foreach (int hr in hrs)
            foreach (int button in buttons)
                foreach (bool timedOut in new[] { false, true })
                    foreach (bool finished in new[] { false, true })
                    {
                        var r = TaskDialogConfirmer.Interpret(hr, button, timedOut, finished);
                        bool expected = hr == 0 && button == TaskDialogConfirmer.ConfirmButtonId && !timedOut && finished;
                        Assert.True((r.Outcome == ConfirmationOutcome.Approved) == expected, $"hr={hr:X} button={button} timedOut={timedOut} finished={finished} → {r.Outcome}");
                        if (!finished || timedOut) Assert.Equal(ConfirmationOutcome.TimedOut, r.Outcome);
                    }
        Assert.Equal(TaskDialogConfirmer.IDCANCEL, 2);
        Assert.NotEqual(1, TaskDialogConfirmer.ConfirmButtonId); // IDOK(Enter 기본값)와 겹치지 않는다
    }

    // ---- 비대화형 세션 ----

    private static readonly InteractiveSession.Facts Interactive = new()
    {
        SessionId = 1, SessionActive = true, WindowStation = "WinSta0", WindowStationVisible = true, InputDesktop = "Default", ThreadDesktop = "Default",
    };

    public static TheoryData<string, InteractiveSession.Facts> NonInteractive => new()
    {
        { "서비스(세션 0)", Interactive with { SessionId = 0 } },
        { "세션 모름", Interactive with { SessionId = null } },
        { "SSH", Interactive with { SshEnvironment = true } },
        { "끊긴 원격 세션", Interactive with { SessionActive = false } },
        { "연결 상태 모름", Interactive with { SessionActive = null } },
        { "서비스 창 스테이션", Interactive with { WindowStation = "Service-0x0-3e7$", WindowStationVisible = false } },
        { "보이지 않는 창 스테이션", Interactive with { WindowStationVisible = false } },
        { "잠금 화면(입력 데스크톱 못 엶)", Interactive with { InputDesktop = null } },
        { "보안 데스크톱(UAC)", Interactive with { InputDesktop = "Winlogon" } },
        { "다른 데스크톱", Interactive with { ThreadDesktop = "Sandbox" } },
    };

    [Fact]
    public void InteractiveFactsAllowTheDialog() => Assert.Null(InteractiveSession.Evaluate(Interactive));

    [Theory]
    [MemberData(nameof(NonInteractive))]
    public void NonInteractiveSessionsAreRefusedWithoutShowingAnything(string label, InteractiveSession.Facts facts)
    {
        string? reason = InteractiveSession.Evaluate(facts);
        Assert.False(reason is null, label);
        bool shown = false;
        var confirmer = new TaskDialogConfirmer(() => InteractiveSession.Evaluate(facts), _ => { shown = true; return new(ConfirmationOutcome.Approved); });
        var r = confirmer.Confirm(Sample());
        Assert.Equal(ConfirmationOutcome.Unavailable, r.Outcome);
        Assert.False(shown, label);
    }

    [Fact]
    public void FailuresWhileCheckingOrShowingAreRefusals()
    {
        var throwsCheck = new TaskDialogConfirmer(() => throw new InvalidOperationException(), _ => new(ConfirmationOutcome.Approved));
        Assert.Equal(ConfirmationOutcome.Unavailable, throwsCheck.Confirm(Sample()).Outcome);
        var throwsShow = new TaskDialogConfirmer(() => null, _ => throw new EntryPointNotFoundException("TaskDialogIndirect"));
        Assert.Equal(ConfirmationOutcome.Unavailable, throwsShow.Confirm(Sample()).Outcome);
    }

    /// <summary>실제 세션 판정을 쓰되 SSH 흔적이 있으면 창을 띄우지 않는다(이 PC · CI 어디서든).</summary>
    [Fact]
    public void RealSessionFactsWithSshAreRefused()
    {
        var facts = InteractiveSession.Read() with { SshEnvironment = true };
        bool shown = false;
        var r = new TaskDialogConfirmer(() => InteractiveSession.Evaluate(facts), _ => { shown = true; return new(ConfirmationOutcome.Approved); }).Confirm(Sample());
        Assert.Equal(ConfirmationOutcome.Unavailable, r.Outcome);
        Assert.False(shown);
    }

    // ---- 자동 승인 경로가 없다 ----

    [Fact]
    public void TheServerExecutableHasNoAutoApprovingConfirmer()
    {
        var asm = typeof(McpServer).Assembly;
        var confirmers = asm.GetTypes().Where(t => typeof(IConfirmer).IsAssignableFrom(t) && !t.IsInterface).ToList();
        Assert.Equal([typeof(TaskDialogConfirmer)], confirmers);
        Assert.IsType<TaskDialogConfirmer>(McpEnvironment.Real().Confirmer);

        // 승인을 만드는 곳은 대화 상자 결과 해석(Interpret) 한 곳뿐
        string src = SourceDir("Sweeply.Mcp");
        var makers = Directory.EnumerateFiles(src, "*.cs", SearchOption.AllDirectories)
            .Where(f => !f.Contains($"{Path.DirectorySeparatorChar}obj{Path.DirectorySeparatorChar}"))
            .SelectMany(f => File.ReadAllLines(f).Select((l, i) => (File: Path.GetFileName(f), Line: i + 1, Text: l)))
            .Where(x => Regex.IsMatch(x.Text, @"new\s*\(\s*ConfirmationOutcome\.Approved|ConfirmationResult\s*\(\s*ConfirmationOutcome\.Approved"))
            .ToList();
        var maker = Assert.Single(makers);
        Assert.Equal("TaskDialogConfirmer.cs", maker.File);
        // 확인 창을 건너뛰는 옵션 · 환경변수가 없다
        foreach (var f in Directory.EnumerateFiles(src, "*.cs"))
        {
            string text = File.ReadAllText(f);
            Assert.DoesNotMatch(@"(?i)(auto[-_ ]?approve|skip[-_ ]?confirm|no[-_ ]?confirm|--yes|SWEEPLY_.*CONFIRM)", text);
        }
    }

    internal static string SourceDir(string project)
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !File.Exists(Path.Combine(dir.FullName, "Sweeply.slnx"))) dir = dir.Parent;
        return Path.Combine(dir!.FullName, "src", project);
    }

    /// <summary>
    /// 실제 sweeply-mcp.exe를 SSH 세션처럼(SSH_CONNECTION) 띄워 지우는 흐름 끝까지 간다: 확인 창 없이 거부되어야 한다.
    /// 실제 프로필을 읽기 전용으로 스캔하고, 거부되므로 Cleaner까지 가지 않는다.
    /// </summary>
    [Fact]
    public void RealServerProcessRefusesRemovalInAnSshSession()
    {
        string exe = Path.Combine(AppContext.BaseDirectory, "sweeply-mcp.exe");
        Assert.True(File.Exists(exe), exe);
        var psi = new ProcessStartInfo(exe)
        {
            RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true, UseShellExecute = false, CreateNoWindow = true,
            StandardOutputEncoding = Encoding.UTF8, StandardInputEncoding = new UTF8Encoding(false),
        };
        psi.Environment["SSH_CONNECTION"] = "10.0.0.2 50000 10.0.0.1 22";
        using var p = Process.Start(psi)!;
        int id = 0;
        JsonObject Send(string method, JsonObject? prms)
        {
            var msg = new JsonObject { ["jsonrpc"] = "2.0", ["id"] = ++id, ["method"] = method };
            if (prms is not null) msg["params"] = prms;
            p.StandardInput.WriteLine(msg.ToJsonString());
            p.StandardInput.Flush();
            return (JsonObject)JsonNode.Parse(p.StandardOutput.ReadLine()!)!;
        }
        try
        {
            Send("initialize", new JsonObject { ["protocolVersion"] = "2025-06-18", ["clientInfo"] = new JsonObject { ["name"] = "ssh-test" } });
            var scan = (JsonObject)Send("tools/call", new JsonObject { ["name"] = "scan_junk", ["arguments"] = new JsonObject { ["limit"] = 1000 } })["result"]!["structuredContent"]!;
            var safe = scan["items"]!.AsArray().FirstOrDefault(i => i!["grade"]!.GetValue<string>() == "safe" && i["removable"]!.GetValue<bool>());
            if (safe is null) Assert.Skip("이 PC 프로필에 지울 수 있는 안전 항목이 없어 끝까지 가 볼 수 없음");
            var args = new JsonObject { ["scan_id"] = scan["scan_id"]!.GetValue<string>(), ["item_ids"] = new JsonArray(safe["id"]!.GetValue<string>()) };
            var preview = (JsonObject)Send("tools/call", new JsonObject { ["name"] = "clean_junk", ["arguments"] = args.DeepClone() })["result"]!["structuredContent"]!;
            args["confirm_token"] = preview["confirm_token"]!.GetValue<string>();
            var sw = Stopwatch.StartNew();
            var result = (JsonObject)Send("tools/call", new JsonObject { ["name"] = "clean_junk", ["arguments"] = args })["result"]!;
            Assert.True(result["isError"]!.GetValue<bool>());
            Assert.Equal("refused", result["structuredContent"]!["status"]!.GetValue<string>());
            Assert.Contains("SSH", result["structuredContent"]!["summary"]!.GetValue<string>());
            Assert.True(sw.Elapsed < TimeSpan.FromSeconds(10), "창을 띄우고 기다리지 않고 바로 거부");
        }
        finally
        {
            p.StandardInput.Close();
            if (!p.WaitForExit(30_000)) p.Kill();
        }
    }

    // ---- 비대화형 세션의 휴지통 영구 삭제 경고 정책 ----

    [Fact]
    public void NukeWarningIsOnlyUsedInInteractiveSessions()
    {
        const uint FOF_ALLOWUNDO = 0x40, FOF_WANTNUKEWARNING = 0x4000, FOFX_RECYCLEONDELETE = 0x80000;
        uint interactive = ShellTrasher.FlagsFor(true), nonInteractive = ShellTrasher.FlagsFor(false);
        Assert.Equal(FOF_WANTNUKEWARNING, interactive & FOF_WANTNUKEWARNING);
        Assert.Equal(0u, nonInteractive & FOF_WANTNUKEWARNING);
        foreach (var f in new[] { interactive, nonInteractive })
        {
            Assert.Equal(FOF_ALLOWUNDO | FOFX_RECYCLEONDELETE, f & (FOF_ALLOWUNDO | FOFX_RECYCLEONDELETE));
            Assert.Equal(ShellTrasher.OperationFlags & ~FOF_WANTNUKEWARNING, f & ~FOF_WANTNUKEWARNING); // 나머지는 같다
        }
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    [InlineData(null)] // 판정 실패 → 비대화형으로
    public void ShellTrasherPicksFlagsFromTheSession(bool? interactive)
    {
        using var fp = new FakeProfile();
        string file = fp.Write(fp.P(@"Downloads\a.bin"), new string('a', 2000));
        var trasher = new ShellTrasher
        {
            DryRun = true, // 셸 작업은 부르지 않는다(마지막 확인까지)
            IsInteractiveSession = () => interactive ?? throw new InvalidOperationException("판정 실패"),
        };
        var cleaner = new Cleaner(fp.Locations, trasher);
        var scan = new LargeFileScanner(fp.Locations, minimumSize: 1000).Scan();
        var report = cleaner.MoveToRecycleBin(scan.Files.Select(f => f.Id).ToHashSet(), scan);
        Assert.True(File.Exists(file));
        Assert.Contains(report.SkippedItems, s => s.Reason.Contains("시험: 셸 작업을 부르지 않음"));
        Assert.Equal(ShellTrasher.FlagsFor(interactive == true), trasher.LastFlags);
    }
}
