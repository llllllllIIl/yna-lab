namespace YnaLab.Bridge.Call;

/// <summary>Where a file is, in the words people use: "sul Desktop", "nella cartella Lavori".</summary>
internal static class PlaceNames
{
    public static string Of(string file)
    {
        var folder = Path.GetDirectoryName(file);
        if (string.IsNullOrEmpty(folder)) return "sul PC";
        var name = Path.GetFileName(folder);
        return name.ToLowerInvariant() switch
        {
            "" => $"nel disco {char.ToUpperInvariant(folder[0])}",
            "desktop" => "sul Desktop",
            "documents" => "nei Documenti",
            "downloads" => "nei Download",
            "pictures" => "nelle Immagini",
            "videos" => "nei Video",
            "music" => "nella Musica",
            _ => $"nella cartella {name}",
        };
    }
}
