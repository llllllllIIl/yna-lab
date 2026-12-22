using System.Reflection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using YnaLab.Bridge;
using YnaLab.Bridge.Audio;
using YnaLab.Bridge.Call;
using YnaLab.Bridge.Chat;
using YnaLab.Bridge.Chats;
using YnaLab.Bridge.Config;
using YnaLab.Bridge.Diagnostics;
using YnaLab.Bridge.Events;
using YnaLab.Bridge.History;
using YnaLab.Bridge.Media;
using YnaLab.Bridge.Screen;
using YnaLab.Bridge.Security;
using YnaLab.Bridge.Setup;
using YnaLab.Bridge.SystemInfo;
using YnaLab.Bridge.Voice;

if (args.Contains("--install-startup"))
    return StartupInstaller.Install(Environment.ProcessPath!);
if (args.Contains("--uninstall-startup"))
    return StartupInstaller.Uninstall();

var builder = WebApplication.CreateBuilder(args);
var startupOptions = new BridgeOptions();
if (!builder.Environment.IsEnvironment("Testing") && !args.Contains("--console"))
{
    builder.Logging.ClearProviders();
    builder.Logging.AddProvider(new FileLoggerProvider(startupOptions.LogDir, TimeProvider.System));
}
builder.Services.AddSingleton(startupOptions);
builder.Services.TryAddSingleton(TimeProvider.System);
builder.Services.AddSingleton(sp => new ConfigStore(sp.GetRequiredService<BridgeOptions>().ConfigPath,
    sp.GetRequiredService<TimeProvider>(), sp.GetRequiredService<ILogger<ConfigStore>>()));
builder.Services.AddSingleton<TokenStore>();
builder.Services.AddSingleton<PairingService>();
builder.Services.TryAddSingleton<INetworkAdapters, WindowsNetworkAdapters>();
builder.Services.TryAddSingleton<ISystemStats, WindowsSystemStats>();
builder.Services.TryAddSingleton<ISystemActions, WindowsSystemActions>();
builder.Services.TryAddSingleton<IPcmSource, WasapiLoopbackSource>();
builder.Services.TryAddSingleton<IEncoderFactory, FfmpegEncoderFactory>();
builder.Services.TryAddSingleton<IKeepAwake, WindowsKeepAwake>();
builder.Services.AddSingleton<EqState>();
builder.Services.AddSingleton<AudioBroadcaster>();
builder.Services.AddSingleton<IStreamingState>(sp => sp.GetRequiredService<AudioBroadcaster>());
builder.Services.AddSingleton<ShutdownState>();
builder.Services.AddSingleton<SleepRequest>();
builder.Services.AddSingleton<PhoneLogStore>();
builder.Services.TryAddSingleton<IClaudeRunner, ClaudeRunner>();
builder.Services.AddSingleton<ChatGate>();
builder.Services.TryAddSingleton<IScreens, WindowsScreens>();
builder.Services.TryAddSingleton<IInputInjector, WindowsInputInjector>();
builder.Services.AddSingleton<ScreenHub>();
builder.Services.TryAddSingleton<IMediaSessions, WindowsMediaSessions>();
builder.Services.TryAddSingleton<IMediaController, MediaMonitor>();
builder.Services.TryAddSingleton<IMusicLauncher, WindowsMusicLauncher>();
builder.Services.TryAddSingleton<IVolumeController, WindowsVolumeController>();
if (!builder.Environment.IsEnvironment("Testing")) builder.Services.AddHostedService<AdMuteWatcher>();
builder.Services.AddSingleton(McpSecret.Create());
builder.Services.AddSingleton<PermissionBroker>();
builder.Services.AddMcpServer().WithHttpTransport().WithTools([typeof(ApprovalTool), typeof(ComputerTools), .. CallModule.Tools]);
builder.Services.AddSingleton<ScreenshotScales>();
builder.Services.AddSingleton<PhoneFrameStore>();
builder.Services.AddSingleton<ChatHub>();
builder.Services.AddSingleton(sp => new SessionRepository(sp.GetRequiredService<BridgeOptions>().ClaudeProjectsDir));
builder.Services.AddEvents();
builder.Services.AddChats();
builder.Services.AddVoices();
builder.Services.AddCalls();
builder.WebHost.UseUrls($"http://0.0.0.0:{startupOptions.Port}", $"http://[::]:{startupOptions.Port}");

var app = builder.Build();
await app.Services.GetRequiredService<ConfigStore>().OpenAsync();
_ = app.Services.GetRequiredService<ISystemStats>(); // start sampling now, not at the first /status

app.UseMiddleware<AuthMiddleware>();
// A phone that disappears (no more Wi-Fi, app suspended) is noticed within 25 seconds.
app.UseWebSockets(new WebSocketOptions { KeepAliveInterval = TimeSpan.FromSeconds(10), KeepAliveTimeout = TimeSpan.FromSeconds(15) });

var version = typeof(Program).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion
              ?? typeof(Program).Assembly.GetName().Version?.ToString() ?? "0";

app.MapIdentity(version);
app.MapPairing();
app.MapSystem();
app.MapDiagnostics();
app.MapHistory();
app.MapMedia();
app.MapAudio();
app.MapScreens();
ScreenHub.Map(app);
app.MapPhoneFrames();
ChatHub.Map(app);
app.MapEvents();
app.MapChats();
app.MapVoices();
app.MapCalls();
app.MapMcp("/mcp");

app.Lifetime.ApplicationStarted.Register(() => app.Logger.LogInformation(
    "YNA Lab Bridge {Version} in ascolto sulla porta {Port}. Codice di abbinamento: http://localhost:{Port}/pairing",
    version, startupOptions.Port, startupOptions.Port));

app.Run();
return 0;

public partial class Program;
