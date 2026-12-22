using System.Globalization;

namespace YnaLab.Bridge.Diagnostics;

/// <summary>The logs sent by the phone, in the folder "phone" beside the bridge's own log. The last twenty are kept.</summary>
public sealed class PhoneLogStore(BridgeOptions options, TimeProvider time)
{
    public const int MaxBytes = 2 * 1024 * 1024;
    private const int FilesKept = 20;

    private readonly string _folder = Path.Combine(options.LogDir, "phone");
    private readonly Lock _lock = new();

    public void Add(ReadOnlySpan<byte> log)
    {
        lock (_lock)
        {
            Directory.CreateDirectory(_folder);
            var name = time.GetLocalNow().ToString("yyyy-MM-dd-HHmmss-fff", CultureInfo.InvariantCulture);
            var path = Path.Combine(_folder, name + ".jsonl");
            for (var n = 2; File.Exists(path); n++) path = Path.Combine(_folder, $"{name}-{n}.jsonl");
            File.WriteAllBytes(path, log);

            // The names begin with the date: their order is the order of arrival.
            var files = Directory.GetFiles(_folder, "*.jsonl").Order(StringComparer.Ordinal).ToList();
            foreach (var old in files.SkipLast(FilesKept))
            {
                try { File.Delete(old); }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { /* open somewhere: next time */ }
            }
        }
    }
}
