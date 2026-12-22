namespace YnaLab.Bridge.Call;

/// <summary>What the bridge knows about single commands: the ones that only look, and why the others are dangerous.</summary>
internal static class KnownCommands
{
    private static HashSet<string> Set(string names) =>
        new(names.Split([' ', '\n', '\r'], StringSplitOptions.RemoveEmptyEntries), StringComparer.OrdinalIgnoreCase);

    public static readonly HashSet<string> Keywords = Set("if else elseif foreach for while do until switch try catch finally return in begin process end exit break continue");

    private static readonly HashSet<string> Looking = Set("""
        get-process gps ps get-childitem gci dir ls get-content gc cat type get-item gi get-itemproperty gp get-itempropertyvalue
        get-location gl pwd get-date get-service gsv get-volume get-disk get-physicaldisk get-partition get-psdrive get-computerinfo
        get-ciminstance get-wmiobject get-netadapter get-netipaddress get-netipconfiguration get-nettcpconnection get-package
        get-appxpackage get-startapps get-command gcm get-help get-member gm get-variable get-alias get-module get-counter get-eventlog
        get-winevent get-hotfix get-scheduledtask get-scheduledtaskinfo get-filehash get-acl get-culture get-timezone get-host
        get-history get-random get-unique get-clipboard get-printer get-pnpdevice get-uptime get-verb
        select-object select select-string sls where-object where ? sort-object sort group-object group measure-object measure
        compare-object compare diff format-table ft format-list fl format-wide fw out-string out-host out-null out-default
        write-output write echo write-host write-verbose write-warning write-error write-information
        convertto-json convertfrom-json convertto-csv convertfrom-csv convertto-html convertfrom-stringdata
        test-path test-connection test-netconnection resolve-path rvpa join-path split-path resolve-dnsname
        set-location sl cd chdir push-location pushd pop-location popd start-sleep sleep new-timespan
        tasklist whoami systeminfo ping netstat nslookup tracert findstr tree where hostname nvidia-smi
        """);

    private static readonly Dictionary<string, HashSet<string>> LookingWith = new(StringComparer.OrdinalIgnoreCase)
    {
        ["git"] = Set("status log diff show rev-parse"),
        ["winget"] = Set("list search show"),
        ["ipconfig"] = Set("/all"),
    };

    /// <summary>Methods and properties that change nothing.</summary>
    public static readonly HashSet<string> HarmlessMembers = Set("""
        tostring trim trimstart trimend split replace substring contains startswith endswith tolower toupper indexof lastindexof
        padleft padright adddays addhours addminutes addmonths addseconds addyears subtract round floor ceiling truncate min max abs pow sqrt
        parse tryparse join combine concat getfolderpath getenvironmentvariable getfilename getfilenamewithoutextension getextension
        getdirectoryname exists where equals compareto gettype getenumerator toshortdatestring toshorttimestring tolongdatestring
        tolocaltime touniversaltime match matches ismatch escape isnullorempty isnullorwhitespace
        name fullname length count id path title mainwindowtitle basename extension lastwritetime processname
        """);

    /// <summary>Remove-Item for "Microsoft.PowerShell.Management\Remove-Item", cmd for "C:\Windows\System32\cmd.exe" only when it is a bare name.</summary>
    public static string NameOf(string word)
    {
        var name = word.ToLowerInvariant();
        var slash = name.LastIndexOf('\\');
        if (slash > 0 && name[..slash].All(c => char.IsLetter(c) || c == '.') && name[(slash + 1)..].Contains('-') && !Path.HasExtension(name[slash..]))
            return name[(slash + 1)..];
        return name.EndsWith(".exe", StringComparison.Ordinal) ? name[..^4] : name;
    }

    public static bool Looks(string name, IReadOnlyList<PsWord> arguments)
    {
        if (Looking.Contains(name)) return true;
        if (!LookingWith.TryGetValue(name, out var allowed)) return false;
        return arguments.Count == 0
            || allowed.Contains(arguments[0].Text) && !arguments.Any(w => w.Text.StartsWith("--output", StringComparison.OrdinalIgnoreCase) || w.Text == "--ext-diff");
    }

