using System.Diagnostics;

namespace YnaLab.Bridge.Chats;

/// <summary>Brings a chat to the front on the PC. The tests put a pretend one here.</summary>
internal interface IChatOpener
{
    void Open(string desktopId);
}

/// <summary>The link that the Claude desktop app answers to; it accepts only the ids that the app itself gave.</summary>
internal sealed class DesktopLink : IChatOpener
{
    public void Open(string desktopId)
    {
        using var started = Process.Start(new ProcessStartInfo($"claude://code/continue?session={desktopId}") { UseShellExecute = true });
    }
}
