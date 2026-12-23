namespace YnaLab.Bridge.Chats;

/// <summary>What a tool call means for the person who looks at the chat: never the raw command, path or name.</summary>
internal static class ToolReader
{
    public const string Thinking = "Sta pensando";

    public static ToolUse Read(string id, string name, ReadOnlySpan<byte> input)
    {
        string? path = null, caption = null;
        List<string> files = [];
        ChatQuestion? question = null;
        var fields = new JsonProperties(input);
        while (fields.Next())
        {
            if (fields.Name.SequenceEqual("file_path"u8) || fields.Name.SequenceEqual("notebook_path"u8)) path = Json.Text(fields.Value);
            else if (name == "SendUserFile" && fields.Name.SequenceEqual("caption"u8)) caption = Json.Text(fields.Value);
            else if (name == "SendUserFile" && fields.Name.SequenceEqual("files"u8))
            {
                var items = new JsonItems(fields.Value);
                while (items.Next())
                    if (Json.Text(items.Value) is { } file) files.Add(file);
            }
            else if (name == "AskUserQuestion" && fields.Name.SequenceEqual("questions"u8)) question = Question(id, fields.Value);
        }
        return new ToolUse(id, name, Activity(name, Path.GetExtension(path ?? "").ToLowerInvariant()), question, files,
            string.IsNullOrWhiteSpace(caption) ? null : caption.Trim());
    }

    private static string Activity(string tool, string extension) => tool switch
    {
        "Read" when PictureFiles.IsPicture(extension) => "Guarda un'immagine",
        "Read" => "Legge un file",
        "Write" or "Edit" or "MultiEdit" or "NotebookEdit" =>
            extension is ".md" or ".txt" or ".docx" or ".csv" ? "Scrive un documento" : "Scrive il codice",
        "Bash" or "PowerShell" or "BashOutput" or "Monitor" => "Esegue un comando",
        "Glob" or "Grep" => "Cerca nei file",
        "WebSearch" => "Cerca sul web",
        "WebFetch" => "Legge una pagina web",
        "Agent" or "Task" or "Workflow" => "Si fa aiutare da altri Claude",
        "AskUserQuestion" => "Ti fa una domanda",
        "SendUserFile" => "Prepara qualcosa da mostrarti",
        "SendMessage" => "Scrive a un'altra chat",
        "TodoWrite" or "ExitPlanMode" => "Organizza il lavoro",
        _ => OtherActivity(tool.ToLowerInvariant()),
    };

    private static string OtherActivity(string tool) => tool switch
    {
        _ when tool.Contains("plan") => "Organizza il lavoro",
        _ when tool.Contains("screenshot") => "Guarda lo schermo",
        _ when tool.Contains("browser") || tool.Contains("chrome") => "Usa il browser",
        _ when tool.Contains("computer") => "Usa il computer",
        _ when tool.Contains("terminal") => "Esegue un comando",
        _ when tool.StartsWith("mcp__") => "Usa un programma collegato",
        _ => "Usa uno strumento",
    };

    private static ChatQuestion Question(string id, ReadOnlySpan<byte> questions)
    {
        List<ChatQuestionItem> items = [];
        var list = new JsonItems(questions);
        while (list.Next())
        {
            string? header = null, text = null;
            var multi = false;
            List<ChatOption> options = [];
            var fields = new JsonProperties(list.Value);
            while (fields.Next())
            {
                if (fields.Name.SequenceEqual("header"u8)) header = Json.Text(fields.Value);
                else if (fields.Name.SequenceEqual("question"u8)) text = Json.Text(fields.Value);
                else if (fields.Name.SequenceEqual("multiSelect"u8)) multi = Json.IsTrue(fields.Value);
                else if (fields.Name.SequenceEqual("options"u8)) options = Options(fields.Value);
            }
            if (!string.IsNullOrWhiteSpace(text)) items.Add(new ChatQuestionItem(header, text, multi, options));
        }
        return new ChatQuestion(id, items);
    }

    private static List<ChatOption> Options(ReadOnlySpan<byte> options)
    {
        List<ChatOption> found = [];
        var list = new JsonItems(options);
        while (list.Next())
        {
            string? label = null, detail = null;
            var fields = new JsonProperties(list.Value);
            while (fields.Next())
            {
                if (fields.Name.SequenceEqual("label"u8)) label = Json.Text(fields.Value);
                else if (fields.Name.SequenceEqual("description"u8)) detail = Json.Text(fields.Value);
            }
            if (!string.IsNullOrWhiteSpace(label)) found.Add(new ChatOption(label, string.IsNullOrWhiteSpace(detail) ? null : detail));
        }
        return found;
    }
}
