using System.IO.Enumeration;
using Sweeply.Core.Native;

namespace Sweeply.Core;

/// <summary>열거만으로 얻은 항목 정보(파일을 열지 않는다).</summary>
public readonly record struct WalkEntry(string FullPath, string Name, bool IsDirectory, long Length, uint Attributes,
    DateTimeOffset LastWriteTime)
{
    public bool IsReparsePoint => (Attributes & Win32.FILE_ATTRIBUTE_REPARSE_POINT) != 0;
    /// <summary>클라우드 placeholder · 오프라인(열면 내려받기 유발 또는 내용이 로컬에 없음)</summary>
    public bool IsCloudOrOffline => (Attributes & (Win32.FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS
                                                   | Win32.FILE_ATTRIBUTE_RECALL_ON_OPEN | Win32.FILE_ATTRIBUTE_OFFLINE)) != 0;
}

public sealed record Measurement(long Bytes, int FileCount, DateTimeOffset? NewestWrite, bool HadUnreadable,
    int SkippedReparsePoints, int SkippedCloudFiles);

/// <summary>
/// 폴더를 걷는다. 디렉터리 열거 정보(NtQueryDirectoryFile)만 쓰고 파일은 열지 않는다.
/// reparse point(정션 · 심볼릭 링크 · 마운트 지점 · OneDrive 폴더)는 열거는 하되 안으로 들어가지 않는다.
/// 클라우드 placeholder · 오프라인 파일은 크기에 넣지 않는다.
/// </summary>
public static class FileWalker
{
    private sealed class Enumerator : FileSystemEnumerator<WalkEntry>
    {
        private readonly Func<WalkEntry, bool>? _shouldRecurse;
        public bool HadError { get; private set; }
        public List<string> ErrorDirectories { get; } = [];

        public Enumerator(string directory, Func<WalkEntry, bool>? shouldRecurse)
            : base(directory, new EnumerationOptions
            {
                RecurseSubdirectories = true,
                AttributesToSkip = 0,
                IgnoreInaccessible = false,
                ReturnSpecialDirectories = false,
                MatchType = MatchType.Simple,
            })
        {
            _shouldRecurse = shouldRecurse;
        }

        protected override WalkEntry TransformEntry(ref FileSystemEntry entry) => ToEntry(ref entry);

        protected override bool ShouldRecurseIntoEntry(ref FileSystemEntry entry)
        {
            if ((entry.Attributes & FileAttributes.ReparsePoint) != 0) return false;
            if (_shouldRecurse is null) return true;
            var e = ToEntry(ref entry);
            return _shouldRecurse(e with { FullPath = PathSyntax.StripExtendedPrefix(e.FullPath) });
        }

        protected override bool ContinueOnError(int error)
        {
            HadError = true;
            return true;
        }
    }

    private static WalkEntry ToEntry(ref FileSystemEntry entry) => new(
        entry.ToFullPath(), entry.FileName.ToString(), entry.IsDirectory, entry.IsDirectory ? 0 : entry.Length,
        (uint)entry.Attributes, entry.LastWriteTimeUtc);

    /// <summary>폴더 안을 모두 걷는다. 폴더가 없거나 못 읽으면 빈 열거(<paramref name="hadError"/>로 알림).</summary>
    public static IEnumerable<WalkEntry> Walk(string directory, Func<WalkEntry, bool>? shouldRecurse, Action<bool> hadError,
        Func<bool>? isCancelled = null)
    {
        Enumerator e;
        try
        {
            e = new Enumerator(PathSyntax.TryNormalize(directory, out var n, out _) ? PathSyntax.ToExtended(n) : directory, shouldRecurse);
        }
        catch (Exception ex) when (ex is UnauthorizedAccessException or IOException)
        {
            hadError(true);
            yield break;
        }
        using (e)
        {
            while (true)
            {
                if (isCancelled?.Invoke() == true) throw new OperationCanceledException();
                bool moved;
                try { moved = e.MoveNext(); }
                catch (Exception ex) when (ex is UnauthorizedAccessException or IOException)
                {
                    hadError(true);
                    yield break;
                }
                if (!moved) break;
                var cur = e.Current;
                yield return cur with { FullPath = PathSyntax.StripExtendedPrefix(cur.FullPath) };
            }
            if (e.HadError) hadError(true);
        }
    }

    /// <summary>바로 아래 항목만(들어가지 않음). 못 읽으면 null.</summary>
    public static List<WalkEntry>? Children(string directory)
    {
        try
        {
            var path = PathSyntax.TryNormalize(directory, out var n, out _) ? PathSyntax.ToExtended(n) : directory;
            var list = new FileSystemEnumerable<WalkEntry>(path, (ref FileSystemEntry entry) => ToEntry(ref entry),
                new EnumerationOptions { RecurseSubdirectories = false, AttributesToSkip = 0, IgnoreInaccessible = false })
                .ToList();
            return list.Select(c => c with { FullPath = PathSyntax.StripExtendedPrefix(c.FullPath) }).ToList();
        }
        catch (Exception ex) when (ex is UnauthorizedAccessException or IOException)
        {
            return null;
        }
    }

    /// <summary>열거 정보로 그 항목 하나의 정보(열지 않음). 없으면 null.</summary>
    public static WalkEntry? Stat(string path)
    {
        if (!PathSyntax.TryNormalize(path, out var n, out _) || n.Length <= 3) return null;
        if (!Win32.TryFind(PathSyntax.ToExtended(n), out var d, out _)) return null;
        bool dir = (d.dwFileAttributes & Win32.FILE_ATTRIBUTE_DIRECTORY) != 0;
        long len = dir ? 0 : ((long)d.nFileSizeHigh << 32) | d.nFileSizeLow;
        return new WalkEntry(n, Path.GetFileName(n), dir, len, d.dwFileAttributes,
            DateTimeOffset.FromFileTime(d.ftLastWriteTime));
    }

    /// <summary>파일이나 폴더의 크기를 잰다. 폴더 자체가 reparse point이면 0(따라가지 않음).</summary>
    public static Measurement Measure(string path, Func<bool>? isCancelled = null)
    {
        var top = Stat(path);
        if (top is null) return new Measurement(0, 0, null, false, 0, 0);
        var t = top.Value;
        if (t.IsReparsePoint) return new Measurement(0, 0, t.LastWriteTime, false, 1, t.IsCloudOrOffline ? 1 : 0);
        if (!t.IsDirectory)
            return t.IsCloudOrOffline ? new Measurement(0, 0, t.LastWriteTime, false, 0, 1)
                : new Measurement(t.Length, 1, t.LastWriteTime, false, 0, 0);

        long bytes = 0;
        int files = 0, reparse = 0, cloud = 0;
        bool unreadable = false;
        DateTimeOffset newest = t.LastWriteTime;
        foreach (var e in Walk(path, null, b => unreadable |= b, isCancelled))
        {
            if (e.LastWriteTime > newest) newest = e.LastWriteTime;
            if (e.IsReparsePoint) { reparse++; continue; }
            if (e.IsDirectory) continue;
            if (e.IsCloudOrOffline) { cloud++; continue; }
            bytes += e.Length;
            files++;
        }
        return new Measurement(bytes, files, newest, unreadable, reparse, cloud);
    }
}
