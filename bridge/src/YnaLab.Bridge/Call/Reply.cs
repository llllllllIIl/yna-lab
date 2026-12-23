using ModelContextProtocol.Protocol;

namespace YnaLab.Bridge.Call;

/// <summary>What a tool gives back to Claude.</summary>
internal static class Reply
{
    public static readonly CallToolResult NoCall = Error("Funziona solo durante una telefonata.");

    public static CallToolResult Text(string text) => new() { Content = [new TextContentBlock { Text = text }] };

    public static CallToolResult Error(string text) => new() { Content = [new TextContentBlock { Text = text }], IsError = true };

    public static CallToolResult Pictures(IEnumerable<byte[]> jpegs, string text) =>
        new() { Content = [.. jpegs.Select(j => ImageContentBlock.FromBytes(j, "image/jpeg")), new TextContentBlock { Text = text }] };
}
