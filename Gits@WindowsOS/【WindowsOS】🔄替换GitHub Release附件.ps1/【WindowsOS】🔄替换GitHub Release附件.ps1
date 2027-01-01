# 脚本自述：
# - 名称：【WindowsOS】🔄替换GitHub Release附件.ps1
# - 用途：选择 GitHub 仓库、分支、已发布 Release 和本地同名附件，备份后替换并下载验证。
# - 平台：Windows 10 / 11，Windows PowerShell 5.1 或 PowerShell 7；依赖 Git、gh、fzf。
# - 边界：先回车阅读确认，fzf 子层 ← 返回，最终精确 YES 才删除旧附件并上传；失败保留现场。
# - 不切换分支、不移动 Tag、不提交推送、不创建版本、不自动回滚或重试覆盖。


# Jobs enter-choice emphasis is display-only; input and business decisions stay with callers.
# BEGIN JOBS_TERMINAL_STYLE_V1 - session-only colors; no profile or registry changes.
function New-JobsTerminalStyleState {
    if ($PSVersionTable.PSVersion.Major -lt 5) { return @{ JobsTerminalPlainFallback = $true; Before = @{} } }
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or $Host.Name -ne 'ConsoleHost') { return $null }
    if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected -or [Console]::IsErrorRedirected) { return $null }
    if ((Test-Path Env:NO_COLOR) -or $env:TERM -ieq 'dumb' -or $env:PLAIN_OUTPUT -eq '1') { return $null }
    foreach ($key in [Environment]::GetEnvironmentVariables().Keys) {
        if ([string]$key -match '^(?i:SOURCE_?TREE)') { return $null }
    }
    if (-not ('Jobs.TerminalStyleV1.Native' -as [type])) {
        try {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
namespace Jobs.TerminalStyleV1 {
    public static class Native {
        [StructLayout(LayoutKind.Explicit, Size=20, CharSet=CharSet.Unicode)]
        public struct InputRecord {
            [FieldOffset(0)] public ushort Kind;
            [FieldOffset(4)] public int Down;
            [FieldOffset(8)] public ushort Repeat;
            [FieldOffset(10)] public ushort Key;
            [FieldOffset(12)] public ushort Scan;
            [FieldOffset(14)] public char Character;
            [FieldOffset(16)] public uint Modifiers;
        }
        [DllImport("kernel32.dll")] static extern IntPtr GetStdHandle(int n);
        [DllImport("kernel32.dll")] static extern IntPtr GetConsoleWindow();
        [DllImport("kernel32.dll")] static extern bool GetConsoleMode(IntPtr h, out uint mode);
        [DllImport("kernel32.dll")] static extern bool SetConsoleMode(IntPtr h, uint mode);
        [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr h, uint milliseconds);
        [DllImport("kernel32.dll")] static extern bool GetNumberOfConsoleInputEvents(IntPtr h, out uint count);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)] static extern bool ReadConsoleInputW(IntPtr h, [Out] InputRecord[] records, uint count, out uint read);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)] static extern bool WriteConsoleInputW(IntPtr h, InputRecord[] records, uint count, out uint written);
        const string OwnerName = "JOBS_TERMINAL_STYLE_WINDOWS_OWNER";
        static readonly string[] Keys = { "10", "11", "4;0", "4;1", "4;2", "4;3", "4;4", "4;5", "4;6", "4;7", "4;8", "4;9", "4;10", "4;11", "4;12", "4;13", "4;14", "4;15" };
        static readonly string[] Hex = { "000000", "ff5f56", "5fd787", "ffd75f", "5fafff", "d787ff", "5fd7ff", "eeeeee", "9e9e9e", "ff8787", "87ffaf", "ffff87", "87bfff", "ffafff", "afffff", "ffffff" };
        static readonly Regex Reply = new Regex("\\x1b\\](?<key>10|11|4;[0-9]{1,2});(?<rgb>rgb:[0-9a-f]{1,4}/[0-9a-f]{1,4}/[0-9a-f]{1,4})(?:\\x07|\\x1b\\\\)", RegexOptions.IgnoreCase);
        public sealed class State {
            public IntPtr Input, Output;
            public uint OutputMode;
            public ConsoleColor Foreground, Background;
            public Dictionary<string,string> Original, Applied;
            public string Owner, PreviousOwner, Recovery;
            public bool Active, ModeChanged, Fallback;
            public Dictionary<string,string> EnvironmentBefore = new Dictionary<string,string>();
        }
        static string Escape(string key, string value) { return "\x1b]" + key + ";" + value + "\x07"; }
        static string Rgb(string hex) { return "rgb:" + hex.Substring(0,2) + "/" + hex.Substring(2,2) + "/" + hex.Substring(4,2); }
        static string Normal(string rgb) {
            string[] parts = rgb.Substring(4).Split('/');
            for (int n=0; n<3; n++) {
                int maximum = (1 << (4 * parts[n].Length)) - 1;
                int value = Convert.ToInt32(parts[n],16);
                parts[n] = ((value * 65535L + maximum/2) / maximum).ToString("x4");
            }
            return String.Join("/",parts);
        }
        // Preserve unrelated key/window records instead of consuming user input during color queries.
        static Dictionary<string,string> Query(State state) {
            uint pending;
            if (!GetNumberOfConsoleInputEvents(state.Input,out pending) || pending != 0) { return null; }
            StringBuilder commands = new StringBuilder();
            foreach (string key in Keys) { commands.Append(Escape(key,"?")); }
            Console.Write(commands.ToString());
            List<InputRecord> records = new List<InputRecord>();
            List<int> characterIndices = new List<int>();
            StringBuilder text = new StringBuilder();
            Dictionary<string,string> result = new Dictionary<string,string>();
            Stopwatch timer = Stopwatch.StartNew();
            try {
                while (timer.ElapsedMilliseconds < 600) {
                    if (result.Count == Keys.Length && GetNumberOfConsoleInputEvents(state.Input,out pending) && pending == 0) { break; }
                    if (WaitForSingleObject(state.Input,20) != 0) { continue; }
                    InputRecord[] item = new InputRecord[1]; uint read;
                    if (!ReadConsoleInputW(state.Input,item,1,out read) || read != 1) { break; }
                    int index = -1;
                    if (item[0].Kind == 1 && item[0].Character != '\0') {
                        if (item[0].Down != 0) { index = text.Length; text.Append(item[0].Character); }
                        else if (text.Length != 0 && text[text.Length-1] == item[0].Character) { index = text.Length-1; }
                    }
                    records.Add(item[0]); characterIndices.Add(index);
                    foreach (Match match in Reply.Matches(text.ToString())) {
                        string key = match.Groups["key"].Value;
                        if (Array.IndexOf(Keys,key) >= 0) { result[key] = match.Groups["rgb"].Value; }
                    }
                }
            } finally {
                bool[] used = new bool[text.Length];
                foreach (Match match in Reply.Matches(text.ToString())) {
                    for (int n=match.Index; n<match.Index+match.Length; n++) { used[n] = true; }
                }
                List<InputRecord> replay = new List<InputRecord>();
                for (int n=0; n<records.Count; n++) {
                    int index = characterIndices[n];
                    if (index < 0 || !used[index]) { replay.Add(records[n]); }
                }
                if (replay.Count != 0) {
                    uint written;
                    if (!WriteConsoleInputW(state.Input,replay.ToArray(),(uint)replay.Count,out written) || written != replay.Count) {
                        Console.Error.WriteLine("[Jobs] Could not replay terminal input; color protection is unavailable.");
                        result.Clear();
                    }
                }
            }
            return result.Count == Keys.Length ? result : null;
        }
        static void Plain(State state) {
            foreach (string key in new string[] { "NO_COLOR", "PLAIN_OUTPUT", "FORCE_COLOR", "CLICOLOR", "ANSI_COLORS_DISABLED" }) {
                state.EnvironmentBefore[key] = Environment.GetEnvironmentVariable(key);
                Environment.SetEnvironmentVariable(key, key == "FORCE_COLOR" || key == "CLICOLOR" ? "0" : "1");
            }
            state.Fallback = true;
        }
        public static void Enter(State state) {
            try {
                state.Input = GetStdHandle(-10); state.Output = GetStdHandle(-11);
                uint inputMode;
                if (!GetConsoleMode(state.Input,out inputMode) || !GetConsoleMode(state.Output,out state.OutputMode)) { Plain(state); return; }
                IntPtr window = GetConsoleWindow();
                if (window == IntPtr.Zero) { Plain(state); return; }
                string identity = window.ToInt64().ToString("x");
                state.PreviousOwner = Environment.GetEnvironmentVariable(OwnerName);
                if (!String.IsNullOrEmpty(state.PreviousOwner)) {
                    string[] owner = state.PreviousOwner.Split(':');
                    int pid; long started;
                    if (owner.Length == 3 && owner[0] == identity && Int32.TryParse(owner[1],out pid) && Int64.TryParse(owner[2],out started)) {
                        try { if (Process.GetProcessById(pid).StartTime.ToUniversalTime().Ticks == started) { return; } } catch {}
                    }
                }
                state.Foreground = Console.ForegroundColor; state.Background = Console.BackgroundColor;
                if ((state.OutputMode & 4) == 0) {
                    if (!SetConsoleMode(state.Output,state.OutputMode | 4)) { Plain(state); return; }
                    state.ModeChanged = true;
                }
                state.Original = Query(state);
                if (state.Original == null) { Restore(state); Plain(state); return; }
                state.Applied = new Dictionary<string,string>();
                state.Applied["10"] = "rgb:ff/ff/ff"; state.Applied["11"] = "rgb:00/00/00";
                for (int n=0; n<16; n++) { state.Applied["4;"+n] = Rgb(Hex[n]); }
                StringBuilder restore = new StringBuilder();
                foreach (string key in Keys) { restore.Append(Escape(key,state.Original[key])); }
                string encoded = Convert.ToBase64String(Encoding.UTF8.GetBytes(restore.ToString()));
                state.Recovery = Path.Combine(Path.GetTempPath(),"JobsTerminalStyle-"+Process.GetCurrentProcess().Id+"-"+Guid.NewGuid().ToString("N")+".ps1");
                string manual = "# Restore only the session colors saved by this Jobs script.\r\n"+
                    "if ([Console]::IsOutputRedirected) { throw 'Run in the original console.' }\r\n"+
                    "Add-Type -Namespace Jobs -Name RecoveryConsole -MemberDefinition '[System.Runtime.InteropServices.DllImport(\"kernel32.dll\")] public static extern System.IntPtr GetStdHandle(int n); [System.Runtime.InteropServices.DllImport(\"kernel32.dll\")] public static extern bool GetConsoleMode(System.IntPtr h, out uint m); [System.Runtime.InteropServices.DllImport(\"kernel32.dll\")] public static extern bool SetConsoleMode(System.IntPtr h, uint m);'\r\n"+
                    "$h = [Jobs.RecoveryConsole]::GetStdHandle(-11); [uint32]$m = 0\r\n"+
                    "if (-not [Jobs.RecoveryConsole]::GetConsoleMode($h, [ref]$m)) { throw 'Run in the original console.' }\r\n"+
                    "try {\r\nif (-not [Jobs.RecoveryConsole]::SetConsoleMode($h, ($m -bor 4))) { throw 'Cannot enable terminal recovery.' }\r\n"+
                    "[Console]::Write([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('"+encoded+"')))\r\n"+
                    "[Console]::ForegroundColor = [ConsoleColor]"+((int)state.Foreground)+"\r\n"+
                    "[Console]::BackgroundColor = [ConsoleColor]"+((int)state.Background)+"\r\n"+
                    "[Console]::Write([string][char]27 + '[39;49m')\r\n"+
                    "} finally { [void][Jobs.RecoveryConsole]::SetConsoleMode($h, $m) }\r\n";
                File.WriteAllText(state.Recovery,manual,new UTF8Encoding(false));
                state.Owner = identity+":"+Process.GetCurrentProcess().Id+":"+Process.GetCurrentProcess().StartTime.ToUniversalTime().Ticks;
                Environment.SetEnvironmentVariable(OwnerName,state.Owner);
                state.Active = true;
                foreach (string key in Keys) { Console.Write(Escape(key,state.Applied[key])); }
                Console.ForegroundColor = ConsoleColor.White; Console.BackgroundColor = ConsoleColor.Black;
                Dictionary<string,string> check = Query(state);
                foreach (string key in Keys) {
                    if (check == null || Normal(check[key]) != Normal(state.Applied[key])) { Restore(state); Plain(state); return; }
                }
            } catch (Exception error) {
                Restore(state); Plain(state);
                Console.Error.WriteLine("[Jobs] Terminal style unavailable: " + error.Message);
            }
        }
        public static void Restore(State state) {
            if (state == null) { return; }
            try {
                if (state.Active) {
                    Dictionary<string,string> current = Query(state);
                    bool complete = current != null;
                    if (current != null) {
                        bool restoreForeground = Console.ForegroundColor == ConsoleColor.White && Normal(current["10"]) == Normal(state.Applied["10"]) && Normal(current["4;15"]) == Normal(state.Applied["4;15"]);
                        bool restoreBackground = Console.BackgroundColor == ConsoleColor.Black && Normal(current["11"]) == Normal(state.Applied["11"]) && Normal(current["4;0"]) == Normal(state.Applied["4;0"]);
                        foreach (string key in Keys) {
                            if (Normal(current[key]) == Normal(state.Applied[key])) { Console.Write(Escape(key,state.Original[key])); }
                            else if (Normal(current[key]) != Normal(state.Original[key])) {
                                complete = false; Console.Error.WriteLine("[Jobs] Kept a concurrent color change: " + key);
                            }
                        }
                        if (restoreForeground) { Console.ForegroundColor = state.Foreground; Console.Write("\x1b[39m"); }
                        if (restoreBackground) { Console.BackgroundColor = state.Background; Console.Write("\x1b[49m"); }
                    }
                    if (complete) {
                        Dictionary<string,string> check = Query(state);
                        foreach (string key in Keys) { if (check == null || Normal(check[key]) != Normal(state.Original[key])) { complete = false; } }
                    }
                    if (complete) { File.Delete(state.Recovery); }
                    else { Console.Error.WriteLine("[Jobs] Color restore needs review. Manual recovery: powershell -NoProfile -File \""+state.Recovery+"\""); }
                }
            } catch (Exception error) {
                Console.Error.WriteLine("[Jobs] Color restore failed: "+error.Message+"; recovery: "+state.Recovery);
            } finally {
                if (state.Owner != null && Environment.GetEnvironmentVariable(OwnerName) == state.Owner) { Environment.SetEnvironmentVariable(OwnerName,state.PreviousOwner); }
                state.Active = false;
                uint currentMode;
                if (state.ModeChanged && GetConsoleMode(state.Output,out currentMode) && currentMode == (state.OutputMode | 4)) { SetConsoleMode(state.Output,state.OutputMode); }
                state.ModeChanged = false;
                if (state.Fallback) {
                    foreach (KeyValuePair<string,string> pair in state.EnvironmentBefore) {
                        string applied = pair.Key == "FORCE_COLOR" || pair.Key == "CLICOLOR" ? "0" : "1";
                        if (Environment.GetEnvironmentVariable(pair.Key) == applied) { Environment.SetEnvironmentVariable(pair.Key,pair.Value); }
                    }
                    state.Fallback = false;
                }
            }
        }
    }
}
'@
        } catch {
            [Console]::Error.WriteLine('[Jobs] Terminal style setup failed; using plain output: ' + $_.Exception.Message)
            return @{ JobsTerminalPlainFallback = $true; Before = @{} }
        }
    }
    return New-Object Jobs.TerminalStyleV1.Native+State
}
# Guard setup is optional; failure keeps business behavior and the user's original terminal settings.
function Start-JobsTerminalStyle {
    param($State)
    if ($State -is [Collections.IDictionary] -and $State.Contains('JobsTerminalPlainFallback')) {
        foreach ($key in @('NO_COLOR', 'PLAIN_OUTPUT', 'FORCE_COLOR', 'CLICOLOR', 'ANSI_COLORS_DISABLED')) {
            $State.Before[$key] = [Environment]::GetEnvironmentVariable($key)
            [Environment]::SetEnvironmentVariable($key, $(if (@('FORCE_COLOR', 'CLICOLOR') -contains $key) { '0' } else { '1' }))
        }
        return
    }
    if ($null -ne $State) { [Jobs.TerminalStyleV1.Native]::Enter($State) }
}
# A finally block also runs for script exit and Ctrl+C; direct .NET calls avoid stopped pipelines.
function Stop-JobsTerminalStyle {
    param($State)
    if ($State -is [Collections.IDictionary] -and $State.Contains('JobsTerminalPlainFallback')) {
        foreach ($key in $State.Before.Keys) {
            $applied = if (@('FORCE_COLOR', 'CLICOLOR') -contains $key) { '0' } else { '1' }
            if ([Environment]::GetEnvironmentVariable($key) -ceq $applied) { [Environment]::SetEnvironmentVariable($key, $State.Before[$key]) }
        }
        return
    }
    if ($null -ne $State) { [Jobs.TerminalStyleV1.Native]::Restore($State) }
}
# END JOBS_TERMINAL_STYLE_V1

