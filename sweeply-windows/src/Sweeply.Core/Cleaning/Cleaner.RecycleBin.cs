using System.Runtime.InteropServices;
using Sweeply.Core.Native;

namespace Sweeply.Core;

/// <summary>휴지통 비우기: 파일을 직접 지우지 않고 셸의 <c>SHEmptyRecycleBinW</c>만 부른다(드라이브 하나씩, 현재 사용자 휴지통).</summary>
internal interface IRecycleBinEmptier
{
    /// <summary>그 드라이브 휴지통의 (바이트, 항목 수). 모르면 null.</summary>
    (long Bytes, long Items)? Query(string driveRoot);

    /// <summary>HRESULT. 0 이상이면 성공.</summary>
    int Empty(string driveRoot);
}

internal sealed partial class ShellRecycleBinEmptier : IRecycleBinEmptier
{
    private const uint SHERB_NOCONFIRMATION = 0x1, SHERB_NOPROGRESSUI = 0x2, SHERB_NOSOUND = 0x4;

    public (long Bytes, long Items)? Query(string driveRoot)
    {
        var info = new Win32.SHQUERYRBINFO { cbSize = (uint)Marshal.SizeOf<Win32.SHQUERYRBINFO>() };
        return Win32.SHQueryRecycleBin(driveRoot, ref info) == 0 ? (info.i64Size, info.i64NumItems) : null;
    }

    // 확인은 앱이 정리 전 확인 창에서 이미 받았다. 셸의 확인 · 진행 창은 띄우지 않는다.
    public int Empty(string driveRoot) => SHEmptyRecycleBinW(0, driveRoot, SHERB_NOCONFIRMATION | SHERB_NOPROGRESSUI | SHERB_NOSOUND);

    [LibraryImport("shell32.dll", StringMarshalling = StringMarshalling.Utf16)]
    private static partial int SHEmptyRecycleBinW(nint hwnd, string pszRootPath, uint dwFlags);
}

public sealed partial class Cleaner
{
    /// <summary>
    /// 휴지통 항목 하나(드라이브 하나)를 비운다. 결과 객체는 위조될 수 있으므로 드라이브는 항목의 경로가 아니라
    /// 지금 고정 드라이브 목록에서 ID(<c>recycleBin:C:\</c>)와 정확히 맞는 것만 쓴다. 실제 사용자 환경에서만.
    /// </summary>
    private void EmptyRecycleBin(JunkItem item, CleanReport report)
    {
        if (!_locations.IsRealUser)
        {
            report.SkippedItems.Add(new(item.Name, "실제 사용자 환경이 아니라 휴지통을 비우지 않음"));
            return;
        }
        string? root = FixedDriveRoots().FirstOrDefault(r => string.Equals(item.Id, $"{JunkCategory.recycleBin}:{r}", StringComparison.OrdinalIgnoreCase));
        if (root is null)
        {
            report.SkippedItems.Add(new(item.Name, "고정 드라이브의 휴지통이 아님"));
            return;
        }
        long before = _emptier.Query(root)?.Bytes ?? 0;
        if (before <= 0)
        {
            report.SkippedItems.Add(new(item.Name, "휴지통이 이미 비어 있음"));
            return;
        }
        int hr = _emptier.Empty(root);
        long after = _emptier.Query(root)?.Bytes ?? 0;
        if (hr >= 0 || after < before)
        {
            report.ProcessedCount++;
            report.FreedBytes += Math.Max(0, before - after);
            if (after > 0) report.SkippedItems.Add(new(item.Name, $"일부 항목을 비우지 못함({Format.Bytes(after)} 남음)"));
            return;
        }
        report.SkippedItems.Add(new(item.Name, $"휴지통을 비우지 못함(0x{hr:X8})"));
    }

    /// <summary>시험 훅: 고정 드라이브 목록(기본은 지금 PC의 고정 드라이브 루트, 예: <c>C:\</c>).</summary>
    internal Func<IEnumerable<string>> FixedDriveRoots { get; set; } = () =>
        DriveInfo.GetDrives().Where(d => d.DriveType == DriveType.Fixed).Select(d => d.Name);
}
