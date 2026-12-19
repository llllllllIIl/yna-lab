using YnaLab.Bridge.Setup;

namespace YnaLab.Bridge.Tests;

public class StartupInstallerTests
{
    [Fact]
    public void Run_key_value_is_the_quoted_exe_path() =>
        Assert.Equal("\"C:\\x y\\YnaLab.Bridge.exe\"", StartupInstaller.RunValue(@"C:\x y\YnaLab.Bridge.exe"));

    [Fact]
    public void Uses_the_per_user_run_key_which_needs_no_admin()
    {
        Assert.Equal(@"Software\Microsoft\Windows\CurrentVersion\Run", StartupInstaller.RunKeyPath);
        Assert.Equal("YnaLabBridge", StartupInstaller.ValueName);
    }
}
