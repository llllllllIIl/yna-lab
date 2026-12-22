using System.Text.Json;

namespace YnaLab.Bridge.Common;

/// <summary>Small files of the bridge's data folder. Writing goes through a second file, so a power cut leaves the old one whole.</summary>
internal static class SavedJson
{
    /// <summary>
    /// Null if there is no file or it is damaged. A file that somebody else holds for a moment throws, as any other file does:
    /// starting again empty would lose what is in it at the next writing.
    /// </summary>
    public static T? Read<T>(string path, ILogger log) where T : class
    {
        try
        {
            return File.Exists(path) ? JsonSerializer.Deserialize<T>(File.ReadAllBytes(path)) : null;
        }
        catch (Exception e) when (e is JsonException or NotSupportedException or InvalidOperationException)
        {
            log.LogWarning("{File} is damaged and starts again empty: {Reason}", Path.GetFileName(path), e.Message);
            return null;
        }
    }

    public static void Write<T>(string path, T value, ILogger log)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllBytes(path + ".tmp", JsonSerializer.SerializeToUtf8Bytes(value));
            File.Move(path + ".tmp", path, overwrite: true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            log.LogWarning("{File} could not be saved: {Reason}", Path.GetFileName(path), e.Message);
        }
    }
}
