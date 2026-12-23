using System.Diagnostics;
using NAudio.CoreAudioApi;

namespace YnaLab.Bridge.Media;

/// <summary>Master volume of the default speakers, and mute for a single app's audio sessions.</summary>
public sealed class WindowsVolumeController : IVolumeController
{
    private static MMDevice Speakers()
    {
        using var enumerator = new MMDeviceEnumerator();
        return enumerator.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
    }

    public int GetMasterPercent()
    {
        using var device = Speakers();
        return (int)Math.Round(device.AudioEndpointVolume.MasterVolumeLevelScalar * 100);
    }

    public void SetMasterPercent(int percent)
    {
        using var device = Speakers();
        device.AudioEndpointVolume.MasterVolumeLevelScalar = Math.Clamp(percent, 0, 100) / 100f;
    }

    /// <summary>
    /// The media app id (e.g. "Spotify.exe", "SpotifyAB.SpotifyMusic_…!Spotify", "Chrome", "MSEdge")
    /// is matched against the process name of each audio session.
    /// </summary>
    public bool SetAppMuted(string appId, bool muted)
    {
        var found = false;
        using var device = Speakers();
        var sessions = device.AudioSessionManager.Sessions;
        for (var i = 0; i < sessions.Count; i++)
        {
            var session = sessions[i];
            string name;
            try
            {
                using var p = Process.GetProcessById((int)session.GetProcessID);
                name = p.ProcessName;
            }
            catch
            {
                continue;
            }
            if (!AppMatches(appId, name)) continue;
            session.SimpleAudioVolume.Mute = muted;
            found = true;
        }
        return found;
    }

    public static bool AppMatches(string appId, string processName) =>
        processName.Length > 0 && appId.Contains(processName, StringComparison.OrdinalIgnoreCase);
}
