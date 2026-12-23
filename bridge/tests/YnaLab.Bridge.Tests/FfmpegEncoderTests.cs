using Microsoft.Extensions.Logging.Abstractions;
using YnaLab.Bridge.Audio;

namespace YnaLab.Bridge.Tests;

/// <summary>The real process behind the pipes. Programs of Windows stand in for an ffmpeg in trouble.</summary>
public class FfmpegEncoderTests
{
    private static IAudioEncoder Start(string program) =>
        new FfmpegEncoderFactory(new BridgeOptions { FfmpegPath = Path.Combine(Environment.SystemDirectory, program) }, NullLogger<FfmpegEncoderFactory>.Instance)
            .Start(AudioCodec.Aac, 48000, 48000, _ => { });

    [Fact]
    public async Task An_encoder_that_has_died_can_be_closed()
    {
        var encoder = Start("where.exe"); // does not know the arguments and ends at once
        var block = new float[960]; // 10 ms: less than the buffer of the pipe
        await Assert.ThrowsAsync<IOException>(async () =>
        {
            while (true)
            {
                encoder.Write(block);
                await Task.Delay(5);
            }
        }).WaitAsync(AudioRig.Patience);

        encoder.Dispose();
        encoder.Dispose();
        Assert.Throws<IOException>(() => encoder.Write(block));
    }
}
