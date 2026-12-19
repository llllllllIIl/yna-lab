using System.Net;
using YnaLab.Bridge.Security;

namespace YnaLab.Bridge.Tests;

public class NetworkGuardTests
{
    [Theory]
    [InlineData("192.168.1.20", true)]
    [InlineData("10.1.2.3", true)]
    [InlineData("172.20.0.1", true)]
    [InlineData("169.254.3.4", true)]
    [InlineData("100.101.102.103", true)]
    [InlineData("127.0.0.1", true)]
    [InlineData("::1", true)]
    [InlineData("::ffff:192.168.1.5", true)]
    [InlineData("fd7a:115c:a1e0::1", true)]
    [InlineData("fe80::1", true)]
    [InlineData("8.8.8.8", false)]
    [InlineData("172.32.0.1", false)]
    [InlineData("100.128.0.1", false)]
    [InlineData("::ffff:8.8.8.8", false)]
    [InlineData("2001:4860::8888", false)]
    public void Network_guard(string ip, bool ok) =>
        Assert.Equal(ok, NetworkGuard.IsAllowed(IPAddress.Parse(ip)));
}
