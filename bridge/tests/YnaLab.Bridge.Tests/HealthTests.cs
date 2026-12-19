using System.Net.Http.Json;
using System.Text.Json;

namespace YnaLab.Bridge.Tests;

public class HealthTests
{
    [Fact]
    public async Task Health_returns_name_and_version()
    {
        using var app = new TestApp();
        var res = await app.CreateClient().GetFromJsonAsync<JsonElement>("/health");
        Assert.Equal("YNA Lab", res.GetProperty("name").GetString());
        Assert.False(string.IsNullOrEmpty(res.GetProperty("version").GetString()));
    }
}
