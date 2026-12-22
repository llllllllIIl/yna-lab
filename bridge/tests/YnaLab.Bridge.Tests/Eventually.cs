namespace YnaLab.Bridge.Tests;

/// <summary>Waits for something that happens on another thread. The limit only ends a broken test: a slow PC is fine.</summary>
public static class Eventually
{
    public static async Task TrueAsync(Func<bool> condition)
    {
        var limit = System.Diagnostics.Stopwatch.StartNew();
        while (!condition())
        {
            if (limit.Elapsed > TimeSpan.FromSeconds(30)) Assert.Fail("It never happened.");
            await Task.Delay(5);
        }
    }
}