$__jobsTerminalStyleState = $null
try {
    if ($MyInvocation.InvocationName -ne '.') {
        $__jobsTerminalStyleState = New-JobsTerminalStyleState
        Start-JobsTerminalStyle $__jobsTerminalStyleState
    }
# BEGIN JOBS_TERMINAL_STYLE_ORIGINAL_BODY
function Test-JobsEnterChoiceColor {
    param([Collections.IDictionary]$Capabilities = $null)
    if ($null -eq $Capabilities) {
        try {
            $environment = [Environment]::GetEnvironmentVariables('Process')
            $Capabilities = @{ HostName = $Host.Name; InputRedirected = [Console]::IsInputRedirected; OutputRedirected = [Console]::IsOutputRedirected;
                               ErrorRedirected = [Console]::IsErrorRedirected; NoColorPresent = $environment.Contains('NO_COLOR');
                               PlainOutput = $env:PLAIN_OUTPUT; Term = $env:TERM; Windows = ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT); VirtualTerminal = $false; SourceTree = ($env:IS_SOURCETREE_RUNTIME -eq '1') }
            if ($null -ne $Host.UI.PSObject.Properties['SupportsVirtualTerminal']) { $Capabilities.VirtualTerminal = $Host.UI.SupportsVirtualTerminal }
            foreach ($key in $environment.Keys) { if ([string]$key -match '^(?i:SOURCE_?TREE)') { $Capabilities.SourceTree = $true; break } }
        } catch { return $false }
    }
    return ($Capabilities.HostName -eq 'ConsoleHost' -and -not $Capabilities.InputRedirected -and -not $Capabilities.OutputRedirected -and
            -not $Capabilities.ErrorRedirected -and -not $Capabilities.NoColorPresent -and $Capabilities.PlainOutput -ne '1' -and
            $Capabilities.Term -ine 'dumb' -and (-not [string]::IsNullOrEmpty($Capabilities.Term) -or ($Capabilities.Contains('Windows') -and $Capabilities.Windows)) -and -not $Capabilities.SourceTree -and $Capabilities.VirtualTerminal)
}
# Older hosts keep native colors without sending unsupported bold escape sequences.
function Test-JobsEnterChoiceBold {
    $property = $Host.UI.PSObject.Properties['SupportsVirtualTerminal']
    return ($null -ne $property -and [bool]$property.Value)
}
# 识别展示地址边界，保留查询、编码与配对括号。
function Get-JobsUrlRanges {
    param([string]$Text)
    $pattern = '[A-Za-z][A-Za-z0-9+.-]*://[^\s<>"''\x1b]+'
    $punctuation = '，。；：！？、（）【】《》「」『』“”‘’'
    $offset = 0
    while ($offset -lt $Text.Length) {
        $match = [regex]::Match($Text.Substring($offset), $pattern)
        if (-not $match.Success) { break }
        $start = $offset + $match.Index
        $url = $match.Value
        foreach ($mark in $punctuation.ToCharArray()) {
            $at = $url.IndexOf($mark)
            if ($at -ge 0) { $url = $url.Substring(0, $at) }
        }
        while ($url.Length) {
            $last = $url.Substring($url.Length - 1, 1)
            $unmatched = $false
            foreach ($pair in @(@('(', ')'), @('[', ']'), @('{', '}'))) {
                if ($last -eq $pair[1] -and ([regex]::Matches($url, [regex]::Escape($pair[1]))).Count -gt ([regex]::Matches($url, [regex]::Escape($pair[0]))).Count) { $unmatched = $true }
            }
            if ('. , ; : ! ?'.Split(' ') -contains $last -or $unmatched) { $url = $url.Substring(0, $url.Length - 1) }
            else { break }
        }
        [pscustomobject]@{ Start = $start; End = $start + $url.Length }
        $offset = $start + $url.Length
    }
}
# 给可见地址标绿下划线，并恢复原SGR上下文。
function Format-JobsUrlText {
    param([AllowEmptyString()][string]$Text, [switch]$Color)
    $control = '\x1b\][^\x1b\x07]*(?:\x07|\x1b\\)|\x1b\[[0-?]*[ -/]*[@-~]'
    $sgr = '\x1b\[[0-9;:]*m'
    $value = [regex]::Replace($Text, $control, {
        param($match)
        if ($Color -and $match.Value -match ('^' + $sgr + '$')) { return $match.Value }
        return ''
    })
    if (-not $Color) { return $value }
    $styles = @{}; $visible = New-Object Text.StringBuilder; $offset = 0
    foreach ($match in [regex]::Matches($value, $sgr)) {
        [void]$visible.Append($value.Substring($offset, $match.Index - $offset))
        $index = $visible.Length
        if (-not $styles.ContainsKey($index)) { $styles[$index] = '' }
        $styles[$index] += $match.Value
        $offset = $match.Index + $match.Length
    }
    [void]$visible.Append($value.Substring($offset))
    $plain = $visible.ToString(); $starts = @{}; $ends = @{}
    # 仅在显示层为退出码数字着色，保留原样式和纯文本日志。
    $exitStarts = @{}; $exitEnds = @{}
    foreach ($match in [regex]::Matches($plain, '(?i)(?:退出[码碼]|exit[ -]?code)[ \t]*(?:[：:=为][ \t]*)?([+-]?[0-9]+)(?![0-9]|\.[0-9]|[a-z_])')) {
        $number = $match.Groups[1]
        $exitStarts[$number.Index] = if ($number.Value -match '^[+-]?0+$') { '[1;32m' } else { '[1;31m' }
        $exitEnds[$number.Index + $number.Length - 1] = $true
    }
    foreach ($range in @(Get-JobsUrlRanges $plain)) { $starts[$range.Start] = $true; $ends[$range.End - 1] = $true }
    $escape = [string][char]27; $active = ''; $inUrl = $false; $output = New-Object Text.StringBuilder
    for ($index = 0; $index -le $plain.Length; $index++) {
        if ($styles.ContainsKey($index)) {
            $tokens = $styles[$index]; [void]$output.Append($tokens)
            foreach ($match in [regex]::Matches($tokens, $sgr)) {
                $token = $match.Value; $code = $token.Substring(2, $token.Length - 3)
                $fields = $code.Split(';'); $reset = $code -eq ''
                for ($item = 0; $item -lt $fields.Count; $item++) {
                    if ($fields[$item] -eq '0') { $reset = $true }
                    if (@('38', '48', '58') -contains $fields[$item] -and $item + 1 -lt $fields.Count) {
                        if ($fields[$item + 1] -eq '2') { $item += 4 }
                        elseif ($fields[$item + 1] -eq '5') { $item += 2 }
                    }
                }
                if ($reset) { $active = '' }
                $active += $token
            }
            if ($inUrl) { [void]$output.Append($escape + '[32;4m') }
        }
        if ($index -eq $plain.Length) { break }
        if ($starts.ContainsKey($index)) { [void]$output.Append($escape + '[32;4m'); $inUrl = $true }
        if (!$inUrl -and $exitStarts.ContainsKey($index)) { [void]$output.Append($escape + $exitStarts[$index]) }
        [void]$output.Append($plain[$index])
        if (!$inUrl -and $exitEnds.ContainsKey($index)) { [void]$output.Append($escape + '[0m' + $active) }
        if ($ends.ContainsKey($index)) { [void]$output.Append($escape + '[0m' + $active); $inUrl = $false }
    }
    return $output.ToString()
}
# 按现行询问规则合成展示字符串，保持输入原文。
function Format-JobsDisplayText {
    param([AllowEmptyString()][string]$Text, [switch]$Question, [switch]$Color, [string]$BaseStyle = '')
    if (-not $Color) { return (Format-JobsUrlText $Text) }

    $escape = [string][char]27
    if ($Question) {
        $plain = Format-JobsUrlText $Text
        if ($plain.Length -eq 0) { return $plain }
        if ($plain -match '(?i)(?:退出[码碼]|exit[ -]?code)[ \t]*(?:[：:=为][ \t]*)?([+-]?[0-9]+)(?![0-9]|\.[0-9]|[a-z_])') {
            return Format-JobsUrlText ($escape + '[1;31m' + $plain + $escape + '[0m') -Color
        }
        return ($escape + '[1;31m' + $plain + $escape + '[0m')
    }

    $rendered = Format-JobsUrlText ($BaseStyle + $Text) -Color
    if ($BaseStyle) { $rendered += $escape + '[0m' }
    return $rendered
}
# 按调用者明确指定的ConsoleColor计算临时展示色。
function Get-JobsDisplayBaseStyle {
    param([Collections.IDictionary]$Parameters)
    $codes = @{ Black=30; DarkBlue=34; DarkGreen=32; DarkCyan=36; DarkRed=31; DarkMagenta=35; DarkYellow=33; Gray=37; DarkGray=90; Blue=94; Green=92; Cyan=96; Red=91; Magenta=95; Yellow=93; White=97 }
    $style = ''; $escape = [string][char]27
    if ($Parameters.ContainsKey('ForegroundColor')) { $style += $escape + '[' + $codes[[string]$Parameters.ForegroundColor] + 'm' }
    if ($Parameters.ContainsKey('BackgroundColor')) { $style += $escape + '[' + ($codes[[string]$Parameters.BackgroundColor] + 10) + 'm' }
    return $style
}
function Write-JobsEnterChoiceText {
    [CmdletBinding()]
    param([Parameter(Position=0)][AllowNull()][object]$Object, [switch]$NoNewline, [ConsoleColor]$ForegroundColor, [ConsoleColor]$BackgroundColor, [object]$Separator = ' ', [switch]$Question)
    $text = if ($Object -is [array]) { $Object -join [string]$Separator } else { [string]$Object }
    $plain = Format-JobsUrlText $text
    if (-not (Test-JobsEnterChoiceColor)) { Write-Host $plain -NoNewline:$NoNewline; return }
    $baseStyle = Get-JobsDisplayBaseStyle $PSBoundParameters
    $rendered = Format-JobsDisplayText $text -Question:$Question -Color -BaseStyle $baseStyle
    $message = New-Object Management.Automation.HostInformationMessage
    $message.Message = $plain
    $message.NoNewLine = [bool]$NoNewline
    if ($PSBoundParameters.ContainsKey('ForegroundColor')) { $message.ForegroundColor = $ForegroundColor }
    if ($PSBoundParameters.ContainsKey('BackgroundColor')) { $message.BackgroundColor = $BackgroundColor }
    Write-Information -MessageData $message -Tags 'JobsDisplay' -InformationAction SilentlyContinue
    [Console]::Write($rendered)
    if (-not $NoNewline) { [Console]::WriteLine() }
}
# Delegate the original reader, including secure input and EOF behavior, after prompt display.
function Read-JobsEnterChoiceHost {
    [CmdletBinding()]
    param([Parameter(Position=0)][string]$Prompt, [switch]$AsSecureString, [switch]$MaskInput)
    if (-not (Test-JobsEnterChoiceColor)) {
        $plainArguments = @{}
        foreach ($key in $PSBoundParameters.Keys) { $plainArguments[$key] = $PSBoundParameters[$key] }
        if ($plainArguments.ContainsKey('Prompt')) { $plainArguments.Prompt = Format-JobsUrlText $Prompt }
        return (Read-Host @plainArguments)
    }
    Write-JobsEnterChoiceText ($Prompt + ': ') -NoNewline -Question
    $readerArguments = @{}
    foreach ($key in $PSBoundParameters.Keys) {
        if ($key -ne 'Prompt') { $readerArguments[$key] = $PSBoundParameters[$key] }
    }
    return (Read-Host @readerArguments)
}

