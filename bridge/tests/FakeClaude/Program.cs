using System.Diagnostics;
using System.Text;

// Takes the place of claude.exe in the tests: instead of thinking, it follows a script in its working folder.
//
//   script.txt, or script-resume.txt when started with --resume
//     wait <text>        until a line with that text arrives; its request_id or uuid becomes $id
//     run <exe> <args>   starts a program
//     refuse <argument>  if it was started with that argument, says so as the real one does and ends
//     exit <code>        ends at once, like a crash
//     hang               stays there and does nothing more
//     anything else      is written as it is, with $session and $id replaced
//
// At the end it waits for its input to be closed, as the real one does. seen.txt says how it was started and what it read.

var utf8 = new UTF8Encoding(false);
Console.InputEncoding = Console.OutputEncoding = utf8;
using var output = new StreamWriter(Console.OpenStandardOutput(), utf8) { AutoFlush = true };
using var input = new StreamReader(Console.OpenStandardInput(), utf8);
using var seen = new StreamWriter(new FileStream("seen.txt", FileMode.Append, FileAccess.Write, FileShare.ReadWrite), utf8) { AutoFlush = true };

seen.WriteLine("pid " + Environment.ProcessId);
foreach (var argument in args) seen.WriteLine("arg " + argument.ReplaceLineEndings(" "));
foreach (string name in Environment.GetEnvironmentVariables().Keys)
{
    if (name.StartsWith("CLAUDE") || name.StartsWith("ANTHROPIC") || name.StartsWith("YNALAB")) seen.WriteLine("env " + name);
}

var resumed = Array.IndexOf(args, "--resume");
var session = args[(resumed >= 0 ? resumed : Array.IndexOf(args, "--session-id")) + 1];
var id = "";

string? Read()
{
    var line = input.ReadLine();
    if (line is not null) seen.WriteLine("in " + line);
    return line;
}

static string? Value(string line, string name)
{
    var start = line.IndexOf($"\"{name}\":\"", StringComparison.Ordinal);
    if (start < 0) return null;
    start += name.Length + 4;
    return line[start..line.IndexOf('"', start)];
}

foreach (var step in File.ReadLines(resumed >= 0 ? "script-resume.txt" : "script.txt"))
{
    var (command, rest) = step.Split(' ', 2) is [var c, var r] ? (c, r) : (step, "");
    switch (command)
    {
        case "wait":
            string? line;
            do line = Read();
            while (line is not null && !line.Contains(rest));
            if (line is null) return 0;
            id = Value(line, "request_id") ?? Value(line, "uuid") ?? "";
            break;
        case "run":
            var (exe, arguments) = rest.Split(' ', 2) is [var e, var a] ? (e, a) : (rest, "");
            using (var child = Process.Start(new ProcessStartInfo(exe, arguments) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true, RedirectStandardOutput = true })!)
                seen.WriteLine($"child {child.Id}");
            break;
        case "refuse":
            if (!args.Contains(rest)) break;
            Console.Error.WriteLine($"Error: MCP tool {rest} (passed via --permission-prompt-tool) not found. Available MCP tools: none");
            return 1;
        case "exit":
            return int.Parse(rest);
        case "hang":
            Thread.Sleep(Timeout.Infinite);
            break;
        default:
            output.WriteLine(step.Replace("$session", session).Replace("$id", id));
            break;
    }
}
while (Read() is not null) { }
return 0;
