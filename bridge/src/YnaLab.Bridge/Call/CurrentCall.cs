namespace YnaLab.Bridge.Call;

/// <summary>The call that is using an MCP tool: Claude sends the key of its session with every request.</summary>
internal sealed class CurrentCall(IHttpContextAccessor http, CallDesk desk)
{
    public const string Header = "X-YnaLab-Call";

    public PhoneCall? Find() => desk.ByKey(KeyOf(http.HttpContext));

    public static string? KeyOf(HttpContext? http) => http?.Request.Headers[Header].ToString() is { Length: > 0 } key ? key : null;
}