$script:ReleaseState = $null

# 展示无需依赖或文件写入的帮助。
function Show-ReleaseHelp {
    Write-JobsEnterChoiceText '用法：.\【WindowsOS】🔄替换GitHub Release附件.cmd [分支 版本Tag] [选项]'
    Write-JobsEnterChoiceText '  main v1.0.0          校验分支包含 Tag 提交，替换该版本的同名附件。'
    Write-JobsEnterChoiceText '  --repo-dir 目录      基 Git 仓库，包含本仓及直属已初始化子模块。'
    Write-JobsEnterChoiceText '  --source-dir 目录    新附件目录，只读取顶层精确同名非空普通文件。'
    Write-JobsEnterChoiceText '  --help              显示帮助；不联网、不登录、不安装、不创建日志。'
    Write-JobsEnterChoiceText '位置参数同时提供或同时省略；省略时 fzf 选择分支和 Release。'
    Write-JobsEnterChoiceText '单选 Enter 确认；多选 Enter 勾选/取消、Space 确认、Ctrl+A 全选、Ctrl+D 清空。'
    Write-JobsEnterChoiceText '非根选择器 ← 返回上一层，目录输入 :back 返回，Esc / Ctrl+C 取消，空选不执行。'
    Write-JobsEnterChoiceText '仅支持 github.com 已发布且可修改的 Release；不执行上传文件本身。'
}
# 在建立运行目录前说明用途、风险并请求回车。
function Show-ReleaseIntro {
    param([string[]]$Arguments)
    Write-JobsEnterChoiceText '【WindowsOS】🔄替换GitHub Release附件.ps1' -ForegroundColor Green
    Write-JobsEnterChoiceText '1、用途：选择仓库、分支、Release 和本地同名附件，备份后更新远端。' -ForegroundColor Green
    Write-JobsEnterChoiceText '2、分支仅校验 Tag 历史，上传内容来自本地；不切分支、不提交推送或移动 Tag。' -ForegroundColor Green
    Write-JobsEnterChoiceText '3、精确 YES 后按已备份的附件 ID 删除旧文件，再上传；失败可能只完成一部分。' -ForegroundColor Green
    Write-JobsEnterChoiceText '4、fzf 子层 ← 返回上层；Esc / Ctrl+C 取消；日志、快照及 RESTORE.txt 保留在临时目录。' -ForegroundColor Green
    Write-JobsEnterChoiceText '继续后检查 Git for Windows，缺失时安装，旧版升级至官方稳定版并复检。' -ForegroundColor Green
    if ($Arguments -ccontains '--help') {
        Show-ReleaseHelp
        return $false
    }
    if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) {
        throw '本工具需要交互终端；请双击 CMD 或在 Windows Terminal 运行。--help 可非交互查看。'
    }
    do {
        Write-JobsEnterChoiceText '直接按回车继续，Ctrl+C 取消：' -NoNewline -Question
        $introAnswer = [Console]::ReadLine()
        if ($null -eq $introAnswer) { throw '输入已结束，已取消。' }
    } while ($introAnswer.Length -ne 0)
    return $true
}
# 读取一行并把 EOF 当作停止条件。
function Read-ReleaseInput {
    param([string]$Prompt)
    Write-JobsEnterChoiceText ($Prompt + '：') -NoNewline -Question
    $line = [Console]::ReadLine()
    if ($null -eq $line) {
        throw '输入已结束，停止操作。'
    }
    return $line
}
# 建立独立运行目录与仅影响当前进程的工具环境。
function Initialize-ReleaseRuntime {
    $script:ReleaseState = @{
        WorkDir = Join-Path ([IO.Path]::GetTempPath()) ('GitHub-Release-Replace.' + [Guid]::NewGuid().ToString('N'))
        LogFile = ''; RepoOption = ''; SourceOption = ''; BranchArgument = ''; TagArgument = ''
        RepoDir = ''; Repository = ''; Branch = ''; Tag = ''; SourceDir = ''; TagSha = ''; BranchSha = ''
        RepoDirs = @(); Selected = @(); Selection = @(); ExpectedAssets = @(); Plan = $null
        Queries = @{}; Action = ''; Picked = @(); Steps = @(); Completed = 0; UploadStarted = $false
        Utf8 = New-Object Text.UTF8Encoding($false)
    }
    [void][IO.Directory]::CreateDirectory($script:ReleaseState.WorkDir)
    $script:ReleaseState.LogFile = Join-Path $script:ReleaseState.WorkDir 'Release-Replace.log'
    [IO.File]::WriteAllText($script:ReleaseState.LogFile, '', $script:ReleaseState.Utf8)
    $env:GH_HOST = 'github.com'
    $env:GH_PAGER = 'cat'
    $env:GH_PROMPT_DISABLED = '1'
    Write-ReleaseLog ('➤ 本次材料：' + $script:ReleaseState.WorkDir)
}
# 同步显示并落盘纯文本日志。
function Write-ReleaseLog {
    param([string]$Message)
    Write-JobsEnterChoiceText $Message
    if ($script:ReleaseState -and $script:ReleaseState.LogFile) {
        [IO.File]::AppendAllText($script:ReleaseState.LogFile, $Message + [Environment]::NewLine, $script:ReleaseState.Utf8)
    }
}
# 对 Windows 原生命令行参数逐项引用，避免空格与引号改变边界。
function ConvertTo-NativeArgument {
    param([AllowEmptyString()][string]$Value)
    $escaped = [regex]::Replace($Value, '(\\*)"', '$1$1\"')
    $escaped = [regex]::Replace($escaped, '(\\+)$', '$1$1')
    return '"' + $escaped + '"'
}
# 执行原生程序；二进制 stdout 直接写流，避免 PowerShell 5.1 转码损坏附件。
function Invoke-ReleaseProcess {
    param([string]$File, [string[]]$Arguments, [string]$OutputFile = '', [string]$WorkingDirectory = '', [switch]$AllowFailure)
    $command = Get-Command $File -CommandType Application -ErrorAction Stop | Select-Object -First 1
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $command.Source
    $info.Arguments = (($Arguments | ForEach-Object { ConvertTo-NativeArgument $_ }) -join ' ')
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardErrorEncoding = New-Object Text.UTF8Encoding($false)
    if ($WorkingDirectory) { $info.WorkingDirectory = $WorkingDirectory }
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $info
    $memory = $null
    $stream = $null
    $started = $false
    try {
        [void]$process.Start()
        $started = $true
        $errorTask = $process.StandardError.ReadToEndAsync()
        if ($OutputFile) {
            $stream = [IO.File]::Open($OutputFile, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
            $process.StandardOutput.BaseStream.CopyTo($stream)
            $stream.Dispose()
            $stream = $null
            $output = ''
        } else {
            $memory = New-Object IO.MemoryStream
            $process.StandardOutput.BaseStream.CopyTo($memory)
            $output = [Text.Encoding]::UTF8.GetString($memory.ToArray())
        }
        $process.WaitForExit()
        $errors = $errorTask.GetAwaiter().GetResult()
        if ($errors -and $script:ReleaseState -and $script:ReleaseState.LogFile) {
            [IO.File]::AppendAllText($script:ReleaseState.LogFile, $errors, $script:ReleaseState.Utf8)
        }
        $code = $process.ExitCode
        if ($code -ne 0 -and -not $AllowFailure) {
            throw ('命令失败：{0}，退出码 {1}；详见本轮日志。' -f $File, $code)
        }
        return [pscustomobject]@{ Code = $code; Output = $output; Error = $errors }
    } finally {
        if ($stream) { $stream.Dispose() }
        if ($memory) { $memory.Dispose() }
        if ($started -and -not $process.HasExited) { $process.Kill() }
        $process.Dispose()
    }
}
# 保存审计 JSON，数组的零项和单项形状保持不变。
function Save-ReleaseJson {
    param([object]$Value, [string]$Path)
    $json = ConvertTo-Json -InputObject $Value -Depth 60
    [IO.File]::WriteAllText($Path, $json, $script:ReleaseState.Utf8)
}
# 读取固定 GitHub 主机的 JSON；写操作不自动重试。
function Get-ReleaseApi {
    param([string]$Endpoint)
    $result = Invoke-ReleaseProcess 'gh' @('api', '--hostname', 'github.com', '--method', 'GET', $Endpoint)
    try { return ConvertFrom-Json -InputObject $result.Output } catch { throw ('GitHub JSON 响应无法解析：' + $Endpoint) }
}
# 逐页读取列表并校验数组形状，避免漏掉第 100 项之后的附件。
function Get-ReleaseApiArray {
    param([string]$Endpoint)
    $result = Invoke-ReleaseProcess 'gh' @('api', '--hostname', 'github.com', '--method', 'GET', '--paginate', '--slurp', $Endpoint)
    try { $pages = @(ConvertFrom-Json -InputObject $result.Output) } catch { throw ('GitHub 分页响应无法解析：' + $Endpoint) }
    if (-not $result.Output.TrimStart().StartsWith('[')) { throw '分页响应必须是数组。' }
    $all = New-Object 'Collections.Generic.List[object]'
    foreach ($page in $pages) {
        if ($page -isnot [Array]) { throw '分页响应中存在非数组页面。' }
        foreach ($item in $page) { $all.Add($item) }
    }
    return ,($all.ToArray())
}
# 解析参数并要求分支、Tag 成对提供。
function Read-ReleaseArguments {
    param([string[]]$Arguments)
    $positional = New-Object 'Collections.Generic.List[string]'
    for ($i = 0; $i -lt $Arguments.Count; $i++) {
        $argument = $Arguments[$i]
        if ($argument -ceq '--repo-dir' -or $argument -ceq '--source-dir') {
            if ($i + 1 -ge $Arguments.Count) { throw ($argument + ' 缺少目录。') }
            $i++
            if ($argument -ceq '--repo-dir') { $script:ReleaseState.RepoOption = $Arguments[$i] }
            else { $script:ReleaseState.SourceOption = $Arguments[$i] }
        } elseif ($argument.StartsWith('--')) { throw ('未知选项：' + $argument) }
        else { $positional.Add($argument) }
    }
    if ($positional.Count -ne 0 -and $positional.Count -ne 2) { throw '位置参数必须同时提供：分支 版本Tag。' }
    if ($positional.Count -eq 2) {
        if ([string]::IsNullOrEmpty($positional[0]) -or [string]::IsNullOrEmpty($positional[1]) -or ($positional -join '') -match '\p{Cc}') { throw '分支和 Tag 不能为空或包含控制字符。' }
        $script:ReleaseState.BranchArgument = $positional[0]
        $script:ReleaseState.TagArgument = $positional[1]
    }
}
# 只在已选 Git 业务中体检，按官方稳定版补装或升级 Git for Windows。
function Invoke-JobsWindowsGitHealth {
    param([switch]$ProbeOnly)
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { return }
    $ErrorActionPreference = 'Stop'
    $PSNativeCommandUseErrorActionPreference = $false
    $ProgressPreference = 'SilentlyContinue'
    # 版本号第四段为 Windows 打包修订号，不能只比较 Git 主版本。
    function Read-JobsGitVersion([string]$Exe) {
        try {
            $line = & $Exe --version 2>$null
            if ($LASTEXITCODE -eq 0 -and [string]$line -match '^git version (\d+\.\d+\.\d+)\.windows\.(\d+)\s*$') {
                return [version]($Matches[1] + '.' + $Matches[2])
            }
        } catch [Management.Automation.PipelineStoppedException] { throw }
        catch { return $null }
    }
    # 优先保留已有 PATH 和动态代理，另查安装器登记位置及未刷新到本进程的标准目录。
    function Find-JobsWindowsGit([version]$Minimum) {
        $paths = @(Get-Command git.exe -All -CommandType Application -ErrorAction SilentlyContinue |
            ForEach-Object { $_.Source })
        foreach ($key in 'HKCU:\Software\GitForWindows','HKLM:\Software\GitForWindows') {
            $root = Get-ItemPropertyValue -LiteralPath $key -Name InstallPath -ErrorAction SilentlyContinue
            if ($root) { $paths += [IO.Path]::Combine($root,'cmd','git.exe') }
        }
        foreach ($base in $env:ProgramW6432,$env:ProgramFiles,$env:LOCALAPPDATA) {
            if (-not $base) { continue }
            $sub = if ($base -eq $env:LOCALAPPDATA) { 'Programs\Git\cmd\git.exe' } else { 'Git\cmd\git.exe' }
            $paths += [IO.Path]::Combine($base,$sub)
        }
        $seen = @{}
        foreach ($exe in $paths) {
            if ($seen[$exe] -or -not [IO.Path]::IsPathRooted($exe) -or -not [IO.File]::Exists($exe)) { continue }
            $seen[$exe] = $true
            $version = Read-JobsGitVersion $exe
            if ($version -and $version -ge $Minimum) {
                return [pscustomobject]@{ Path = $exe; Version = $version }
            }
        }
    }
    # 同一发行页只允许对应架构的唯一正式安装器，校验后持有只读句柄直至安装结束。
    function Install-JobsWindowsGit($Release, [version]$Target) {
        $arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
        $suffix = switch ($arch) {
            'AMD64' { '64-bit' }
            'ARM64' { 'arm64' }
            default { throw "Git for Windows 未支持此架构 $arch。" }
        }
        $number = if ($Target.Revision -eq 1) { $Target.ToString(3) } else { $Target.ToString() }
        $name = "Git-$number-$suffix.exe"
        $url = 'https://github.com/git-for-windows/git/releases/download/' + $Release.tag_name + '/' + $name
        $assets = @($Release.assets | Where-Object { $_.name -ceq $name })
        if ($assets.Count -ne 1 -or $assets[0].browser_download_url -cne $url -or
            $assets[0].size -le 0 -or $assets[0].digest -cnotmatch '^sha256:[a-f0-9]{64}$') {
            throw "Git for Windows 官方安装包或 SHA-256 无法核实，已停止。$name"
        }
        $file = [IO.Path]::Combine([IO.Path]::GetTempPath(),('JobsGit-' + [guid]::NewGuid().ToString('N') + '.exe'))
        Write-Host "Git for Windows 安装或升级至 $Target，使用官方安装器默认位置及已有配置。$url"
        try {
            Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $file -TimeoutSec 300
            $stream = [IO.File]::Open($file,'Open','Read','Read')
            try {
                if ($stream.Length -ne $assets[0].size -or
                    ('sha256:' + (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash) -ine $assets[0].digest) {
                    throw 'Git for Windows 安装包大小或 SHA-256 不符。'
                }
                $options = @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/NOCLOSEAPPLICATIONS','/SP-')
                $setup = Start-Process -FilePath $file -ArgumentList $options -PassThru -Wait
                if ($setup.ExitCode -ne 0) { throw "Git for Windows 安装失败，退出码 $($setup.ExitCode)。" }
            } finally { $stream.Dispose() }
        } finally { [IO.File]::Delete($file) }
    }
    $mutex = [Threading.Mutex]::new($false, 'Local\Jobs.GitForWindows.Health')
    $locked = $false
    $tls = [Net.ServicePointManager]::SecurityProtocol
    try {
        try { $locked = $mutex.WaitOne(300000) }
        catch [Threading.AbandonedMutexException] { $locked = $true }
        if (-not $locked) { throw '等待另一项 Git 安装超时，请稍后重试。' }
        $git = Find-JobsWindowsGit ([version]'0.0')
        $release = $null
        $target = [AppDomain]::CurrentDomain.GetData('Jobs.GitForWindows.StableVersion')
        if (-not $target -or -not $git -or $git.Version -lt $target) {
            if ($PSVersionTable.PSVersion.Major -le 5) {
                [Net.ServicePointManager]::SecurityProtocol = $tls -bor [Net.SecurityProtocolType]::Tls12
            }
            try {
                $release = Invoke-RestMethod -UseBasicParsing -TimeoutSec 15 -Uri 'https://api.github.com/repos/git-for-windows/git/releases/latest'
            } catch [Management.Automation.PipelineStoppedException] { throw }
            catch {
                if (-not $git -or ($target -and $git.Version -lt $target)) {
                    throw ('无法获取 Git for Windows 官方稳定版，未继续。' + $_.Exception.Message)
                }
                Write-Warning "未能联网核实 Git 最新版，本次沿用可运行版本 $($git.Version)。"
            }
            if (-not $release -and -not $git) { throw '未取得 Git for Windows 正式版本信息。' }
            if ($release) {
                if ($release.draft -or $release.prerelease -or $release.tag_name -cnotmatch '^v(\d+\.\d+\.\d+)\.windows\.(\d+)$') {
                    throw '无法识别 Git for Windows 官方稳定版。'
                }
                $target = [version]($Matches[1] + '.' + $Matches[2])
                [AppDomain]::CurrentDomain.SetData('Jobs.GitForWindows.StableVersion', $target)
            }
        }
        if ($target -and (-not $git -or $git.Version -lt $target)) {
            $git = Find-JobsWindowsGit $target
            if (-not $git) {
                if ($ProbeOnly) {
                    $needed = [InvalidOperationException]::new("需要安装或升级 Git for Windows 至 $target。")
                    $needed.Data['JobsGitInstallRequired'] = $true
                    throw $needed
                }
                Install-JobsWindowsGit $release $target
                $git = Find-JobsWindowsGit $target
            }
        }
        if (-not $git) { throw "未找到可运行的 Git for Windows $target，请检查安装权限及 PATH。" }
        $current = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $current -or $current.Source -ine $git.Path) {
            $env:Path = [IO.Path]::GetDirectoryName($git.Path) + ';' + $env:Path
        }
        $active = Get-Command git -CommandType Application | Select-Object -First 1
        if ($active.Source -ine $git.Path -or (Read-JobsGitVersion $active.Source) -ne $git.Version) {
            throw '当前进程的 git.exe 复检失败，已停止。'
        }
    } finally {
        if ($PSVersionTable.PSVersion.Major -le 5) { [Net.ServicePointManager]::SecurityProtocol = $tls }
        if ($locked) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}
# 验证 Windows 宿主，补齐 Git，再核对 gh、fzf 和登录。
function Test-ReleaseEnvironment {
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or [Environment]::OSVersion.Version.Major -lt 10) { throw 'Windows 版要求 Windows 10 或更新版本。' }
    if ($PSVersionTable.PSVersion -lt [version]'5.1') { throw '需要 Windows PowerShell 5.1 或 PowerShell 7。' }
    Invoke-JobsWindowsGitHealth
    $sources = @{ gh = 'https://cli.github.com/'; fzf = 'https://github.com/junegunn/fzf/releases' }
    foreach ($tool in @('gh', 'fzf')) {
        if (-not (Get-Command $tool -CommandType Application -ErrorAction SilentlyContinue)) { throw ('缺少依赖 {0}。官方来源：{1}；安装并重新打开终端后再运行。' -f $tool, $sources[$tool]) }
        [void](Invoke-ReleaseProcess $tool @('--version'))
    }
    $help = (Invoke-ReleaseProcess 'fzf' @('--help')).Output
    foreach ($flag in @('--footer', '--expect', '--bind', '--print-query')) {
        if (-not $help.Contains($flag)) { throw ('fzf 缺少选项 ' + $flag + '，请更新后重新运行。') }
    }
    [void](Invoke-ReleaseProcess 'gh' @('auth', 'status', '--hostname', 'github.com'))
}
# 规范化用户粘贴或拖入的单个目录，不把路径作为代码执行。
function Resolve-ReleaseDirectory {
    param([string]$Value)
    if ($Value -match '\p{Cc}') { throw '目录不能包含控制字符。' }
    $candidate = $Value
    if ($candidate.Length -ge 2 -and (($candidate[0] -eq '"' -and $candidate[$candidate.Length - 1] -eq '"') -or ($candidate[0] -eq "'" -and $candidate[$candidate.Length - 1] -eq "'"))) { $candidate = $candidate.Substring(1, $candidate.Length - 2) }
    $item = Get-Item -LiteralPath $candidate -Force -ErrorAction Stop
    if (-not $item.PSIsContainer) { throw ('不是目录：' + $candidate) }
    return $item.FullName
}
# 定位基仓库，仅列出本仓和直属已初始化子模块。
function Find-ReleaseRepositories {
    $root = ''
    if ($script:ReleaseState.RepoOption) { $root = Resolve-ReleaseDirectory $script:ReleaseState.RepoOption }
    else {
        foreach ($candidate in @((Get-Location).ProviderPath, $PSScriptRoot)) {
            $result = Invoke-ReleaseProcess 'git' @('-C', $candidate, 'rev-parse', '--show-toplevel') -AllowFailure
            if ($result.Code -eq 0) { $root = $result.Output.TrimEnd("`r", "`n"); break }
        }
        if (-not $root) {
            $inputPath = Read-ReleaseInput '拖入目标 Git 仓库或父仓目录（空输入取消）'
            if ($inputPath -ceq '') { $script:ReleaseState.Action = 'cancel'; return }
            $root = Resolve-ReleaseDirectory $inputPath
        }
    }
    $root = (Invoke-ReleaseProcess 'git' @('-C', $root, 'rev-parse', '--show-toplevel')).Output.TrimEnd("`r", "`n")
    if ($root -match '\p{Cc}') { throw '仓库路径含控制字符。' }
    $directories = New-Object 'Collections.Generic.List[string]'
    $directories.Add((Resolve-ReleaseDirectory $root))
    $modules = Join-Path $root '.gitmodules'
    if (Test-Path -LiteralPath $modules -PathType Leaf) {
        $result = Invoke-ReleaseProcess 'git' @('config', '-z', '--file', $modules, '--get-regexp', '\.path$') -AllowFailure
        if ($result.Code -ne 0 -and $result.Code -ne 1) { throw '无法读取 .gitmodules。' }
        foreach ($record in $result.Output.Split([char]0)) {
            if (-not $record.Contains("`n")) { continue }
            $child = $record.Substring($record.IndexOf("`n") + 1)
            if (-not $child -or $child -match '\p{Cc}') { continue }
            $candidate = Join-Path $root $child
            if (-not (Test-Path -LiteralPath (Join-Path $candidate '.git'))) { continue }
            $found = Invoke-ReleaseProcess 'git' @('-C', $candidate, 'rev-parse', '--show-toplevel') -AllowFailure
            if ($found.Code -ne 0) { continue }
            $actual = Resolve-ReleaseDirectory $found.Output.TrimEnd("`r", "`n")
            $prefix = $directories[0].TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
            if ($actual.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) -and -not $directories.Contains($actual)) { $directories.Add($actual) }
        }
    }
    $script:ReleaseState.RepoDirs = $directories.ToArray()
}
# 调用 fzf 并区分返回、取消、空选及错误；Windows transform 由 cmd.exe 执行。
function Select-ReleaseFzf {
    param([string]$Key, [string[]]$Labels, [switch]$Multiple, [string]$Back = '')
    $script:ReleaseState.Action = 'empty'
    $script:ReleaseState.Picked = @()
    if ($Labels.Count -eq 0) { return }
    $hint = 'Enter 确认；Esc / Ctrl+C 取消'
    $options = @('--sync', '--layout=reverse', '--border', '--height=80%', '--delimiter=\t', '--with-nth=2..', '--print-query', ('--prompt=' + $Key + ' > '))
    if ($script:ReleaseState.Queries.ContainsKey($Key)) { $options += '--query=' + $script:ReleaseState.Queries[$Key] }
    if ($Multiple) {
        $hint = 'Enter 勾选/取消；Space 确认；Ctrl+A 全选；Ctrl+D 清空；空选不执行；Esc / Ctrl+C 取消'
        $options += @('--multi', '--bind', 'enter:toggle,ctrl-a:select-all,ctrl-d:deselect-all,esc:abort,space:transform:if %FZF_SELECT_COUNT% GTR 0 (echo accept) else (echo print^(__JOBS_EMPTY__^)+accept)')
    } else { $options += @('--bind', 'enter:accept,esc:abort') }
    if ($Back) { $hint += '；← 返回' + $Back; $options += '--expect=left,shift-left,alt-left,ctrl-left,alt-shift-left,ctrl-shift-left,ctrl-alt-left,ctrl-alt-shift-left' }
    $options += @('--header=' + $hint, '--footer=' + $hint)
    $rows = @(for ($i = 0; $i -lt $Labels.Count; $i++) { ($i + 1).ToString() + "`t" + $Labels[$i] })
    $savedOptions = [Environment]::GetEnvironmentVariable('FZF_DEFAULT_OPTS', 'Process')
    $savedOptionsFile = [Environment]::GetEnvironmentVariable('FZF_DEFAULT_OPTS_FILE', 'Process')
    $savedShell = [Environment]::GetEnvironmentVariable('SHELL', 'Process')
    $savedEncoding = $global:OutputEncoding
    $savedConsoleEncoding = [Console]::OutputEncoding
    try {
        $env:FZF_DEFAULT_OPTS = ''
        $env:FZF_DEFAULT_OPTS_FILE = ''
        $env:SHELL = $env:ComSpec
        $global:OutputEncoding = New-Object Text.UTF8Encoding($false)
        [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
        $output = @($rows | & fzf @options)
        $code = $LASTEXITCODE
    } finally {
        [Environment]::SetEnvironmentVariable('FZF_DEFAULT_OPTS', $savedOptions, 'Process')
        [Environment]::SetEnvironmentVariable('FZF_DEFAULT_OPTS_FILE', $savedOptionsFile, 'Process')
        [Environment]::SetEnvironmentVariable('SHELL', $savedShell, 'Process')
        $global:OutputEncoding = $savedEncoding
        [Console]::OutputEncoding = $savedConsoleEncoding
    }
    if ($output -ccontains '__JOBS_EMPTY__') { return }
    if ($output.Count -gt 0) { $script:ReleaseState.Queries[$Key] = $output[0] }
    $offset = 1
    if ($Back) {
        if ($output.Count -gt 1 -and $output[1] -cmatch '^(?:left|shift-left|alt-left|ctrl-left|alt-shift-left|ctrl-shift-left|ctrl-alt-left|ctrl-alt-shift-left)$' -and ($code -eq 0 -or $code -eq 1)) {
            if (-not [Console]::IsInputRedirected) { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } }
            $script:ReleaseState.Action = 'back'; return
        }
        $offset++
    }
    if ($code -eq 130) { $script:ReleaseState.Action = 'cancel'; return }
    if ($code -eq 1) { return }
    if ($code -ne 0) { throw ('fzf 失败，退出码 ' + $code) }
    $picked = @()
    for ($i = $offset; $i -lt $output.Count; $i++) {
        if ($output[$i] -notmatch '^(\d+)\t') { throw '选择结果编号无效。' }
        $index = [int]$Matches[1] - 1
        if ($index -lt 0 -or $index -ge $Labels.Count -or $output[$i] -cne $rows[$index]) { throw '选择结果不在原始候选清单中。' }
        if ($picked -notcontains $index) { $picked += $index }
    }
    if ($picked.Count -gt 0) { $script:ReleaseState.Picked = $picked; $script:ReleaseState.Action = 'selected' }
}
# 只解析明确的 github.com 远端，不展示含凭据 URL。
function ConvertFrom-GitHubRemote {
    param([string]$Url)
    if ($Url -cmatch '^(?:https://github\.com/|git@github\.com:|ssh://git@github\.com/)([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+?)(?:\.git)?/?$') { return $Matches[1] }
    return ''
}
# 选择仓库并清除依赖旧仓库的下层状态。
function Select-ReleaseRepository {
    Select-ReleaseFzf '仓库' $script:ReleaseState.RepoDirs
    if ($script:ReleaseState.Action -cne 'selected') { return }
    $chosen = $script:ReleaseState.RepoDirs[$script:ReleaseState.Picked[0]]
    if ($chosen -cne $script:ReleaseState.RepoDir) {
        $script:ReleaseState.Repository = ''; $script:ReleaseState.Branch = ''; $script:ReleaseState.Tag = ''; $script:ReleaseState.SourceDir = ''; $script:ReleaseState.Queries = @{}
    }
    $script:ReleaseState.RepoDir = $chosen
}
# 选择 GitHub 远端并确认当前账户具有写权限。
function Select-ReleaseRemote {
    $remotes = (Invoke-ReleaseProcess 'git' @('-C', $script:ReleaseState.RepoDir, 'remote')).Output -split '\r?\n'
    $repositories = @(); $labels = @()
    foreach ($remote in $remotes) {
        if (-not $remote -or $remote -match '\p{Cc}') { continue }
        $url = (Invoke-ReleaseProcess 'git' @('-C', $script:ReleaseState.RepoDir, 'remote', 'get-url', $remote)).Output.TrimEnd("`r", "`n")
        $repository = ConvertFrom-GitHubRemote $url
        if ($repository) { $repositories += $repository; $labels += $remote + ' → ' + $repository }
    }
    if ($repositories.Count -eq 0) { throw '所选仓库没有支持的 github.com 远端。' }
    Select-ReleaseFzf '远端' $labels -Back '仓库'
    if ($script:ReleaseState.Action -cne 'selected') { return }
    $chosen = $repositories[$script:ReleaseState.Picked[0]]
    if ($chosen -cne $script:ReleaseState.Repository) { $script:ReleaseState.Branch = ''; $script:ReleaseState.Tag = ''; $script:ReleaseState.SourceDir = ''; $script:ReleaseState.Queries.Remove('分支'); $script:ReleaseState.Queries.Remove('版本'); $script:ReleaseState.Queries.Remove('附件') }
    $script:ReleaseState.Repository = $chosen
    $repositoryInfo = Get-ReleaseApi ('repos/' + $chosen)
    Save-ReleaseJson $repositoryInfo (Join-Path $script:ReleaseState.WorkDir 'repository.json')
    if ($repositoryInfo.permissions.push -ne $true) { throw '当前 gh 账户缺少目标仓库写权限。' }
    $script:ReleaseState.Branch = $script:ReleaseState.BranchArgument
    $script:ReleaseState.Tag = $script:ReleaseState.TagArgument
}
# 选择远端分支，变更后清理版本和来源状态。
function Select-ReleaseBranch {
    $branches = Get-ReleaseApiArray ('repos/' + $script:ReleaseState.Repository + '/branches?per_page=100')
    $names = @($branches | ForEach-Object { [string]$_.name })
    foreach ($name in $names) { if (-not $name -or $name -match '\p{Cc}') { throw '远端分支名无法安全展示。' } }
    Select-ReleaseFzf '分支' $names -Back '远端'
    if ($script:ReleaseState.Action -cne 'selected') { return }
    $chosen = $names[$script:ReleaseState.Picked[0]]
    if ($chosen -cne $script:ReleaseState.Branch) { $script:ReleaseState.Tag = ''; $script:ReleaseState.SourceDir = ''; $script:ReleaseState.Queries.Remove('版本'); $script:ReleaseState.Queries.Remove('附件') }
    $script:ReleaseState.Branch = $chosen
}
# 选择已发布版本；不可变状态在后续预检中明确拒绝。
function Select-ReleaseVersion {
    $releases = Get-ReleaseApiArray ('repos/' + $script:ReleaseState.Repository + '/releases?per_page=100')
    $names = @($releases | Where-Object { $_.draft -eq $false } | ForEach-Object { [string]$_.tag_name })
    foreach ($name in $names) { if (-not $name -or $name -match '\p{Cc}') { throw 'Release Tag 无法安全展示。' } }
    Select-ReleaseFzf '版本' $names -Back '分支'
    if ($script:ReleaseState.Action -cne 'selected') { return }
    $chosen = $names[$script:ReleaseState.Picked[0]]
    if ($chosen -cne $script:ReleaseState.Tag) { $script:ReleaseState.SourceDir = ''; $script:ReleaseState.Queries.Remove('附件') }
    $script:ReleaseState.Tag = $chosen
}
# 精确解析 Tag 引用及附注标签到提交 SHA，避免同名分支混淆。
function Resolve-ReleaseTagCommit {
    $object = Get-ReleaseApi ('repos/' + $script:ReleaseState.Repository + '/git/ref/tags/' + [Uri]::EscapeDataString($script:ReleaseState.Tag))
    for ($depth = 0; $depth -le 10; $depth++) {
        $sha = [string]$object.object.sha
        if ($sha -cnotmatch '^[a-fA-F0-9]{40,64}$') { throw 'Tag 对象 SHA 无效。' }
        if ($object.object.type -ceq 'commit') { return $sha }
        if ($object.object.type -cne 'tag') { throw 'Tag 没有指向提交。' }
        $object = Get-ReleaseApi ('repos/' + $script:ReleaseState.Repository + '/git/tags/' + $sha)
    }
    throw '附注 Tag 嵌套超过 10 层。'
}
# 按提交 SHA 校验 Tag 属于指定远端分支历史。
function Test-ReleaseBranchAndTag {
    $branch = Get-ReleaseApi ('repos/' + $script:ReleaseState.Repository + '/branches/' + [Uri]::EscapeDataString($script:ReleaseState.Branch))
    $sha = [string]$branch.commit.sha
    if ($sha -cnotmatch '^[a-fA-F0-9]{40,64}$') { throw '分支提交 SHA 无效。' }
    $script:ReleaseState.BranchSha = $sha
    $script:ReleaseState.TagSha = Resolve-ReleaseTagCommit
    $comparison = Get-ReleaseApi ('repos/' + $script:ReleaseState.Repository + '/compare/' + $script:ReleaseState.TagSha + '...' + $sha)
    if (@('ahead', 'identical') -cnotcontains $comparison.status -or $comparison.base_commit.sha -cne $script:ReleaseState.TagSha) { throw 'Tag 提交不属于指定远端分支历史。' }
    Write-ReleaseLog ('➤ 校验｜{0}｜分支 {1}｜Tag {2}｜提交 {3}' -f $script:ReleaseState.Repository, $script:ReleaseState.Branch, $script:ReleaseState.Tag, $script:ReleaseState.TagSha)
}
# 读取并保存完整快照，拒绝草稿、不可变版本、重名及未完成附件。
function Get-ReleaseSnapshot {
    param([string]$Prefix)
    $release = Get-ReleaseApi ('repos/' + $script:ReleaseState.Repository + '/releases/tags/' + [Uri]::EscapeDataString($script:ReleaseState.Tag))
    if ($release.tag_name -cne $script:ReleaseState.Tag -or $release.draft -ne $false -or $release.immutable -ne $false -or [string]$release.id -notmatch '^\d+$') { throw 'Release 不存在、未发布、不可变或响应无效。' }
    $assets = Get-ReleaseApiArray ('repos/' + $script:ReleaseState.Repository + '/releases/' + $release.id + '/assets?per_page=100')
    $seen = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    foreach ($asset in $assets) {
        if ([string]$asset.id -notmatch '^\d+$' -or $asset.name -isnot [string] -or [string]$asset.size -notmatch '^\d+$' -or $asset.state -cne 'uploaded' -or -not $seen.Add($asset.name)) { throw '附件清单无效、重名或存在未完成上传。' }
    }
    Save-ReleaseJson $release ($Prefix + '.release.json')
    Save-ReleaseJson @($assets) ($Prefix + '.assets.json')
    return [pscustomobject]@{ Release = $release; Assets = @($assets) }
}
# 限定可映射到单个 Windows 文件的名称，并排除 gh 标签分隔符。
function Test-ReleaseFilename {
    param([string]$Name)
    if (-not $Name -or $Name -ceq '.' -or $Name -ceq '..' -or $Name -match '[\p{Cc}<>:"/\\|?*#]' -or $Name.EndsWith('.') -or $Name.EndsWith(' ') -or $Name -match '^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') { return $false }
    return $true
}
# 检验候选是精确大小写同名的非空普通文件，排除链接与重解析点。
function Get-ReleaseSourceFile {
    param([string]$Directory, [string]$Name)
    if (-not (Test-ReleaseFilename $Name)) { return $null }
    foreach ($item in (Get-ChildItem -LiteralPath $Directory -Force -ErrorAction Stop)) {
        if ([StringComparer]::Ordinal.Equals($item.Name, $Name) -and -not $item.PSIsContainer -and $item.Length -gt 0 -and -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $item }
    }
    return $null
}
# 读取可返回的目录配置，方向键和取消保留独立动作。
function Read-ReleaseSourceDirectory {
    param([string]$Parent)
    Write-JobsEnterChoiceText ("拖入新附件目录；回车使用默认目录；← 或 :back 返回${Parent}：") -NoNewline -Question
    $answer = New-Object Text.StringBuilder
    while ($true) {
        $key = [Console]::ReadKey($true)
        switch ($key.Key) {
            'LeftArrow' {
                while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) }
                [Console]::WriteLine()
                return @{ Action = 'back'; Value = '' }
            }
            'Escape' {
                [Console]::WriteLine()
                return @{ Action = 'cancel'; Value = '' }
            }
            'Enter' {
                [Console]::WriteLine()
                if ($answer.ToString() -ceq ':back') { return @{ Action = 'back'; Value = '' } }
                return @{ Action = 'selected'; Value = $answer.ToString() }
            }
            'Backspace' {
                if ($answer.Length -gt 0) {
                    $length = 1
                    if ($answer.Length -ge 2 -and [char]::IsSurrogatePair($answer[$answer.Length - 2], $answer[$answer.Length - 1])) {
                        $length = 2
                    }
                    [void]$answer.Remove($answer.Length - $length, $length)
                    [Console]::Write("`b `b")
                }
            }
            default {
                if (($key.Modifiers -band [ConsoleModifiers]::Control) -and $key.Key -in @('D', 'Z')) {
                    [Console]::WriteLine()
                    return @{ Action = 'cancel'; Value = '' }
                }
                if (-not [char]::IsControl($key.KeyChar)) {
                    [void]$answer.Append($key.KeyChar)
                    [Console]::Write($key.KeyChar)
                }
            }
        }
    }
}
# 目录和附件各占一页；从附件页返回后可重新指定来源。
function Select-ReleaseFiles {
    Test-ReleaseBranchAndTag
    $script:ReleaseState.Plan = Get-ReleaseSnapshot (Join-Path $script:ReleaseState.WorkDir 'plan')
    $default = Join-Path $script:ReleaseState.RepoDir ('Releases/' + $script:ReleaseState.Tag)
    if (-not (Test-Path -LiteralPath $default -PathType Container)) { $default = $script:ReleaseState.RepoDir }
    if ($script:ReleaseState.SourceOption) { $default = $script:ReleaseState.SourceOption }
    $parent = $script:ReleaseState.Steps[$script:ReleaseState.Steps.Count - 2]
    while ($true) {
        if ($script:ReleaseState.SourceDir) { $default = $script:ReleaseState.SourceDir }
        Write-ReleaseLog ('➤ 新附件默认目录：' + $default)
        $inputPath = Read-ReleaseSourceDirectory $parent
        if ($inputPath.Action -cne 'selected') { $script:ReleaseState.Action = $inputPath.Action; return }
        $path = $inputPath.Value
        if ($path -ceq '') { $path = $default }
        $sourceDirectory = Resolve-ReleaseDirectory $path
        if ($sourceDirectory -cne $script:ReleaseState.SourceDir) { $script:ReleaseState.Queries.Remove('附件') }
        $script:ReleaseState.SourceDir = $sourceDirectory
        $names = @(); $labels = @()
        foreach ($asset in $script:ReleaseState.Plan.Assets) {
            $item = Get-ReleaseSourceFile $script:ReleaseState.SourceDir $asset.name
            if ($item) { $names += $asset.name; $labels += '{0}｜{1} 字节' -f $asset.name, $item.Length }
        }
        if ($names.Count -eq 0) { Write-ReleaseLog '⚠ 该目录没有可替换的同名非空普通文件。' }
        Select-ReleaseFzf '附件' $labels -Multiple -Back '新附件目录'
        if ($script:ReleaseState.Action -ceq 'back') { continue }
        if ($script:ReleaseState.Action -ceq 'selected') { $script:ReleaseState.Selected = @($script:ReleaseState.Picked | ForEach-Object { $names[$_] }) }
        return
    }
}
# 循环导航至真实上一层，未完成计划时不备份、不上传。
function Read-ReleasePlan {
    if ($script:ReleaseState.Action -ceq 'cancel') { return $false }
    $steps = @('仓库', '远端')
    if (-not $script:ReleaseState.BranchArgument) { $steps += @('分支', '版本') }
    $steps += '附件'
    $script:ReleaseState.Steps = $steps
    $index = 0
    while ($index -lt $steps.Count) {
        switch ($steps[$index]) {
            '仓库' { Select-ReleaseRepository }
            '远端' { Select-ReleaseRemote }
            '分支' { Select-ReleaseBranch }
            '版本' { Select-ReleaseVersion }
            '附件' { Select-ReleaseFiles }
        }
        switch ($script:ReleaseState.Action) {
            'selected' { $index++ }
            'back' { if ($index -gt 0) { $index-- } }
            'cancel' { Write-ReleaseLog 'ℹ 已取消；远端未修改。'; return $false }
            'empty' { Write-ReleaseLog 'ℹ 空选或没有匹配项；远端未修改。'; return $false }
            default { throw '选择器返回未知状态。' }
        }
    }
    return $true
}
# 计算文件 SHA-256，统一使用小写十六进制。
function Get-ReleaseSha256 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
}
# 保存上传副本和原始资产记录，确认后不再依赖源目录内容。
function Save-ReleasePlan {
    foreach ($directory in @('staged', 'backup', 'verified')) { [void][IO.Directory]::CreateDirectory((Join-Path $script:ReleaseState.WorkDir $directory)) }
    $selection = @()
    foreach ($name in $script:ReleaseState.Selected) {
        $item = Get-ReleaseSourceFile $script:ReleaseState.SourceDir $name
        if (-not $item) { throw ('源文件状态变化：' + $name) }
        $staged = Join-Path (Join-Path $script:ReleaseState.WorkDir 'staged') $name
        [IO.File]::Copy($item.FullName, $staged, $false)
        $old = @($script:ReleaseState.Plan.Assets | Where-Object { $_.name -ceq $name })
        if ($old.Count -ne 1) { throw ('远端不存在唯一同名附件：' + $name) }
        $selection += [pscustomobject]@{ name = $name; old = $old[0]; source = $item.FullName; new_sha256 = Get-ReleaseSha256 $staged; new_size = (Get-Item -LiteralPath $staged).Length }
    }
    $script:ReleaseState.Selection = $selection
    $script:ReleaseState.ExpectedAssets = @($script:ReleaseState.Plan.Assets)
    Save-ReleaseJson @($selection) (Join-Path $script:ReleaseState.WorkDir 'selection.json')
    Save-ReleaseJson @($script:ReleaseState.ExpectedAssets) (Join-Path $script:ReleaseState.WorkDir 'expected-live.assets.json')
    Write-ReleaseLog ('➤ 替换目标｜GitHub｜https://github.com/' + $script:ReleaseState.Repository + '/releases/tag/' + $script:ReleaseState.Tag)
    Write-ReleaseLog ('➤ 本地来源｜' + $script:ReleaseState.SourceDir)
    foreach ($entry in $selection) { Write-ReleaseLog ('  {0}｜旧 {1} 字节 → 新 {2} 字节｜SHA256 {3}' -f $entry.name, $entry.old.size, $entry.new_size, $entry.new_sha256) }
}
# 按资产 ID 下载到二进制文件，不使用 PowerShell 文本重定向。
function Receive-ReleaseAsset {
    param([object]$Asset, [string]$Destination)
    $endpoint = 'repos/' + $script:ReleaseState.Repository + '/releases/assets/' + $Asset.id
    Write-ReleaseLog ('➤ 下载来源｜GitHub｜https://api.github.com/' + $endpoint)
    Write-ReleaseLog ('➤ 下载位置｜' + $Destination)
    [void](Invoke-ReleaseProcess 'gh' @('api', '--hostname', 'github.com', '--method', 'GET', '--header', 'Accept: application/octet-stream', $endpoint) -OutputFile $Destination)
    if ((Get-Item -LiteralPath $Destination).Length -ne $Asset.size) { throw ('下载大小不一致：' + $Destination) }
    if ($Asset.digest -and [string]$Asset.digest -cne ('sha256:' + (Get-ReleaseSha256 $Destination))) { throw ('下载摘要不一致或摘要格式不支持：' + $Destination) }
}
# 引用 PowerShell 字面参数供手动恢复时审查执行。
function ConvertTo-ReleaseLiteral {
    param([string]$Value)
    return "'" + $Value.Replace("'", "''") + "'"
}
# 备份并校验所有旧附件，生成需要人工审查的恢复命令。
function Backup-ReleaseAssets {
    $restore = @('手动恢复前先核对远端当前内容，避免覆盖其他人的后续更新。', '以下命令删除同名附件后上传备份，不能恢复原 ID 和下载计数；不是原子操作。', ('目标：https://github.com/' + $script:ReleaseState.Repository + '/releases/tag/' + $script:ReleaseState.Tag), ('Set-Location -LiteralPath ' + (ConvertTo-ReleaseLiteral $script:ReleaseState.WorkDir)), '')
    $restorePath = Join-Path $script:ReleaseState.WorkDir 'RESTORE.txt'
    [IO.File]::WriteAllLines($restorePath, $restore, $script:ReleaseState.Utf8)
    foreach ($entry in $script:ReleaseState.Selection) {
        $destination = Join-Path (Join-Path $script:ReleaseState.WorkDir 'backup') $entry.name
        Receive-ReleaseAsset $entry.old $destination
        $digest = Get-ReleaseSha256 $destination
        [IO.File]::AppendAllText((Join-Path $script:ReleaseState.WorkDir 'backup.sha256'), ($digest + '  ' + $entry.name + [Environment]::NewLine), $script:ReleaseState.Utf8)
        $label = [string]$entry.old.label
        if ($label -match '\p{Cc}') { throw '旧附件标签含控制字符，无法安全生成恢复命令。' }
        $spec = './backup/' + $entry.name
        if ($label) { $spec += '#' + $label }
        $command = 'gh release upload --repo ' + (ConvertTo-ReleaseLiteral $script:ReleaseState.Repository) + ' --clobber -- ' + (ConvertTo-ReleaseLiteral $script:ReleaseState.Tag) + ' ' + (ConvertTo-ReleaseLiteral $spec)
        [IO.File]::AppendAllText($restorePath, $command + [Environment]::NewLine, $script:ReleaseState.Utf8)
        Write-ReleaseLog ('✔ 已备份并校验：' + $entry.name)
    }
}
# 构造不含上传时间戳的 Release 固定字段。
function Get-ReleaseCanonicalMetadata {
    param([object]$Release)
    $value = [ordered]@{}
    foreach ($field in @('id', 'tag_name', 'target_commitish', 'name', 'body', 'draft', 'prerelease', 'immutable', 'published_at')) { $value[$field] = $Release.$field }
    return ConvertTo-Json -InputObject $value -Depth 10 -Compress
}
# 对附件按名称做序数排序并保留并发保护字段，忽略下载计数。
function Get-ReleaseCanonicalAssets {
    param([object[]]$Assets)
    $map = New-Object 'Collections.Generic.SortedDictionary[string,object]' ([StringComparer]::Ordinal)
    foreach ($asset in $Assets) {
        $value = [ordered]@{}
        foreach ($field in @('id', 'name', 'size', 'digest', 'state', 'label', 'content_type')) { $value[$field] = $asset.$field }
        $map.Add($asset.name, $value)
    }
    return ConvertTo-Json -InputObject @($map.Values) -Depth 10 -Compress
}
# 比较完整快照和 Tag 提交，避免覆盖并发变更。
function Test-ReleaseSnapshotUnchanged {
    param([object[]]$ExpectedAssets, [string]$Prefix)
    $current = Get-ReleaseSnapshot (Join-Path $script:ReleaseState.WorkDir $Prefix)
    if ((Get-ReleaseCanonicalMetadata $current.Release) -cne (Get-ReleaseCanonicalMetadata $script:ReleaseState.Plan.Release)) { throw 'Release 元信息发生变化，已停止。' }
    if ((Get-ReleaseCanonicalAssets $current.Assets) -cne (Get-ReleaseCanonicalAssets $ExpectedAssets)) { throw '附件快照发生并发变化，已停止后续覆盖。' }
    if ((Resolve-ReleaseTagCommit) -cne $script:ReleaseState.TagSha) { throw 'Tag 提交在执行期间发生变化。' }
}
# 在最终精确 YES 后再复检远端；其它输入安全取消。
function Confirm-ReleaseReplacement {
    Write-ReleaseLog ('⚠ 即将覆盖 {0} / {1} 的 {2} 个同名附件。' -f $script:ReleaseState.Repository, $script:ReleaseState.Tag, $script:ReleaseState.Selection.Count)
    Write-ReleaseLog '⚠ 按已备份 ID 删除旧附件再上传；失败可能只完成一部分，不自动回滚或重试。'
    Write-ReleaseLog ('➤ 备份与恢复说明：' + $script:ReleaseState.WorkDir)
    $answer = Read-ReleaseInput '输入全大写 YES（区分大小写） 后回车执行；其它输入取消'
    if ($answer -cne 'YES') { Write-ReleaseLog 'ℹ 已取消覆盖；远端未修改，备份保留。'; return $false }
    Test-ReleaseSnapshotUnchanged $script:ReleaseState.Plan.Assets 'confirmed'
    return $true
}
# 用固定大小缓冲区逐字节比较，适用于大附件。
function Test-ReleaseBinaryEqual {
    param([string]$Left, [string]$Right)
    $first = [IO.File]::OpenRead($Left)
    $second = [IO.File]::OpenRead($Right)
    try {
        if ($first.Length -ne $second.Length) { return $false }
        $a = New-Object byte[] 65536
        $b = New-Object byte[] 65536
        while (($count = $first.Read($a, 0, $a.Length)) -gt 0) {
            $offset = 0
            while ($offset -lt $count) { $read = $second.Read($b, $offset, $count - $offset); if ($read -eq 0) { return $false }; $offset += $read }
            if (-not [Linq.Enumerable]::SequenceEqual([byte[]]$a, [byte[]]$b)) { return $false }
        }
        return $true
    } finally { $first.Dispose(); $second.Dispose() }
}
# 逐个精确删除已批准 ID、上传并按新 ID 下载核验，失败不盲目重放。
function Replace-ReleaseAssets {
    foreach ($entry in $script:ReleaseState.Selection) {
        Test-ReleaseSnapshotUnchanged $script:ReleaseState.ExpectedAssets ('live-' + $script:ReleaseState.Completed)
        $staged = Join-Path (Join-Path $script:ReleaseState.WorkDir 'staged') $entry.name
        if ((Get-ReleaseSha256 $staged) -cne $entry.new_sha256) { throw ('暂存文件已变化：' + $entry.name) }
        $label = [string]$entry.old.label
        $spec = './' + $entry.name
        if ($label) { $spec += '#' + $label }
        Write-ReleaseLog ('➤ 上传来源｜' + $staged)
        Write-ReleaseLog ('➤ 上传目标｜https://github.com/' + $script:ReleaseState.Repository + '/releases/tag/' + $script:ReleaseState.Tag)
        $script:ReleaseState.UploadStarted = $true
        [void](Invoke-ReleaseProcess 'gh' @('api', '--hostname', 'github.com', '--method', 'DELETE', ('repos/' + $script:ReleaseState.Repository + '/releases/assets/' + $entry.old.id)))
        [void](Invoke-ReleaseProcess 'gh' @('release', 'upload', '--repo', $script:ReleaseState.Repository, '--', $script:ReleaseState.Tag, $spec) -WorkingDirectory (Join-Path $script:ReleaseState.WorkDir 'staged'))
        $snapshot = Get-ReleaseSnapshot (Join-Path $script:ReleaseState.WorkDir ('after-' + ($script:ReleaseState.Completed + 1)))
        $found = @($snapshot.Assets | Where-Object { $_.name -ceq $entry.name })
        if ($found.Count -ne 1 -or $found[0].id -eq $entry.old.id) { throw ('上传后未找到唯一的新同名附件：' + $entry.name) }
        $newAsset = $found[0]
        $downloaded = Join-Path (Join-Path $script:ReleaseState.WorkDir 'verified') $entry.name
        Receive-ReleaseAsset $newAsset $downloaded
        if (-not (Test-ReleaseBinaryEqual $staged $downloaded) -or (Get-ReleaseSha256 $downloaded) -cne $entry.new_sha256) { throw ('上传后内容核验失败：' + $entry.name) }
        if ([string]$newAsset.label -cne $label) { throw ('附件显示标签未保留：' + $entry.name) }
        $script:ReleaseState.ExpectedAssets = @($script:ReleaseState.ExpectedAssets | ForEach-Object { if ($_.name -ceq $entry.name) { $newAsset } else { $_ } })
        Save-ReleaseJson @($script:ReleaseState.ExpectedAssets) (Join-Path $script:ReleaseState.WorkDir 'expected-live.assets.json')
        $script:ReleaseState.Completed++
        [IO.File]::AppendAllText((Join-Path $script:ReleaseState.WorkDir 'completed.txt'), ("{0}`t{1}`t{2}" -f $entry.name, $newAsset.id, $entry.new_sha256) + [Environment]::NewLine, $script:ReleaseState.Utf8)
        Write-ReleaseLog ('✔ 已替换并下载校验：' + $entry.name + '｜SHA256 ' + $entry.new_sha256)
    }
}
# 最终核对包含已替换附件在内的完整状态及固定 Tag 提交。
function Complete-ReleaseVerification {
    Test-ReleaseSnapshotUnchanged $script:ReleaseState.ExpectedAssets 'final'
    Write-ReleaseLog ('✔ 完成：{0}/{1} 个附件已替换并下载核验；其它附件、Release 元信息及 Tag 提交保持不变。' -f $script:ReleaseState.Completed, $script:ReleaseState.Selection.Count)
    Write-ReleaseLog ('➤ 查看：https://github.com/' + $script:ReleaseState.Repository + '/releases/tag/' + $script:ReleaseState.Tag)
    Write-ReleaseLog ('➤ 日志、备份及 RESTORE.txt：' + $script:ReleaseState.WorkDir)
    Write-ReleaseLog 'ℹ 临时目录可能被系统清理，需要长期保存时请自行复制本轮完整材料。'
}
# 编排交互、环境检查、计划备份、精确确认和替换验证，并恢复进程环境。
function Main {
    param([string[]]$Arguments)
    $savedPreference = $ErrorActionPreference
    $savedEnvironment = @{}
    foreach ($name in @('GH_HOST', 'GH_PAGER', 'GH_PROMPT_DISABLED')) { $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
    try {
        $ErrorActionPreference = 'Stop'
        if (-not (Show-ReleaseIntro $Arguments)) { return 0 }
        Initialize-ReleaseRuntime
        Read-ReleaseArguments $Arguments
        Test-ReleaseEnvironment
        Find-ReleaseRepositories
        if (-not (Read-ReleasePlan)) { return 0 }
        Save-ReleasePlan
        Backup-ReleaseAssets
        Test-ReleaseSnapshotUnchanged $script:ReleaseState.Plan.Assets 'before-upload'
        if (-not (Confirm-ReleaseReplacement)) { return 0 }
        Replace-ReleaseAssets
        Complete-ReleaseVerification
        return 0
    } catch {
        Write-ReleaseLog ('✖ ' + $_.Exception.Message)
        if ($script:ReleaseState) {
            if ($script:ReleaseState.UploadStarted) { Write-ReleaseLog ('⚠ 已校验 {0}/{1} 个附件；失败附件可能已经删除或上传，请先核对远端再审查 RESTORE.txt。' -f $script:ReleaseState.Completed, $script:ReleaseState.Selection.Count) }
            Write-ReleaseLog ('➤ 本次材料保留：' + $script:ReleaseState.WorkDir)
        }
        return 1
    } finally {
        foreach ($name in $savedEnvironment.Keys) { [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name], 'Process') }
        $ErrorActionPreference = $savedPreference
    }
}

exit (Main -Arguments @($args))

# END JOBS_TERMINAL_STYLE_ORIGINAL_BODY
} finally {
    Stop-JobsTerminalStyle $__jobsTerminalStyleState
}
