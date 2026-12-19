using System.Diagnostics;
using System.Runtime.InteropServices;
using NAudio.Wave;

namespace YnaLab.Bridge.Audio;

/// <summary>Everything the default speakers play, as 32-bit float PCM (Windows' shared mix format).</summary>
#pragma warning disable CS0618 // NAudio 3 marks the classic loopback capture obsolete; it still captures the whole system mix.
public sealed class WasapiLoopbackSource : IPcmSource, IDisposable
{
    private static readonly Guid IeeeFloatSubFormat = new("00000003-0000-0010-8000-00aa00389b71");

    private WasapiLoopbackCapture? _capture;

    private WasapiLoopbackCapture Capture()
    {
        if (_capture is not null) return _capture;
        var capture = new WasapiLoopbackCapture();
        var f = capture.WaveFormat;
        var isFloat = f.Encoding == WaveFormatEncoding.IeeeFloat
                      || (f is WaveFormatExtensible ext && ext.SubFormat == IeeeFloatSubFormat);
        if (!isFloat || f.BitsPerSample != 32)
        {
            capture.Dispose();
            throw new NotSupportedException($"Formato audio non supportato: {f}");
        }
        capture.DataAvailable += (_, e) => Data?.Invoke(e.Buffer.AsMemory(0, e.BytesRecorded));
        return _capture = capture;
    }

    public int SampleRate => Capture().WaveFormat.SampleRate;
    public int Channels => Capture().WaveFormat.Channels;
    public event Action<ReadOnlyMemory<byte>>? Data;

    public void Start() => Capture().StartRecording();

    public void Stop()
    {
        if (_capture is null) return;
        _capture.StopRecording();
        _capture.Dispose();
        _capture = null; // a new capture next time follows a changed default device
    }

    public void Dispose() => _capture?.Dispose();
}
#pragma warning restore CS0618

/// <summary>Pipes PCM through ffmpeg (libmp3lame, 192 kbit/s, stereo).</summary>
public sealed class FfmpegEncoderFactory(BridgeOptions options, ILogger<FfmpegEncoderFactory> log) : IEncoderFactory
{
    public IMp3Encoder Start(int sampleRate, int channels) => new FfmpegEncoder(options.FfmpegPath, sampleRate, channels, log);

    private sealed class FfmpegEncoder : IMp3Encoder
    {
        private readonly Process _process;
        private readonly Stream _stdin;

        public event Action<ReadOnlyMemory<byte>>? Mp3;

        public FfmpegEncoder(string ffmpeg, int sampleRate, int channels, ILogger log)
        {
            var psi = new ProcessStartInfo(ffmpeg)
            {
                RedirectStandardInput = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                UseShellExecute = false,
                CreateNoWindow = true,
            };
            foreach (var a in new[]
                     {
                         "-hide_banner", "-loglevel", "error",
                         "-f", "f32le", "-ar", sampleRate.ToString(), "-ac", channels.ToString(), "-i", "pipe:0",
                         "-ac", "2", "-c:a", "libmp3lame", "-b:a", "192k", "-f", "mp3", "-flush_packets", "1", "pipe:1",
                     })
                psi.ArgumentList.Add(a);

            _process = Process.Start(psi) ?? throw new InvalidOperationException("Impossibile avviare ffmpeg.");
            _stdin = _process.StandardInput.BaseStream;
            var stdout = _process.StandardOutput.BaseStream;

            new Thread(() =>
            {
                var buffer = new byte[4096];
                try
                {
                    int n;
                    while ((n = stdout.Read(buffer, 0, buffer.Length)) > 0) Mp3?.Invoke(buffer.AsSpan(0, n).ToArray());
                }
                catch (IOException) { }
                catch (ObjectDisposedException) { }
            }) { IsBackground = true, Name = "ffmpeg-out" }.Start();

            _ = Task.Run(async () =>
            {
                while (await _process.StandardError.ReadLineAsync() is { } line) log.LogWarning("ffmpeg: {Line}", line);
            });
        }

        public void Write(ReadOnlySpan<byte> pcm)
        {
            try { _stdin.Write(pcm); _stdin.Flush(); }
            catch (IOException) { }
            catch (ObjectDisposedException) { }
        }

        public void Dispose()
        {
            try { _stdin.Close(); } catch { }
            try
            {
                if (!_process.WaitForExit(2000)) _process.Kill(entireProcessTree: true);
            }
            catch { }
            _process.Dispose();
        }
    }
}

/// <summary>Keeps Windows from sleeping while held. The execution state belongs to a thread, so one thread owns it.</summary>
public sealed partial class WindowsKeepAwake : IKeepAwake
{
    private const uint EsContinuous = 0x80000000, EsSystemRequired = 0x00000001;
    private readonly Lock _lock = new();
    private int _count;
    private ManualResetEventSlim? _release;

    public void Acquire()
    {
        lock (_lock)
        {
            if (_count++ > 0) return;
            var release = _release = new ManualResetEventSlim();
            new Thread(() =>
            {
                SetThreadExecutionState(EsContinuous | EsSystemRequired);
                release.Wait();
                SetThreadExecutionState(EsContinuous);
            }) { IsBackground = true, Name = "keep-awake" }.Start();
        }
    }

    public void Release()
    {
        lock (_lock)
        {
            if (_count == 0 || --_count > 0) return;
            _release?.Set();
            _release = null;
        }
    }

    [LibraryImport("kernel32.dll")]
    private static partial uint SetThreadExecutionState(uint flags);
}
