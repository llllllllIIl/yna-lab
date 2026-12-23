using System.Buffers.Binary;
using System.Diagnostics;
using System.Net.WebSockets;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using YnaLab.Bridge.Screen;
using Xunit.Abstractions;

namespace YnaLab.Bridge.Tests.Video;

/// <summary>
/// With the real monitors and the real graphics card. Only on request (YNALAB_SCREEN=1): the build machines have neither.
/// Mouse and keyboard stay pretend. The video is decoded by ffmpeg, compared with a photo of the monitor and deleted.
/// </summary>
public class RealScreenTests(ITestOutputHelper output)
{
    [Theory]
    [InlineData(0)]
    [InlineData(1)]
    public async Task What_arrives_is_what_the_monitor_shows(int index)
    {
        if (Environment.GetEnvironmentVariable("YNALAB_SCREEN") != "1") return;
        var screens = new WindowsScreens();
        if (screens.List().Count <= index) return;
        using var app = new TestApp(s =>
        {
            s.AddSingleton<IInputInjector>(new FakeInjector());
            s.AddSingleton<IScreens>(screens);
            s.AddSingleton<YnaLab.Bridge.Screen.Video.IDisplay>(new PretendDisplay());
        });
        var file = Path.Combine(Path.GetTempPath(), $"ynalab-{Guid.NewGuid():N}.h264");
        try
        {
            var clock = Stopwatch.StartNew();
            await using var ws = await WsClient.ConnectAsync(app, "/ws/video", $"screen={index}");
            var delays = new List<double>();
            int bytes = 0, keys = 0;
            long first = 0;
            JsonElement video = default;
            await using (var stream = File.Create(file))
            {
                while (clock.ElapsedMilliseconds < 5000 || delays.Count == 0)
                {
                    WebSocketMessageType type;
                    byte[] data;
                    var read = ws.ReceiveRawAsync(20_000);
                    if (await Task.WhenAny(read, Task.Delay(delays.Count == 0 ? 8000 : 1500)) != read) break; // still
                    (type, data) = await read;
                    if (type == WebSocketMessageType.Text)
                    {
                        var m = JsonDocument.Parse(data).RootElement;
                        if (m.GetProperty("type").GetString() == "video") output.WriteLine((video = m).GetRawText());
                        if (m.GetProperty("type").GetString() is "state" or "cursorShape") output.WriteLine($"{clock.ElapsedMilliseconds} ms: {(m.GetRawText() is { Length: > 90 } t ? t[..90] : m.GetRawText())}");
                        continue;
                    }
                    if (first == 0) first = clock.ElapsedMilliseconds;
                    if ((data[1] & 1) != 0) keys++;
                    delays.Add(Stopwatch.GetTimestamp() * 1000.0 / Stopwatch.Frequency - BinaryPrimitives.ReadInt64LittleEndian(data.AsSpan(8)) / 1000.0);
                    bytes += data.Length;
                    await stream.WriteAsync(data.AsMemory(16));
                    await ws.SendAsync(new { type = "ack", seq = BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(4)) });
                }
            }
            delays.Sort();
            output.WriteLine($"first picture after {first} ms, {delays.Count} pictures ({keys} key), {bytes / 1000} kB, delay {delays[delays.Count / 2]:0.0} ms, worst {delays[^1]:0.0} ms");
            Assert.True(delays.Count > 0);
            if (video.GetProperty("codec").GetString() == "jpeg") return; // the monitor is off
            Assert.Equal(1, keys);

            var photo = screens.Capture(index);
            int width = video.GetProperty("videoWidth").GetInt32(), height = video.GetProperty("videoHeight").GetInt32();
            var start = new ProcessStartInfo("ffmpeg", $"-v error -i \"{file}\" -f rawvideo -pix_fmt bgra -fps_mode passthrough -") { RedirectStandardOutput = true, UseShellExecute = false, CreateNoWindow = true };
            using var ffmpeg = Process.Start(start)!;
            var last = new byte[width * height * 4];
            var decoded = 0;
            while (await ffmpeg.StandardOutput.BaseStream.ReadAtLeastAsync(last, last.Length, false) == last.Length) decoded++;
            Assert.Equal(delays.Count, decoded);
            Assert.Equal((photo.Width, photo.Height), (width, height));
            long difference = 0;
            for (var i = 0; i < last.Length; i++) if (i % 4 != 3) difference += Math.Abs(last[i] - photo.Bitmap[i]);
            var mean = difference / (width * height * 3.0);
            output.WriteLine($"{decoded} decoded, mean difference from the photo {mean:0.00} of 255");
            Assert.InRange(mean, 0, 12); // something may move meanwhile
        }
        finally
        {
            File.Delete(file);
        }
    }
}
