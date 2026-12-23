namespace YnaLab.Bridge.Screen.Video;

public enum FeedStep { Nothing, Picture, Lost }

/// <summary>What the phone is about to receive: the size of the monitor and that of the pictures.</summary>
public sealed record VideoFormat(string Codec, int Width, int Height, int VideoWidth, int VideoHeight)
{
    public const string H264 = "h264", Jpeg = "jpeg";
}

/// <param name="At">When the PC showed it, in ticks of the Stopwatch.</param>
public readonly record struct EncodedPicture(ReadOnlyMemory<byte> Data, bool IsKey, long At);

/// <summary>One monitor as a series of encoded pictures. Used by one thread; the pictures may come from another.</summary>
public interface IVideoFeed : IDisposable
{
    VideoFormat Format { get; }

    /// <summary>Encoding a still page again makes its text sharper: how many times it is worth it.</summary>
    int Passes { get; }

    /// <summary>How much of the page has changed since the last picture, from 0 to 1.</summary>
    double Changed { get; }

    /// <summary>The pointer, when it changed during the last Wait.</summary>
    PointerShape? NewShape { get; }

    /// <summary>Waits a little for the monitor to change. Lost: this feed is over and another one is needed.</summary>
    FeedStep Wait(int milliseconds);

    /// <summary>False while the encoder is busy.</summary>
    bool IsReady();

    /// <summary>Encodes the last picture. Only after IsReady. floor: how coarse it has to be at least, 0 when the encoder is free.</summary>
    void Encode(bool key, int floor);

    void SetBitrate(int bitsPerSecond);
}

public interface IVideoFeeds
{
    /// <exception cref="NotSupportedException">This PC cannot make this kind of video: ask for JPEG.</exception>
    IVideoFeed Open(ScreenInfo screen, string codec, int maxWidth, int bitrate, Action<EncodedPicture> onPicture);
}

public interface IDesktop
{
    /// <summary>False when the PC is locked or asks for a confirmation: a normal program neither sees nor touches it.</summary>
    bool IsUsable();

    /// <summary>The window in front runs as administrator: Windows ignores, without saying it, the input of the other programs.</summary>
    bool IsAdministratorInFront();

    /// <summary>The point that the pointer indicates, in pixels of the whole desktop, and whether Windows shows it.</summary>
    (int X, int Y, bool Showing) Pointer();
}

public interface IDisplay
{
    /// <summary>Wakes the monitors up and keeps them on until it is disposed.</summary>
    IDisposable KeepOn();
}