    /// <summary>What can be a small change, if the place is not a delicate one.</summary>
    public static readonly HashSet<string> FileChanges = Set("""
        new-item ni mkdir md add-content ac rename-item rni ren move-item mi mv move expand-archive compress-archive
        """);

    private static readonly HashSet<string> Network = Set("ping tracert nslookup resolve-dnsname test-netconnection test-connection invoke-webrequest iwr wget");

    public static bool AsksTheNetwork(string name) => Network.Contains(name);

    private static readonly (RiskReason Reason, HashSet<string> Names)[] Dangers =
    [
        (RiskReason.Delete, Set("ri rm del erase rd rmdir clear-content clc clear-recyclebin format format-volume clear-disk diskpart vssadmin cipher initialize-disk remove-partition")),
        (RiskReason.ShutDown, Set("stop-computer restart-computer shutdown logoff psshutdown")),
        (RiskReason.ClosePrograms, Set("stop-process spps kill taskkill pskill tskill")),
        (RiskReason.Send, Set("send-mailmessage scp sftp ftp ssh curl gh start-bitstransfer invoke-restmethod")),
        (RiskReason.Install, Set("winget choco scoop msiexec npm npx pip pip3 pipx cargo add-appxpackage remove-appxpackage add-windowscapability enable-windowsoptionalfeature")),
        (RiskReason.WindowsSettings, Set("""
            reg regedit set-itemproperty sp new-itemproperty remove-itemproperty rename-itemproperty clear-itemproperty
            set-service stop-service start-service restart-service suspend-service new-service remove-service spsv sasv sc net net1 netsh
            bcdedit schtasks register-scheduledtask unregister-scheduledtask enable-scheduledtask disable-scheduledtask set-scheduledtask
            set-executionpolicy set-mppreference add-mppreference icacls takeown attrib set-acl setx powercfg new-netfirewallrule set-netfirewallrule
            disable-netadapter enable-netadapter dism sfc fsutil set-date set-timezone rundll32 regsvr32
            """)),
        (RiskReason.RunOther, Set("""
            invoke-expression iex invoke-command icm start-job sajb start-threadjob powershell pwsh cmd wsl bash sh python python3 py node perl ruby
            wscript cscript mshta certutil bitsadmin add-type new-object import-module set-alias sal new-alias nal function filter
            """)),
        (RiskReason.Overwrite, Set("set-content out-file tee-object tee copy-item cp copy cpi xcopy robocopy export-csv epcsv export-clixml ffmpeg")),
    ];

    public static RiskReason ReasonOf(string name, IReadOnlyList<PsWord> arguments)
    {
        name = NameOf(name);
        if (name == "git") return arguments.Any(w => w.Text.Equals("push", StringComparison.OrdinalIgnoreCase)) ? RiskReason.Send : RiskReason.Unclear;
        foreach (var (reason, names) in Dangers)
            if (names.Contains(name)) return reason;
        if (name.StartsWith("remove-", StringComparison.Ordinal) || name.StartsWith("clear-", StringComparison.Ordinal)) return RiskReason.Delete;
        if (name.StartsWith("install-", StringComparison.Ordinal) || name.StartsWith("uninstall-", StringComparison.Ordinal)) return RiskReason.Install;
        return RiskReason.Unclear;
    }

    public static RiskReason ReasonOfMethod(string method) => method.ToLowerInvariant() switch
    {
        "delete" or "deleteonclose" or "movetorecyclebin" => RiskReason.Delete,
        "kill" or "closemainwindow" or "terminate" => RiskReason.ClosePrograms,
        "writealltext" or "writeallbytes" or "writealllines" or "copy" or "copyto" => RiskReason.Overwrite,
        "send" or "uploadstring" or "uploadfile" or "postasync" => RiskReason.Send,
        "start" or "invoke" or "shellexecute" or "run" => RiskReason.RunOther,
        _ => RiskReason.Unclear,
    };
}
