using System.Buffers;
using System.Net;
using System.Security.Cryptography;

namespace YnaLab.Bridge.Voice;

/// <summary>What came is not what was expected.</summary>
internal sealed class WrongFileException(string message) : Exception(message);

/// <summary>Downloads one file: goes on from where it had stopped, tries again when the network fails, checks the result.</summary>
internal sealed class PackDownload(HttpClient http, TimeProvider time)
{
    /// <summary>Failures in a row, with nothing received in between, before giving up.</summary>
    public const int Attempts = 4;

    /// <summary>A server that sends nothing for this long is not going to.</summary>
    public static readonly TimeSpan Stall = TimeSpan.FromSeconds(30);

    /// <param name="progress">Receives how many bytes of the file are here.</param>
    public async Task FetchAsync(Uri address, PackFile file, string target, Action<long> progress, CancellationToken ct)
    {
        if (!await IsRightAsync(target, file, ct))
        {
            var part = target + ".part";
            for (var second = false; ; second = true)
            {
                await CompleteAsync(address, file, part, progress, ct);
                if (await IsRightAsync(part, file, ct)) break;
                File.Delete(part); // never go on from a wrong file
                if (second) throw new WrongFileException($"{file.Name} has not the expected SHA-256");
            }
            File.Move(part, target, overwrite: true);
        }
        progress(file.Size);
    }

    /// <summary>What is already here of a file, complete or not.</summary>
    public static long Kept(string target, PackFile file)
    {
        var length = LengthOf(target) == file.Size ? file.Size : LengthOf(target + ".part");
        return Math.Min(length, file.Size);
    }

    private async Task CompleteAsync(Uri address, PackFile file, string part, Action<long> progress, CancellationToken ct)
    {
        for (var failures = 0; ;)
        {
            var before = LengthOf(part);
            try
            {
                await ReceiveAsync(address, file, part, progress, ct);
                return;
            }
            catch (Exception e) when (!ct.IsCancellationRequested && IsPassing(e))
            {
                failures = LengthOf(part) > before ? 1 : failures + 1;
                if (failures == Attempts) throw;
                await Task.Delay(TimeSpan.FromSeconds(2 * failures), time, ct);
            }
        }
    }

    private async Task ReceiveAsync(Uri address, PackFile file, string part, Action<long> progress, CancellationToken ct)
    {
        var have = LengthOf(part);
        if (have > file.Size) have = 0;
        if (have == file.Size) return;

        using var patience = new CancellationTokenSource(Stall, time);
        using var stop = CancellationTokenSource.CreateLinkedTokenSource(ct, patience.Token);
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, address);
            if (have > 0) request.Headers.Range = new(have, null);
            using var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, stop.Token);
            response.EnsureSuccessStatusCode();
            // A server may ignore the range and send everything again.
            if (response.StatusCode != HttpStatusCode.PartialContent || response.Content.Headers.ContentRange?.From != have) have = 0;
            else if (response.Content.Headers.ContentRange.Length is { } whole && whole != file.Size) throw new WrongFileException($"{file.Name} is {whole} bytes long");

            await using var output = new FileStream(part, have > 0 ? FileMode.Append : FileMode.Create, FileAccess.Write, FileShare.Read);
            await using var input = await response.Content.ReadAsStreamAsync(stop.Token);
            var buffer = ArrayPool<byte>.Shared.Rent(1 << 17);
            try
            {
                int n;
                while ((n = await input.ReadAsync(buffer, stop.Token)) > 0)
                {
                    patience.CancelAfter(Stall);
                    have += n;
                    if (have > file.Size) throw new WrongFileException($"{file.Name} is longer than expected");
                    await output.WriteAsync(buffer.AsMemory(0, n), ct);
                    progress(have);
                }
            }
            finally { ArrayPool<byte>.Shared.Return(buffer); }
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            throw new TimeoutException($"{file.Name}: nothing received for {Stall.TotalSeconds} s");
        }
        if (have < file.Size) throw new HttpRequestException($"{file.Name}: the connection was closed too early");
    }

    /// <summary>Whether it makes sense to try again by ourselves.</summary>
    private static bool IsPassing(Exception e) => e switch
    {
        HttpRequestException { StatusCode: { } code } => (int)code >= 500 || code is HttpStatusCode.RequestTimeout or HttpStatusCode.TooManyRequests,
        HttpRequestException or TimeoutException => true,
        IOException io => !IsDiskFull(io),
        _ => false,
    };

    public static bool IsDiskFull(Exception e) => e is IOException { HResult: unchecked((int)0x80070070) or unchecked((int)0x80070027) };

    private static long LengthOf(string path) => new FileInfo(path) is { Exists: true } info ? info.Length : 0;

    private static async Task<bool> IsRightAsync(string path, PackFile file, CancellationToken ct)
    {
        if (LengthOf(path) != file.Size) return false;
        await using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 20, FileOptions.SequentialScan | FileOptions.Asynchronous);
        return Convert.ToHexStringLower(await SHA256.HashDataAsync(stream, ct)) == file.Sha256;
    }
}
