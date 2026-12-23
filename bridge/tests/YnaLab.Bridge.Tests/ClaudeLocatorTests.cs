using YnaLab.Bridge.Chat;

namespace YnaLab.Bridge.Tests;

public class ClaudeLocatorTests : IDisposable
{
    private readonly string _root = Path.Combine(Path.GetTempPath(), "ynalab-locator", Guid.NewGuid().ToString("N"));

    public void Dispose()
    {
        try { Directory.Delete(_root, true); } catch { }
    }

    private string Touch(params string[] parts)
    {
        var path = Path.Combine([_root, .. parts]);
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllText(path, "");
        return path;
    }

    [Fact]
    public void Finds_npm_native_binary_when_path_has_only_cmd_shim()
    {
        Touch("appdata", "npm", "claude.cmd");
        var exe = Touch("appdata", "npm", "node_modules", "@anthropic-ai", "claude-code", "bin", "claude.exe");

        var found = ClaudeLocator.Find("claude", Path.Combine(_root, "appdata", "npm"), Path.Combine(_root, "home"), Path.Combine(_root, "appdata"));

        Assert.Equal((exe, Array.Empty<string>()), (found!.Value.Exe, found.Value.PrefixArgs));
    }

    [Fact]
    public void Prefers_claude_exe_on_path()
    {
        var onPath = Touch("bin", "claude.exe");
        Touch("appdata", "npm", "node_modules", "@anthropic-ai", "claude-code", "bin", "claude.exe");

        var found = ClaudeLocator.Find("claude", Path.Combine(_root, "bin"), Path.Combine(_root, "home"), Path.Combine(_root, "appdata"));

        Assert.Equal(onPath, found!.Value.Exe);
    }

    [Fact]
    public void A_configured_path_is_never_replaced_by_another_one()
    {
        var exe = Touch("bin", "claude.exe");
        Assert.Equal(exe, ClaudeLocator.Find(exe, "", _root, _root)!.Value.Exe);
        Assert.Null(ClaudeLocator.Find(Path.Combine(_root, "altrove", "claude.exe"), Path.Combine(_root, "bin"), _root, _root));
    }

    [Fact]
    public void Returns_null_when_nothing_is_installed() =>
        Assert.Null(ClaudeLocator.Find("claude", Path.Combine(_root, "bin"), Path.Combine(_root, "home"), Path.Combine(_root, "appdata")));
}
