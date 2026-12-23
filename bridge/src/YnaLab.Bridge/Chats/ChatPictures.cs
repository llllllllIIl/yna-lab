using System.Buffers.Text;
using System.Globalization;
using System.IO.Hashing;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Text;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace YnaLab.Bridge.Chats;

/// <summary>Turns the pictures of the chats into JPEGs for the phone.</summary>
internal sealed class ChatPictures(ILogger<ChatPictures> log)
{
    private const long MostPixels = 100_000_000;
    private const double Quality = 0.85;

    private readonly ByteCache _cache = new(32 * 1024 * 1024);
    private readonly SemaphoreSlim _decoding = new(2, 2); // big pictures one after the other, not all in memory together

    /// <summary>Changes when the picture or the asked width changes. Null if the picture is not there any more.</summary>
    public static string? TagOf(Transcript chat, Picture picture, int? width)
    {
        string source;
        if (picture.Path is { } path)
        {
            var file = new FileInfo(path);
            if (!file.Exists) return null;
            source = $"{path}|{file.Length}|{file.LastWriteTimeUtc.Ticks}";
        }
        else
        {
            source = $"{chat.Id}|{chat.CreatedUtc.Ticks}|{picture.Offset}|{picture.Length}";
        }
        var asked = width is { } w && w < picture.Width ? w.ToString(CultureInfo.InvariantCulture) : "full";
        return Convert.ToHexStringLower(XxHash128.Hash(Encoding.UTF8.GetBytes($"{source}|{asked}")));
    }

    public async Task<byte[]?> GetAsync(Transcript chat, Picture picture, int? width, CancellationToken ct)
    {
        if (TagOf(chat, picture, width) is not { } tag) return null;
        if (_cache.Get(tag) is { } ready) return ready;
        await _decoding.WaitAsync(ct);
        try
        {
            if (_cache.Get(tag) is { } justMade) return justMade;
            if (await Task.Run(() => Read(chat, picture), ct) is not { } original) return null;
            var jpeg = await ToJpegAsync(original, width, ct);
            if (jpeg is not null) _cache.Put(tag, jpeg);
            return jpeg;
        }
        catch (Exception e) when (e is not OperationCanceledException)
        {
            // Windows' decoders report a damaged or unsupported picture in many different ways.
            log.LogInformation("A picture of a chat could not be shown: {Reason}", e.Message);
            return null;
        }
        finally
        {
            _decoding.Release();
        }
    }

    private static byte[]? Read(Transcript chat, Picture picture)
    {
        if (picture.Path is { } path)
        {
            using var file = PictureFiles.Open(path);
            if (file is null) return null;
            var bytes = new byte[file.Length];
            file.ReadExactly(bytes);
            return bytes;
        }
        using var handle = TranscriptFile.Open(chat.Path);
        var base64 = TranscriptFile.ReadBytes(handle, picture.Offset, picture.Length);
        Base64.DecodeFromUtf8InPlace(base64, out var length);
        return base64[..length];
    }

    private static async Task<byte[]?> ToJpegAsync(byte[] original, int? width, CancellationToken ct)
    {
        using var input = new InMemoryRandomAccessStream();
        await input.WriteAsync(original.AsBuffer()).AsTask(ct);
        input.Seek(0);
        var decoder = await BitmapDecoder.CreateAsync(input).AsTask(ct);
        if ((long)decoder.PixelWidth * decoder.PixelHeight > MostPixels) return null;

        uint seenWidth = decoder.OrientedPixelWidth, seenHeight = decoder.OrientedPixelHeight;
        var scale = width is { } w && w < seenWidth ? (double)w / seenWidth : 1;
        var isUpright = seenWidth == decoder.PixelWidth && seenHeight == decoder.PixelHeight;
        if (scale == 1 && isUpright && decoder.DecoderInformation.CodecId == BitmapDecoder.JpegDecoderId && !await IsTurnedAsync(decoder, ct)) return original;

        uint Scaled(uint size) => Math.Max(1, (uint)Math.Round(size * scale));
        // The scaling happens before the turn that the EXIF orientation asks for.
        var transform = new BitmapTransform
        {
            ScaledWidth = Scaled(decoder.PixelWidth),
            ScaledHeight = Scaled(decoder.PixelHeight),
            InterpolationMode = BitmapInterpolationMode.Fant,
        };
        var data = await decoder.GetPixelDataAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied, transform,
            ExifOrientationMode.RespectExifOrientation, ColorManagementMode.ColorManageToSRgb).AsTask(ct);
        var pixels = data.DetachPixelData();
        PutOnWhite(pixels);

        using var output = new InMemoryRandomAccessStream();
        var options = new BitmapPropertySet { ["ImageQuality"] = new BitmapTypedValue(Quality, Windows.Foundation.PropertyType.Single) };
        var encoder = await BitmapEncoder.CreateAsync(BitmapEncoder.JpegEncoderId, output, options).AsTask(ct);
        encoder.SetPixelData(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore, Scaled(seenWidth), Scaled(seenHeight), 96, 96, pixels);
        await encoder.FlushAsync().AsTask(ct);
        var jpeg = new byte[output.Size];
        output.Seek(0);
        await output.ReadAsync(jpeg.AsBuffer(), (uint)jpeg.Length, InputStreamOptions.None).AsTask(ct);
        return jpeg;
    }

    /// <summary>Upside down keeps width and height: only the EXIF orientation tells.</summary>
    private static async Task<bool> IsTurnedAsync(BitmapDecoder decoder, CancellationToken ct)
    {
        const string orientation = "System.Photo.Orientation";
        var found = await decoder.BitmapProperties.GetPropertiesAsync([orientation]).AsTask(ct);
        return found.TryGetValue(orientation, out var value) && value.Value is ushort and not 1;
    }

    /// <summary>JPEG has no transparency: what is see-through becomes white, like the page of a document.</summary>
    private static void PutOnWhite(byte[] pixels)
    {
        for (var i = 0; i + 3 < pixels.Length; i += 4)
        {
            var missing = (byte)(255 - pixels[i + 3]);
            if (missing == 0) continue;
            pixels[i] += missing;
            pixels[i + 1] += missing;
            pixels[i + 2] += missing;
        }
    }
}

/// <summary>Keeps the last used pictures up to a total size.</summary>
internal sealed class ByteCache(long capacity)
{
    private readonly Lock _lock = new();
    private readonly LinkedList<(string Key, byte[] Bytes)> _recent = [];
    private readonly Dictionary<string, LinkedListNode<(string Key, byte[] Bytes)>> _byKey = [];

    public long Size { get; private set; }

    public byte[]? Get(string key)
    {
        lock (_lock)
        {
            if (!_byKey.TryGetValue(key, out var node)) return null;
            _recent.Remove(node);
            _recent.AddFirst(node);
            return node.Value.Bytes;
        }
    }

    public void Put(string key, byte[] bytes)
    {
        lock (_lock)
        {
            if (bytes.Length > capacity || _byKey.ContainsKey(key)) return;
            _byKey[key] = _recent.AddFirst((key, bytes));
            Size += bytes.Length;
            while (Size > capacity)
            {
                var (oldest, old) = _recent.Last!.Value;
                _recent.RemoveLast();
                _byKey.Remove(oldest);
                Size -= old.Length;
            }
        }
    }
}
