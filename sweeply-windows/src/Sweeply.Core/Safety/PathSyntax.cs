namespace Sweeply.Core;

/// <summary>
/// 디스크를 읽지 않는 경로 문자열 검사(PathGuard 규칙 1).
/// 받는 꼴: 드라이브 문자 절대 경로(<c>C:\…</c>)와 그 앞에 <c>\\?\</c>가 붙은 꼴.
/// 거부: 상대 경로, 드라이브 상대(<c>C:foo</c>), UNC, 장치 경로(<c>\\.\</c>, <c>\\?\GLOBALROOT</c>, <c>\\?\UNC</c>, <c>\\?\Volume{…}</c>),
/// 대체 데이터 스트림(<c>:</c>), <c>/</c>, <c>.</c> · <c>..</c> 성분, 빈 성분, 이름 끝의 점 · 공백, 예약 이름(<c>CON</c>, <c>NUL</c>, <c>COM1</c> …),
/// 와일드카드 · 제어 문자.
/// </summary>
public static class PathSyntax
{
    /// <summary>긴 경로 한도. 이보다 긴 대상은 건너뛴다(셸 휴지통이 다루지 못하고, 사람이 확인하기도 어렵다).</summary>
    public const int MaxPathLength = 259;

    private static readonly HashSet<string> ReservedNames = new(StringComparer.OrdinalIgnoreCase)
    {
        "CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$",
        "COM0", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "COM¹", "COM²", "COM³",
        "LPT0", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9", "LPT¹", "LPT²", "LPT³",
    };

    /// <summary>
    /// 검사를 통과하면 <c>C:\a\b</c> 꼴(드라이브 문자는 대문자, 끝의 <c>\</c> 없음. 드라이브 루트만 <c>C:\</c>)로 돌려준다.
    /// </summary>
    public static bool TryNormalize(string? input, out string normalized, out PathRejection rejection)
    {
        normalized = "";
        rejection = PathRejection.NotAbsolute;
        if (string.IsNullOrEmpty(input)) return false;

        string s = input;
        if (s.StartsWith(@"\\?\", StringComparison.Ordinal))
        {
            s = s[4..];
            // \\?\ 뒤에는 드라이브 문자 경로만 받는다(\\?\UNC\, \\?\GLOBALROOT\, \\?\Volume{…}\ 거부)
            if (!(s.Length >= 3 && IsDriveLetter(s[0]) && s[1] == ':' && s[2] == '\\'))
            {
                rejection = PathRejection.DevicePath;
                return false;
            }
        }
        else if (s.StartsWith(@"\\", StringComparison.Ordinal) || s.StartsWith("//", StringComparison.Ordinal))
        {
            rejection = s.StartsWith(@"\\.\", StringComparison.Ordinal) || s.StartsWith(@"\??\", StringComparison.Ordinal)
                ? PathRejection.DevicePath : PathRejection.NetworkPath;
            return false;
        }
        if (s.StartsWith(@"\??\", StringComparison.Ordinal)) { rejection = PathRejection.DevicePath; return false; }

        if (s.Length < 3 || !IsDriveLetter(s[0]) || s[1] != ':')
        {
            rejection = PathRejection.NotAbsolute;
            return false;
        }
        if (s[2] != '\\')
        {
            // C:foo(드라이브 상대) 또는 C:/foo
            rejection = s[2] == '/' ? PathRejection.InvalidCharacter : PathRejection.NotAbsolute;
            return false;
        }

        string rest = s[3..];
        var parts = new List<string>();
        if (rest.Length > 0)
        {
            if (rest.EndsWith('\\')) rest = rest[..^1];
            foreach (var part in rest.Split('\\'))
            {
                if (!IsValidComponent(part, out rejection)) return false;
                parts.Add(part);
            }
        }
        normalized = char.ToUpperInvariant(s[0]) + @":\" + string.Join('\\', parts);
        rejection = default;
        return true;
    }

    public static bool IsValidComponent(string part, out PathRejection rejection)
    {
        rejection = PathRejection.InvalidComponent;
        if (part.Length == 0 || part == "." || part == "..") return false;
        if (part.EndsWith('.') || part.EndsWith(' ')) return false;
        foreach (char c in part)
        {
            if (c == ':') { rejection = PathRejection.AlternateDataStream; return false; }
            if (c < 32 || c is '/' or '*' or '?' or '"' or '<' or '>' or '|')
            {
                rejection = PathRejection.InvalidCharacter;
                return false;
            }
        }
        // 예약 이름은 확장자가 붙어도 예약이다(NUL.txt). 이름 끝 공백은 위에서 이미 거부.
        string stem = part;
        int dot = stem.IndexOf('.');
        if (dot >= 0) stem = stem[..dot];
        if (ReservedNames.Contains(stem.TrimEnd(' ')))
        {
            rejection = PathRejection.ReservedName;
            return false;
        }
        rejection = default;
        return true;
    }

    private static bool IsDriveLetter(char c) => c is >= 'A' and <= 'Z' or >= 'a' and <= 'z';

    /// <summary>API 호출용 <c>\\?\</c> 꼴. <see cref="TryNormalize"/>를 거친 경로에만 쓴다.</summary>
    public static string ToExtended(string normalized) => @"\\?\" + normalized;

    /// <summary><c>\\?\C:\…</c>를 <c>C:\…</c>로. <c>\\?\UNC\…</c>는 <c>\\…</c>로. 그 밖은 그대로.</summary>
    public static string StripExtendedPrefix(string path)
    {
        if (path.StartsWith(@"\\?\UNC\", StringComparison.OrdinalIgnoreCase)) return @"\\" + path[8..];
        if (path.StartsWith(@"\\?\", StringComparison.Ordinal)) return path[4..];
        return path;
    }

    /// <summary><paramref name="path"/>가 <paramref name="root"/> 아래(같으면 아님)인지 대소문자 무시로 본다. 둘 다 정규화된 꼴.</summary>
    public static bool IsStrictlyUnder(string path, string root)
    {
        string prefix = root.EndsWith('\\') ? root : root + "\\";
        return path.Length > prefix.Length && path.StartsWith(prefix, StringComparison.OrdinalIgnoreCase);
    }

    public static bool IsSameOrUnder(string path, string root) =>
        string.Equals(path, root, StringComparison.OrdinalIgnoreCase) || IsStrictlyUnder(path, root);

    public static string DriveRoot(string normalized) => normalized[..3];

    /// <summary>드라이브 루트 다음부터 각 조상 폴더(자기 자신 제외), 위에서 아래 순서.</summary>
    public static IEnumerable<string> Ancestors(string normalized)
    {
        var parts = normalized[3..].Split('\\', StringSplitOptions.RemoveEmptyEntries);
        string current = normalized[..2];
        for (int i = 0; i < parts.Length - 1; i++)
        {
            current += "\\" + parts[i];
            yield return current;
        }
    }
}
