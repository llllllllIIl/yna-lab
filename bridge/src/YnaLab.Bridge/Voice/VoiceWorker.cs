using System.Buffers.Binary;
using System.Diagnostics;
using System.Text;
using System.Text.Json;

namespace YnaLab.Bridge.Voice;

/// <summary>
/// The program started again as "YnaLab.Bridge.exe --voice-worker &lt;folder&gt;": it only holds the model, so that a fault or a
/// leak of the native library cannot touch the bridge. It reads a sentence per line (JSON) and answers each one with
/// [int32 rate][int32 length][samples]; with rate 0 the bytes are the reason of a failure. The first answer, empty, means ready.
/// </summary>
internal static class VoiceWorker
{
    public const string Argument = "--voice-worker";
    public const int Ready = 1;
    public const int Failed = 0;

    public static int Run(string folder)
    {
        // Somebody is waiting to hear it: two threads for half a second come before a render.
        using (var me = Process.GetCurrentProcess()) me.PriorityClass = ProcessPriorityClass.AboveNormal;
        return Serve(Console.OpenStandardInput(), Console.OpenStandardOutput(), () => new SupertonicEngine(folder));
    }

    /// <summary>Until the bridge closes its end, also when it dies.</summary>
    public static int Serve(Stream input, Stream output, Func<IVoiceEngine> load)
    {
        try
        {
            IVoiceEngine engine;
            try { engine = load(); }
            catch (Exception e)
            {
                Answer(output, Failed, Encoding.UTF8.GetBytes(e.Message));
                return 1;
            }
            using (engine)
            {
                Answer(output, Ready, []);
                using var lines = new StreamReader(input, new UTF8Encoding(false));
                while (lines.ReadLine() is { } line)
                {
                    try
                    {
                        var sound = engine.Speak(JsonSerializer.Deserialize<Sentence>(line)!);
                        Answer(output, sound.SampleRate, sound.Pcm);
                    }
                    catch (Exception e) when (e is not IOException) { Answer(output, Failed, Encoding.UTF8.GetBytes(e.Message)); }
                }
            }
            return 0;
        }
        catch (IOException) { return 0; } // nobody listens any more
    }

    private static void Answer(Stream output, int rate, byte[] bytes)
    {
        Span<byte> head = stackalloc byte[8];
        BinaryPrimitives.WriteInt32LittleEndian(head, rate);
        BinaryPrimitives.WriteInt32LittleEndian(head[4..], bytes.Length);
        output.Write(head);
        output.Write(bytes);
        output.Flush();
    }
}
