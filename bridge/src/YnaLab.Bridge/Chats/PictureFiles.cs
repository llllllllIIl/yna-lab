using System.Collections.Frozen;

namespace YnaLab.Bridge.Chats;

/// <summary>
/// The files that Claude shows with SendUserFile. Only pictures on this PC's own disks are ever opened:
/// a path to another computer would make Windows sign in there with the user's account.
/// </summary>
internal static class PictureFiles
{
    public const long MaxBytes = 25 * 1024 * 1024;
    private const int HeaderBytes = 256 * 1024;

    private static readonly FrozenSet<string> Extensions =
        new[] { ".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp" }.ToFrozenSet(StringComparer.OrdinalIgnoreCase);

    public static bool IsPicture(string extension) => Extensions.Contains(extension);

    /// <summary>The full local path of a picture named by Claude, or null if it must not be opened.</summary>
    public static string? Resolve(string path, string? folder)
    {
        if (!IsPicture(Path.GetExtension(path))) return null;
        try
        {
            if (!Path.IsPathFullyQualified(path))
            {
                if (folder is null || !Path.IsPathFullyQualified(folder)) return null;
                path = Path.Combine(folder, path);
            }
            path = Path.GetFullPath(path);
            return IsLocal(path) ? path : null;
        }
        catch (Exception e) when (e is ArgumentException or NotSupportedException or PathTooLongException)
        {
            return null;
        }
    }

    /// <summary>The size in pixels; unknown if the file is gone, too big or not a picture.</summary>
    public static PictureSize Measure(string path)
    {
        try
        {
            using var file = Open(path);
            if (file is null) return default;
            var header = new byte[Math.Min(file.Length, HeaderBytes)];
            return PictureSize.Of(header.AsSpan(0, file.ReadAtLeast(header, header.Length, throwOnEndOfStream: false)));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return default;
        }
    }

    /// <summary>Null if the file is missing, too big, or a link that leaves this PC.</summary>
    public static FileStream? Open(string path)
    {
        var info = new FileInfo(path);
        if (!info.Exists || info.Length > MaxBytes) return null;
        if (info.LinkTarget is not null && !(info.ResolveLinkTarget(returnFinalTarget: true) is { } target && IsLocal(target.FullName))) return null;
        return new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
    }

    private static bool IsLocal(string path) =>
        path.Length > 2 && char.IsAsciiLetter(path[0]) && path[1] == ':'
        && new DriveInfo(path[..1]).DriveType is DriveType.Fixed or DriveType.Removable or DriveType.Ram;
}
