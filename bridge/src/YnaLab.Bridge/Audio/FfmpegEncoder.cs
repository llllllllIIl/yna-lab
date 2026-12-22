using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace YnaLab.Bridge.Audio;

/// <summary>Pipes the sound through ffmpeg: AAC-LC at 160 kbit/s or MP3 at 192 kbit/s, stereo.</summary>
public sealed class FfmpegEncoderFactory(BridgeOptions options, ILogger<FfmpegEncoderFactory> log) : IEncoderFactory
{
    public IAudioEncoder Start(AudioCodec codec, int inputRate, int outputRate, Action<ReadOnlyMemory<byte>> output)
    {
        string[] encoder = codec switch
        {
            AudioCodec.Aac => ["-c:a", "aac", "-b:a", "160k", "-f", "adts"],
            AudioCodec.Mp3 => ["-c:a", "libmp3lame", "-b:a", "192k", "-f", "mp3"],
            _ => throw new ArgumentOutOfRangeException(nameof(codec)),
        };
        string[] arguments =
        [
            "-hide_banner", "-loglevel", "error",
            "-f", "f32le", "-ar", inputRate.ToString(), "-ac", "2", "-i", "pipe:0",
            "-ar", outputRate.ToString(), .. encoder, "-flush_packets", "1", "pipe:1",
        ];
        return new FfmpegEncoder(options.FfmpegPath, arguments, output, log);
    }

    private sealed class FfmpegEncoder : IAudioEncoder
    {
        private readonly Process _process;
        private readonly Stream _input;

        public FfmpegEncoder(string ffmpeg, string[] arguments, Action<ReadOnlyMemory<byte>> output, ILogger log)
        {
            var start = new ProcessStartInfo(ffmpeg, arguments)
            {
                RedirectStandardInput = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                UseShellExecute = false,
                CreateNoWindow = true,
            };
            try
            {
                _process = Process.Start(start)!;
            }
            catch (Win32Exception ex)
            {
                throw new AudioUnavailableException("Sul PC non trovo ffmpeg, che serve per l'audio.", ex);
            }
            _input = _process.StandardInput.BaseStream;
            var encoded = _process.StandardOutput.BaseStream;
            new Thread(() =>
            {
                using (encoded) Read(encoded, output, log);
            }) { IsBackground = true, Name = "ffmpeg-out" }.Start();
            _process.ErrorDataReceived += (_, e) =>
            {
                if (e.Data is { } line) log.LogWarning("ffmpeg: {Line}", line);
            };
            _process.BeginErrorReadLine();
        }

        private static void Read(Stream encoded, Action<ReadOnlyMemory<byte>> output, ILogger log)
        {
            var buffer = new byte[4096];
            try
            {
                while (encoded.Read(buffer) is > 0 and var n) output(buffer.AsSpan(0, n).ToArray());
            }
            catch (Exception ex) when (ex is IOException or ObjectDisposedException or OperationCanceledException) { }
            catch (Exception ex)
            {
                log.LogError(ex, "Encoded audio not delivered"); // on a bare thread it would close the bridge
            }
        }

        public void Write(ReadOnlySpan<float> samples)
        {
            try
            {
                _input.Write(MemoryMarshal.AsBytes(samples));
                _input.Flush();
            }
            catch (ObjectDisposedException ex)
            {
                throw new IOException("The encoder has been closed.", ex);
            }
        }

        public void Dispose()
        {
            // Killing it breaks the pipes, which frees a Write that is waiting; nobody needs its last bytes.
            try { _process.Kill(); }
            catch (Exception ex) when (ex is InvalidOperationException or Win32Exception) { }
            // What a broken Write has left in its buffer cannot be sent any more, but closing tries.
            try { _input.Dispose(); }
            catch (IOException) { }
            _process.Dispose();
        }
    }
}
