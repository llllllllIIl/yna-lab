using System.Runtime.InteropServices;
using NAudio.CoreAudioApi;
using NAudio.Wave;

namespace YnaLab.Bridge.Audio;

/// <summary>What the default speakers play, in Windows' shared mix format, and the news when it moves to another device.</summary>
public sealed class WasapiLoopbackSource(TimeProvider time) : IPcmSource, IDisposable
{
    private static readonly Guid IeeeFloatSubFormat = new("00000003-0000-0010-8000-00aa00389b71");

    /// <summary>Room for a capture thread that is late on a busy PC. It adds no delay: blocks are read as they come.</summary>
    private const int BufferMilliseconds = 500;

    private MMDeviceEnumerator? _devices;
    private MMDeviceNotificationClient? _notifications;
    private WasapiRecorder? _recorder;
    private PcmFormat _format = null!;

    public event Action<PcmBlock>? Data;
    public event Action<Exception?>? Interrupted;

    public PcmFormat Start()
    {
        try
        {
            _devices = new MMDeviceEnumerator();
            _notifications = _devices.CreateNotificationClient(useSynchronizationContext: false);
            _notifications.DefaultDeviceChanged += OnDefaultDeviceChanged;

            _recorder = new WasapiRecorderBuilder()
                .WithLoopbackCapture()
                .WithBufferLength(BufferMilliseconds)
                .WithMmcssThreadPriority("Audio")
                .Build();
            var format = _recorder.WaveFormat;
            if (!IsFloat(format)) throw new NotSupportedException($"Audio format not supported: {format}");
            _format = new PcmFormat(format.SampleRate, format.Channels);
            _recorder.DataAvailable += OnData;
            _recorder.RecordingStopped += OnStopped;
            _recorder.StartRecording();
            return _format;
        }
        catch
        {
            Stop();
            throw;
        }
    }

    private static bool IsFloat(WaveFormat format) =>
        format.BitsPerSample == 32
        && (format.Encoding == WaveFormatEncoding.IeeeFloat || format is WaveFormatExtensible { SubFormat: var sub } && sub == IeeeFloatSubFormat);

    private void OnData(ReadOnlySpan<byte> buffer, AudioClientBufferFlags flags, long devicePosition, long capturedAt)
    {
        if (buffer.IsEmpty) return;
        var samples = MemoryMarshal.Cast<byte, float>(buffer);
        // Windows does not clear the buffer of a silent block: it only says that it is silent.
        if (flags.HasFlag(AudioClientBufferFlags.Silent)) samples = new float[samples.Length];
        Data?.Invoke(new PcmBlock(_format, Timestamp(capturedAt, samples.Length / _format.Channels), samples));
    }

    /// <summary>
    /// The device says when each block was captured, in units of 100 ns of the clock behind <see cref="TimeProvider"/>.
    /// That is steady even when this thread is late. A few drivers give nonsense: then the present must do.
    /// </summary>
    private long Timestamp(long capturedAt, int frames)
    {
        var now = time.GetTimestamp();
        var device = (long)(capturedAt * (double)time.TimestampFrequency / TimeSpan.TicksPerSecond);
        return time.GetElapsedTime(device, now).Duration() < TimeSpan.FromSeconds(1)
            ? device
            : now - frames * time.TimestampFrequency / _format.SampleRate;
    }

    private void OnStopped(object? sender, StoppedEventArgs e) =>
        Interrupted?.Invoke(e.Exception ?? new InvalidOperationException("The recording ended by itself."));

    private void OnDefaultDeviceChanged(object? sender, DefaultDeviceChangedEventArgs e)
    {
        if (e.Flow == DataFlow.Render && e.Role != Role.Communications) Interrupted?.Invoke(null);
    }

    public void Stop()
    {
        var (recorder, notifications, devices) = (_recorder, _notifications, _devices);
        (_recorder, _notifications, _devices) = (null, null, null);
        if (notifications is not null) notifications.DefaultDeviceChanged -= OnDefaultDeviceChanged;
        try
        {
            if (recorder is null) return;
            recorder.RecordingStopped -= OnStopped;
            using (recorder) recorder.StopRecording(); // Dispose waits for the capture thread
        }
        finally // a device that has been unplugged can fail here
        {
            notifications?.Dispose();
            devices?.Dispose();
        }
    }

    public void Dispose() => Stop();
}
