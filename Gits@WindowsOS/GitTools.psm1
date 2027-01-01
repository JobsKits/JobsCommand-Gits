# GitTools.psm1 | JobsCommand@Gits
# Created by Jobs on 2026年10月23日，星期五.
# 共享原生 Windows Git 实现；不在导入时执行业务。

# Jobs enter-choice emphasis is display-only; input and business decisions stay with callers.
# 将选择器诊断交给当前业务日志，先剥离控制码并脱敏展示地址。
function Write-JobsFzfStatus {
    [CmdletBinding()]
    param([string]$Text)
    $plain = $Text -replace '\x1b\][^\x07]*(?:\x07|\x1b\\)', '' -replace '\x1b\[[0-?]*[ -/]*[@-~]', ''
    $plain = $plain -replace '(?i)([a-z][a-z0-9+.-]*://)[^\s/@]+@', '$1***@' -replace '(?i)(https?://[^\s?#]+)[?#][^\s]*', '$1?[已省略]'
    foreach ($name in @('Write-JobsHarmonyMessage', 'Write-JobsPackagerMessage', 'Write-JobsLog', 'Write-JobsUrlText')) {
        $writer = Get-Command $name -CommandType Function -ErrorAction SilentlyContinue
        if ($writer) { & $writer $plain; return }
    }
    Write-Host $plain
}
# 复用现有 Windows argv 引号规则，不通过命令字符串求值。
function ConvertTo-JobsFzfArgument {
    param([AllowNull()][AllowEmptyString()][string]$Value)
    if ($null -eq $Value) { $Value = '' }
    if ($Value.IndexOf([char]0) -ge 0) { throw '参数不能包含空字符。' }
    $quoted = New-Object Text.StringBuilder
    [void]$quoted.Append('"')
    $slashes = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq [char]92) { $slashes++; continue }
        if ($character -eq [char]34) {
            [void]$quoted.Append([char]92, (2 * $slashes + 1))
            [void]$quoted.Append([char]34)
        } else {
            if ($slashes -gt 0) { [void]$quoted.Append([char]92, $slashes) }
            [void]$quoted.Append($character)
        }
        $slashes = 0
    }
    if ($slashes -gt 0) { [void]$quoted.Append([char]92, (2 * $slashes)) }
    [void]$quoted.Append('"')
    return $quoted.ToString()
}
# 仅清理本次启动的 fzf；探针有单次上限，交互沿原终端运行，不改父进程环境。
function Invoke-JobsFzfProcess {
    param([string]$Executable, [string[]]$NativeArguments, [string[]]$InputLines = @(), [switch]$Probe)
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = $Executable
    $start.Arguments = (@($NativeArguments | ForEach-Object { ConvertTo-JobsFzfArgument $_ }) -join ' ')
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $false
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = [bool]$Probe
    $start.StandardOutputEncoding = New-Object Text.UTF8Encoding($false)
    if ($Probe) { $start.StandardErrorEncoding = New-Object Text.UTF8Encoding($false) }
    foreach ($key in @('FZF_DEFAULT_OPTS', 'FZF_DEFAULT_OPTS_FILE', 'FZF_DEFAULT_COMMAND')) { [void]$start.EnvironmentVariables.Remove($key) }
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $start
    try {
        [void]$process.Start()
        $outputTask = $process.StandardOutput.ReadToEndAsync()
        $errorTask = if ($Probe) { $process.StandardError.ReadToEndAsync() } else { $null }
        $inputWriter = New-Object IO.StreamWriter($process.StandardInput.BaseStream, (New-Object Text.UTF8Encoding($false)))
        $inputWriter.NewLine = "`n"
        try { foreach ($line in $InputLines) { $inputWriter.WriteLine($line) } } finally { $inputWriter.Dispose() }
        if ($Probe) {
            if (-not $process.WaitForExit(10000)) {
                $process.Kill(); $process.WaitForExit()
                return [pscustomobject]@{ Code = 124; Lines = @(); Error = 'fzf 健康探针超时（10 秒）。' }
            }
        } else { $process.WaitForExit() }
        $output = $outputTask.GetAwaiter().GetResult()
        $errorText = if ($errorTask) { $errorTask.GetAwaiter().GetResult() } else { '' }
        $lines = @()
        if ($output.Length -gt 0) { $lines = @($output.Replace("`r`n", "`n").TrimEnd([char]10) -split "`n") }
        return [pscustomobject]@{ Code = $process.ExitCode; Lines = $lines; Error = $errorText }
    } finally {
        try { if ($process.Id -gt 0 -and -not $process.HasExited) { $process.Kill(); $process.WaitForExit() } } catch { }
        $process.Dispose()
    }
}
# 检验真实路径、版本及实际单选/复选面板选项；不打开界面或获取依赖。
function Test-JobsFzfPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path) -or -not [IO.File]::Exists($Path)) { return $false }
    try {
        $version = Invoke-JobsFzfProcess $Path @('--version') -Probe
        if ($version.Code -ne 0) { return $false }
        $marker = '__JOBS_FZF_HEALTH__'
        $probe = Invoke-JobsFzfProcess $Path @('--filter', $marker, '--no-multi', '--sync', '--layout=reverse', '--height=60%', '--border', '--delimiter', "`t", '--with-nth=2..', '--print-query', '--expect=left,shift-left,alt-left,ctrl-left,alt-shift-left,ctrl-shift-left,ctrl-alt-left,ctrl-alt-shift-left,space,enter', '--bind=up:up,down:down,tab:down,shift-tab:up,start:pos(1)') @("P`t$marker") -Probe
        return ($probe.Code -eq 0 -and $probe.Lines.Count -gt 0 -and $probe.Lines[-1] -ceq "P`t$marker")
    } catch [Management.Automation.PipelineStoppedException] { throw } catch { return $false }
}
# 发现当前和常见用户级安装位置，不因别名或损坏路径误判已经就绪。
function Find-JobsFzf {
    $candidates = New-Object 'Collections.Generic.List[string]'
    foreach ($name in @('fzf.exe', 'fzf')) {
        $command = Get-Command $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($command) { $candidates.Add($command.Source) }
    }
    if ($env:LOCALAPPDATA) {
        $candidates.Add((Join-Path $env:LOCALAPPDATA 'Microsoft/WinGet/Links/fzf.exe'))
        $packages = Join-Path $env:LOCALAPPDATA 'Microsoft/WinGet/Packages'
        if ([IO.Directory]::Exists($packages)) {
            foreach ($directory in @(Get-ChildItem -LiteralPath $packages -Directory -Filter 'junegunn.fzf*' -ErrorAction SilentlyContinue)) {
                foreach ($file in @(Get-ChildItem -LiteralPath $directory.FullName -File -Recurse -Filter 'fzf.exe' -ErrorAction SilentlyContinue)) { $candidates.Add($file.FullName) }
            }
        }
    }
    if ($env:USERPROFILE) { $candidates.Add((Join-Path $env:USERPROFILE 'scoop/shims/fzf.exe')) }
    if ($env:ChocolateyInstall) { $candidates.Add((Join-Path $env:ChocolateyInstall 'bin/fzf.exe')) }
    foreach ($candidate in @($candidates | Select-Object -Unique)) { if (Test-JobsFzfPath $candidate) { return $candidate } }
    return $null
}
# 只刷新本次进程的工具搜索路径，不改写用户或系统 PATH。
function Update-JobsProcessPath {
    param([string]$ExecutableDirectory)
    $parts = New-Object 'Collections.Generic.List[string]'
    $separator = [IO.Path]::PathSeparator
    # 刷新其它依赖时保留已复检的 Git 路径优先级。
    foreach ($value in @($ExecutableDirectory, $env:Path, [Environment]::GetEnvironmentVariable('Path', 'User'), [Environment]::GetEnvironmentVariable('Path', 'Machine'))) {
        foreach ($part in @(([string]$value) -split [regex]::Escape([string]$separator))) {
            if (-not [string]::IsNullOrWhiteSpace($part) -and -not $parts.Contains($part)) { $parts.Add($part) }
        }
    }
    $env:Path = $parts -join [string]$separator
}
# 查找当前用户已就绪的原生包管理器；只读调用不注册或安装组件。
function Find-JobsWinget {
    $command = Get-Command 'winget.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    $candidates = @()
    if ($command) { $candidates += $command.Source }
    if ($env:LOCALAPPDATA) { $candidates += Join-Path $env:LOCALAPPDATA 'Microsoft/WindowsApps/winget.exe' }
    foreach ($candidate in @($candidates | Select-Object -Unique)) {
        if (-not [IO.File]::Exists($candidate)) { continue }
        try { $probe = Invoke-JobsFzfProcess $candidate @('--version') -Probe; if ($probe.Code -eq 0) { return $candidate } } catch [Management.Automation.PipelineStoppedException] { throw } catch { }
    }
    return $null
}
# 必需依赖才恢复当前用户 App Installer 注册或打开一次官方安装界面，并在原流程等待就绪。
function Get-JobsRequiredWinget {
    $winget = Find-JobsWinget
    if ($winget) { return $winget }
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { throw '当前不是 Windows，未调用 App Installer 或安装 Windows 依赖。' }
    Write-JobsFzfStatus '本次需要 Windows 原生 App Installer/winget；仅注册当前用户已有组件，不接受许可或修改系统策略。'
    $registration = Get-Command Add-AppxPackage -ErrorAction SilentlyContinue
    if ($registration -and $registration.Parameters.ContainsKey('RegisterByFamilyName')) {
        try { Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe -ErrorAction Stop } catch { Write-JobsFzfStatus ('App Installer 注册未就绪：' + $_.Exception.Message) }
        $winget = Find-JobsWinget
        if ($winget) { Update-JobsProcessPath ([IO.Path]::GetDirectoryName($winget)); return $winget }
    }
    Write-JobsFzfStatus '官方 App Installer：https://apps.microsoft.com/detail/9NBLGGH4NNS1；将打开一次官方页面。请按系统要求完成安装/许可，本入口持续复检并续行，Ctrl+C 停止等待。'
    Start-Process -FilePath 'ms-windows-store://pdp/?ProductId=9NBLGGH4NNS1' -ErrorAction Stop | Out-Null
    while ($true) {
        Update-JobsProcessPath
        $winget = Find-JobsWinget
        if ($winget) { return $winget }
        Write-JobsFzfStatus '等待官方 App Installer 安装和当前用户注册；不会重复打开窗口，Ctrl+C 取消。'
        Start-Sleep -Seconds 3
    }
}
# 调用原生包管理器处理精确包，保留许可交互；原输出仅经脱敏展示，不用作选择结果。
function Invoke-JobsWingetPackage {
    param([string]$Winget, [string]$Package, [ValidateSet('install','upgrade','repair')][string]$Mode = 'install')
    $arguments = @($Mode, '--id', $Package, '--exact', '--source', 'winget', '--interactive')
    if ($Package -ceq 'junegunn.fzf') { $arguments += @('--scope', 'user') }
    $text = New-Object 'Collections.Generic.List[string]'
    $previous = $ErrorActionPreference
    $logFailure = $null
    $PSNativeCommandUseErrorActionPreference = $false
    try {
        $ErrorActionPreference = 'Continue'
        $global:LASTEXITCODE = -1
        & $Winget @arguments 2>&1 | ForEach-Object { $line = [string]$_; $text.Add($line); try { Write-JobsFzfStatus $line -ErrorAction Stop } catch { $logFailure = $_.Exception; throw } }
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previous }
    if ($logFailure) { throw $logFailure }
    return [pscustomobject]@{ Code = $code; Text = $text -join "`n" }
}
# 选择流程才获取必需 fzf；健康环境直接复用，只读与取消不启动安装。
function Ensure-JobsFzf {
    param([switch]$CheckOnly)
    $fzf = Find-JobsFzf
    if ($fzf) { if (-not $CheckOnly) { Update-JobsProcessPath ([IO.Path]::GetDirectoryName($fzf)) }; return $fzf }
    if ($CheckOnly) { throw 'fzf 路径、版本或所需选项尚未就绪；只读检查未安装或修复。' }
    if ([Console]::IsInputRedirected -or [Console]::IsErrorRedirected) { throw '键盘选择需要真实交互终端；未获取依赖或执行业务。' }
    Write-JobsFzfStatus '本次键盘选择需要健康 fzf；来源 https://github.com/microsoft/winget-pkgs（junegunn.fzf）。仅在缺失或损坏时获取，许可证仍由本人确认，Ctrl+C 可结束。'
    $winget = Get-JobsRequiredWinget
    $mode = 'install'
    $existing = Get-Command 'fzf.exe', 'fzf' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($existing) { $mode = 'repair' }
    $attempt = 0; $delay = 1
    while ($true) {
        $attempt++
        Write-JobsFzfStatus ("必需 fzf：$mode，第 $attempt 次；网络失败持续重试，不设总次数，Ctrl+C 结束。")
        $result = Invoke-JobsWingetPackage $winget 'junegunn.fzf' $mode
        if ($result.Code -in @(130, 1223, 1602, -1073741510, -2147023673)) { throw (New-Object OperationCanceledException('已取消 fzf 获取。')) }
        if ($result.Code -eq 0) {
            Update-JobsProcessPath
            $fzf = Find-JobsFzf
            if ($fzf) { Update-JobsProcessPath ([IO.Path]::GetDirectoryName($fzf)); Write-JobsFzfStatus ('fzf 已通过当前进程复检：' + $fzf); return $fzf }
            if ($mode -eq 'install') { $mode = 'repair'; Write-JobsFzfStatus '安装返回成功但选项复检失败，在同一流程尝试官方精确修复。'; continue }
            throw 'fzf 安装及官方修复后仍未通过实际选项复检；保留原错误，未进入业务。'
        }
        if ($result.Text -match '(?i)permission|access.denied|no.space|disk.full|hash|checksum|certificate|unauthor|license|agreement|unsupported|not.supported|unknown.command|unrecognized|no.applicable|not.found|权限|拒绝|空间不足|许可|协议|不支持|未知命令|无法找到|无适用') {
            $safeFailure = $result.Text -replace '\x1b\][^\x07]*(?:\x07|\x1b\\)', '' -replace '\x1b\[[0-?]*[ -/]*[@-~]', ''
            $safeFailure = $safeFailure -replace '(?i)([a-z][a-z0-9+.-]*://)[^\s/@]+@', '$1***@' -replace '(?i)(https?://[^\s?#]+)[?#][^\s]*', '$1?[已省略]'
            throw ('必需 fzf 遇到确定的权限、许可、包或版本阻塞，退出码 ' + $result.Code + '；未继续业务。' + [Environment]::NewLine + $safeFailure)
        }
        Write-JobsFzfStatus ("fzf 获取失败，退出码 $($result.Code)；$delay 秒后继续本次流程。")
        Start-Sleep -Seconds $delay
        $delay = [Math]::Min(30, $delay * 2)
    }
}
# 单选与复选使用同一键盘表面；操作行独立解析，空选不回退为高亮对象。
function Select-JobsFzfItems {
    param([string]$Title, [object[]]$Items, [switch]$Multiple, [switch]$Child, [switch]$RequireConfirmation, [hashtable]$State = $null)
    if ($Items.Count -eq 0) { return [pscustomobject]@{ Action = 'empty'; Items = @() } }
    if ($Items.Count -eq 1 -and -not $Multiple -and -not $RequireConfirmation) { return [pscustomobject]@{ Action = 'selected'; Items = @($Items[0]) } }
    if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected -or [Console]::IsErrorRedirected) { throw '键盘菜单需要完整交互终端；未安装依赖或继续业务。' }
    $environment = [Environment]::GetEnvironmentVariables('Process')
    foreach ($key in $environment.Keys) { if ([string]$key -match '^(?i:SOURCE_?TREE)') { throw 'Sourcetree 动作进程不能等待菜单；请按已声明的终端入口或明确参数执行。' } }
    $fzf = Ensure-JobsFzf
    $selected = New-Object 'Collections.Generic.HashSet[int]'
    $query = ''; $position = 1 + [int]$Child.IsPresent + 3 * [int]$Multiple.IsPresent
    if ($null -ne $State) {
        if ($State.ContainsKey('Query')) { $query = [string]$State.Query }
        if ($State.ContainsKey('Position')) { $position = [Math]::Max(1, [int]$State.Position) }
        if ($query) { $position = 1 } elseif ($Child -and $position -eq 1) { $position = 2 }
        if ($State.ContainsKey('Checked')) {
            foreach ($savedIndex in @($State.Checked)) {
                if ([int]$savedIndex -ge 0 -and [int]$savedIndex -lt $Items.Count) { [void]$selected.Add([int]$savedIndex) }
            }
        }
    }
    while ($true) {
        $rows = New-Object 'Collections.Generic.List[string]'
        if ($Child) { $rows.Add("B`t← 返回上一层") }
        if ($Multiple) {
            $rows.Add("K`t确认已勾选（$($selected.Count) 项）")
            $rows.Add("A`t全选本轮全部项目")
            $rows.Add("Z`t清空已勾选")
        }
        for ($index = 0; $index -lt $Items.Count; $index++) {
            $display = ([string]$Items[$index]) -replace '[\r\n\t]', ' '
            if ($Multiple) { $display = $(if ($selected.Contains($index)) { '[✓] ' } else { '[ ] ' }) + $display }
            $rows.Add("D$index`t$display")
        }
        $navigation = if ($Child) { '← 返回上一层' } else { '← 返回自述' }
        $header = if ($Multiple) { "↑/↓ 或 Tab 导航；回车勾选/取消，空格确认；$navigation；操作行回车执行；Esc / Ctrl+C 取消" } else { "↑/↓ 或 Tab 导航；回车确认；$navigation；Esc / Ctrl+C 取消" }
        $position = [Math]::Min($position, $rows.Count)
        $arguments = @('--no-multi', '--sync', '--layout=reverse', '--height=60%', '--border', '--delimiter', "`t", '--with-nth=2..', '--print-query', '--expect=left,shift-left,alt-left,ctrl-left,alt-shift-left,ctrl-shift-left,ctrl-alt-left,ctrl-alt-shift-left,space,enter', ('--bind=up:up,down:down,tab:down,shift-tab:up,start:pos(' + $position + ')'), ('--prompt=' + $Title + ' > '), ('--header=' + $header), ('--query=' + $query))
        if ($environment.Contains('NO_COLOR') -or $env:PLAIN_OUTPUT -eq '1' -or $env:TERM -ieq 'dumb') { $arguments += @('--color=bw', '--no-bold') }
        $result = Invoke-JobsFzfProcess $fzf $arguments @($rows)
        $lines = @($result.Lines)
        $query = if ($lines.Count -gt 0) { [string]$lines[0] } else { '' }
        $key = if ($lines.Count -gt 1) { [string]$lines[1] } else { '' }
        if ($null -ne $State) { $State.Query = $query; $State.Checked = @($selected) }
        if ($key -cmatch '^(?:left|shift-left|alt-left|ctrl-left|alt-shift-left|ctrl-shift-left|ctrl-alt-left|ctrl-alt-shift-left)$') {
            if (-not [Console]::IsInputRedirected) { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } }
            if ($Child) { return [pscustomobject]@{ Action = 'back'; Items = @() } }
            if ([Console]::IsInputRedirected) { return [pscustomobject]@{ Action = 'cancel'; Items = @() } }
            $intro = Get-Variable -Name jobsMenuIntro -ValueOnly -ErrorAction SilentlyContinue
            if (-not $intro) { $intro = $Title }
            Write-JobsEnterChoiceText $intro -ForegroundColor Green
            do {
                Write-JobsEnterChoiceText '按回车继续，Ctrl+C 取消：' -NoNewline -Question
                $answer = [Console]::ReadLine()
                if ($null -eq $answer) { return [pscustomobject]@{ Action = 'cancel'; Items = @() } }
            } while ($answer.Length -ne 0)
            continue
        }
        if ($result.Code -in @(1, 130)) { return [pscustomobject]@{ Action = 'cancel'; Items = @() } }
        if ($result.Code -ne 0) { throw ('fzf 选择失败，退出码：' + $result.Code) }
        $record = if ($lines.Count -eq 3) { [string]$lines[2] } else { '' }
        if (-not $rows.Contains($record)) { throw '选择结果不属于本轮显示清单，未执行业务。' }
        $position = $rows.IndexOf($record) + 1
        if ($null -ne $State) { $State.Position = $position }
        $tag = ($record -split "`t", 2)[0]
        if ($tag -ceq 'B') { return [pscustomobject]@{ Action = 'back'; Items = @() } }
        if ($Multiple) {
            if ($tag -ceq 'K' -or $key -ceq 'space') {
                $chosen = @()
                for ($index = 0; $index -lt $Items.Count; $index++) { if ($selected.Contains($index)) { $chosen += $Items[$index] } }
                return [pscustomobject]@{ Action = $(if ($chosen.Count) { 'selected' } else { 'empty' }); Items = $chosen }
            }
            if ($tag -ceq 'A') { for ($index = 0; $index -lt $Items.Count; $index++) { [void]$selected.Add($index) }; if ($null -ne $State) { $State.Checked = @($selected) }; continue }
            if ($tag -ceq 'Z') { $selected.Clear(); if ($null -ne $State) { $State.Checked = @() }; continue }
        }
        if ($tag -notmatch '^D([0-9]+)$') { throw '选择器返回无效操作行。' }
        $index = [int]$Matches[1]
        if (-not $Multiple) { return [pscustomobject]@{ Action = 'selected'; Items = @($Items[$index]) } }
        if ($selected.Contains($index)) { [void]$selected.Remove($index) } else { [void]$selected.Add($index) }
        if ($null -ne $State) { $State.Checked = @($selected) }
    }
}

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

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$script:LogFile = $null
$script:DryRun = $false
$script:SshAuthenticatedAccount = ''
$script:SkippedDirectories = @('.git','node_modules','Pods','.dart_tool','build','DerivedData')
# 日志只收集业务结果，不记录认证信息和私钥。
function Write-JobsLog {
    param([string]$Message)
    $safe = $Message -replace '(https?://)[^/@\s]+@','$1***@' -replace '(https?://[^\s?#]+)[?#][^\s]*','$1?[redacted]'
    Write-JobsEnterChoiceText $safe
    if ($script:LogFile) { [IO.File]::AppendAllText($script:LogFile,$safe+[Environment]::NewLine,(New-Object Text.UTF8Encoding($false))) }
}
# 外部命令失败立即停止；不拼接命令字符串，也不通过 Invoke-Expression 执行输入。
function Invoke-JobsNative {
    param([string]$Program,[string[]]$Arguments,[switch]$AllowFailure,[switch]$Quiet)
    $command=Get-Command $Program -CommandType Application -ErrorAction Stop | Select-Object -First 1
    $oldPreference=$ErrorActionPreference
    $oldConsoleEncoding=[Console]::OutputEncoding
    try {
        # Git 的路径输出为 UTF-8，不能按终端当前代码页解码。
        [Console]::OutputEncoding=New-Object Text.UTF8Encoding($false)
        $ErrorActionPreference='Continue'
        $global:LASTEXITCODE=0
        $output=@(& $command.Source @Arguments 2>&1 | ForEach-Object { $_.ToString() })
        $result=$LASTEXITCODE
    } finally {
        [Console]::OutputEncoding=$oldConsoleEncoding
        $ErrorActionPreference=$oldPreference
    }
    if (-not $Quiet) { foreach ($line in $output) { Write-JobsLog $line } }
    if ($result -ne 0 -and -not $AllowFailure) { throw "$Program 执行失败（$result），已停止；详情见日志。" }
    return @{Code=$result;Lines=$output;Text=($output -join "`n")}
}
# 每条 Git 命令只在自身进程使用 Gitee HTTPS 兼容规则。
function Invoke-JobsGit {
    param([string]$Repository,[string[]]$Arguments,[switch]$AllowFailure,[switch]$Quiet)
    $prefix=@('--literal-pathspecs','-c','core.quotepath=false','-c','color.ui=false','-c','url.https://gitee.com/.insteadOf=git@gitee.com:','-c','url.https://gitee.com/.insteadOf=ssh://git@gitee.com/','-c','url.https://gitee.com/.insteadOf=ssh://git@gitee.com:22/')
    if ($Repository) { $prefix+=@('-C',$Repository) }
    return Invoke-JobsNative 'git' ($prefix+$Arguments) -AllowFailure:$AllowFailure -Quiet:$Quiet
}
# 读取单值配置；缺项保持为空，不吞掉其它错误。
function Get-JobsConfig {
    param([string]$Repository,[string]$Key,[string]$File)
    $arguments=@('config')
    if ($File) { $arguments+=@('--file',$File) }
    $answer=Invoke-JobsGit $Repository ($arguments+@('--get',$Key)) -AllowFailure -Quiet
    if ($answer.Code -eq 1) { return '' }
    if ($answer.Code -ne 0) { throw "读取配置失败：$Key" }
    return $answer.Text
}
# 仅解析普通真实目录，拒绝重解析点，避免目录遍历越界。
function Resolve-JobsDirectory {
    param([string]$Path)
    $value=$Path.Trim().Trim('"')
    $item=Get-Item -LiteralPath $value -Force -ErrorAction Stop
    if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "不是普通目录：$value" }
    $ancestor=$item.Parent
    while ($null -ne $ancestor) {
        if ($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "上层目录含重解析点：$value" }
        $ancestor=$ancestor.Parent
    }
    return $item.FullName
}
# 子模块路径只接受安全相对路径，并逐段拒绝链接与 Windows 保留名。
function Resolve-JobsChildPath {
    param([string]$Parent,[string]$Relative)
    if ([IO.Path]::IsPathRooted($Relative) -or $Relative -match '[\x00-\x1f:<>|?*]' -or $Relative -match '(^|[\\/])(\.|\.\.|\.git|)([\\/]|$)') { throw "不安全子模块路径：$Relative" }
    $parts=@($Relative -split '[\\/]')
    $current=$Parent
    foreach ($part in $parts) {
        if ($part -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\..*)?$' -or $part -match '[. ]$') { throw "Windows 不支持此路径：$Relative" }
        $current=Join-Path $current $part
        if (Test-Path -LiteralPath $current) {
            $item=Get-Item -LiteralPath $current -Force
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "路径含重解析点：$current" }
            if ($current -ne (Join-Path $Parent ($parts -join [IO.Path]::DirectorySeparatorChar)) -and (Test-Path -LiteralPath (Join-Path $current '.git'))) { throw '子模块路径跨过另一个 Git 仓库。' }
        }
    }
    return $current
}
# 命令行传入路径优先；默认从入口所在 Git 工作树定位。
function Get-JobsRepository {
    param([string]$Path,[string]$EntryDirectory)
    if (-not $Path) { $Path=Read-JobsEnterChoiceHost "目标 Git 仓库目录（回车使用入口所属仓库 $EntryDirectory）" }
    if (-not $Path) { $Path=$EntryDirectory }
    $directory=Resolve-JobsDirectory $Path
    $result=Invoke-JobsGit $directory @('rev-parse','--show-toplevel') -Quiet
    return Resolve-JobsDirectory $result.Text
}
# 显式确认任何会丢弃、覆盖、提交、创建远端或改变配置的操作。
function Confirm-JobsYes {
    param([string]$Message)
    Write-JobsLog "风险：$Message"
    if ([Console]::IsInputRedirected) { throw '没有可交互终端，已停止。' }
    if ((Read-JobsEnterChoiceHost '仅输入全大写 YES（区分大小写） 执行，其它取消') -cne 'YES') { throw '用户已取消，未执行此步骤。' }
}
# 单一目标复用，多项键盘选择；返回和取消不提供业务对象。
function Select-JobsItem {
    param([string]$Title, [object[]]$Items, [switch]$Child, [hashtable]$State = $null)
    $result = Select-JobsFzfItems $Title $Items -Child:$Child -State $State
    if ($result.Action -ceq 'selected') { return $result.Items[0] }
    $errorValue = New-Object OperationCanceledException('选择已取消，未执行业务。')
    $errorValue.Data['JobsPickerAction'] = $result.Action
    throw $errorValue
}
# 复选只返回明确勾选项；全选/清空行不进入 Git 路径列表。
function Select-JobsMultipleItems {
    param([string]$Title, [object[]]$Items, [switch]$Child, [hashtable]$State = $null)
    $result = Select-JobsFzfItems $Title $Items -Multiple -Child:$Child -State $State
    if ($result.Action -ceq 'selected') { return @($result.Items) }
    $errorValue = New-Object OperationCanceledException('未确认任何项目，已停止同步。')
    $errorValue.Data['JobsPickerAction'] = $result.Action
    throw $errorValue
}
# 扫描包含 .git 目录或文件的工作树，跳过依赖、产物和链接。
function Get-JobsRepositories {
    param([string]$Root)
    $queue=New-Object 'Collections.Generic.Queue[string]'
    $queue.Enqueue((Resolve-JobsDirectory $Root))
    while ($queue.Count -gt 0) {
        $folder=$queue.Dequeue()
        if (Test-Path -LiteralPath (Join-Path $folder '.git')) { $folder }
        foreach ($child in Get-ChildItem -LiteralPath $folder -Directory -Force) {
            if ($child.Name -notin $script:SkippedDirectories -and -not ($child.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $queue.Enqueue($child.FullName) }
        }
    }
}
# 读取登记保留 section、URL、branch 缺省与扩展字段。
function Get-JobsModules {
    param([string]$Repository)
    $file=Join-Path $Repository '.gitmodules'
    if (-not (Test-Path -LiteralPath $file)) { return }
    if ((Get-Item -LiteralPath $file -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw '.gitmodules 不能是链接。' }
    $keys=Invoke-JobsGit $Repository @('config','--file',$file,'--name-only','--get-regexp','^submodule\..*\.path$') -AllowFailure -Quiet
    if ($keys.Code -notin @(0,1)) { throw '.gitmodules 无法解析。' }
    $seen=@{}
    foreach ($key in $keys.Lines) {
        $section=$key.Substring(10,$key.Length-15)
        $path=Get-JobsConfig $Repository $key $file
        [void](Resolve-JobsChildPath $Repository $path)
        if ($seen.ContainsKey($path)) { throw "重复子模块路径：$path" }
        $seen[$path]=$true
        [pscustomobject]@{Section=$section;Path=$path;Url=(Get-JobsConfig $Repository "submodule.$section.url" $file);Branch=(Get-JobsConfig $Repository "submodule.$section.branch" $file)}
    }
}
# 解析 Git URL 的协议、端口及 namespace；本地 URL 保留明确地址。
function Split-JobsGitUrl {
    param([string]$Url)
    if ($Url -match '^(?<prefix>(?:https?|ssh|git)://[^/]+/)(?<path>[^?#]+)$' -or $Url -match '^(?<prefix>[^/@:]+@[^/:]+:)(?<path>[^?#]+)$') {
        $prefix=$Matches.prefix; $path=$Matches.path.TrimEnd('/')
        if ($path -match '(^|/)\.\.?(/|$)' -or $path -match '\s') { throw 'URL 路径非法。' }
        return @{Prefix=$prefix;Path=$path;Namespace=($path -replace '/[^/]+$','');Name=($path -replace '^.*/','')}
    }
    return $null
}
# 相对 URL 使用父仓远端的目录语义，保留任意主机与端口。
function Resolve-JobsGitUrl {
    param([string]$ParentUrl,[string]$Url)
    if ($Url -notmatch '^\.\.?/') { return $Url }
    $parent=Split-JobsGitUrl $ParentUrl
    if (-not $parent) {
        if ([IO.Path]::IsPathRooted($ParentUrl)) { return [IO.Path]::GetFullPath((Join-Path $ParentUrl $Url)) }
        throw "不能解析相对地址：$ParentUrl"
    }
    $stack=New-Object 'Collections.Generic.List[string]'
    foreach ($part in (($parent.Path+'/'+$Url) -split '/')) {
        if ($part -eq '.' -or $part -eq '') { continue }
        if ($part -eq '..') { if ($stack.Count -eq 0) { throw '相对 URL 越界。' }; $stack.RemoveAt($stack.Count-1) } else { $stack.Add($part) }
    }
    return $parent.Prefix+($stack -join '/')
}
# 全部父子线路可以逐一证明同 namespace 与同仓名才写共享相对地址。
function Get-JobsRegistrationUrl {
    param([string]$Parent,[string]$Child,[string]$Origin)
    $parentRemotes=(Invoke-JobsGit $Parent @('remote') -Quiet).Lines
    $childRemotes=(Invoke-JobsGit $Child @('remote') -Quiet).Lines
    if ($parentRemotes.Count -eq 0) { return $Origin }
    $name=''
    foreach ($remote in $parentRemotes) {
        if ($remote -notin $childRemotes) { return $Origin }
        $p=Split-JobsGitUrl (Get-JobsConfig $Parent "remote.$remote.url")
        $c=Split-JobsGitUrl (Get-JobsConfig $Child "remote.$remote.url")
        if (-not $p -or -not $c -or $p.Prefix -cne $c.Prefix -or $p.Namespace -cne $c.Namespace) { return $Origin }
        if ($name -and $name -cne $c.Name) { return $Origin }; $name=$c.Name
    }
    return '../'+$name
}
# 关联变更前备份精确配置、索引和清单，保留恢复依据。
function Backup-JobsAssociation {
    param([string]$Repository)
    $gitDirectory=(Invoke-JobsGit $Repository @('rev-parse','--absolute-git-dir') -Quiet).Text
    $backup=Join-Path $gitDirectory ('jobs-submodule-backups/'+(Get-Date -Format 'yyyy.MM.dd HH-mm-ss')+'-'+[guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($backup)
    foreach ($name in @('index','config')) { $source=Join-Path $gitDirectory $name; if (Test-Path -LiteralPath $source) { Copy-Item -LiteralPath $source -Destination (Join-Path $backup $name) } }
    $modules=Join-Path $Repository '.gitmodules'
    if (Test-Path -LiteralPath $modules) { Copy-Item -LiteralPath $modules -Destination (Join-Path $backup 'gitmodules') }
    Write-JobsLog "关联备份：$backup"
    return $backup
}
# 记录确认前的磁盘指纹，写入前再次验证。
function Get-JobsAssociationFingerprint {
    param([string]$Repository)
    $gitDirectory=(Invoke-JobsGit $Repository @('rev-parse','--absolute-git-dir') -Quiet).Text
    $values=@()
    foreach ($file in @((Join-Path $gitDirectory 'index'),(Join-Path $gitDirectory 'config'),(Join-Path $Repository '.gitmodules'))) {
        if (Test-Path -LiteralPath $file) { $values+=(Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash } else { $values+='absent' }
    }
    return $values -join ':'
}
# 增量关联与磁盘对齐共用预检；普通登记保留旧指针和暂缺目录。
function Invoke-JobsAssociate {
    param([string]$Repository,[switch]$Align)
    $gitDirectory=(Invoke-JobsGit $Repository @('rev-parse','--absolute-git-dir') -Quiet).Text
    $common=(Invoke-JobsGit $Repository @('rev-parse','--git-common-dir') -Quiet).Text
    if (-not [IO.Path]::IsPathRooted($common)) { $common=Join-Path $Repository $common }
    if ([IO.Path]::GetFullPath($common) -ne [IO.Path]::GetFullPath($gitDirectory)) { throw '链接工作树不参与子模块归集。' }
    if ((Invoke-JobsGit $Repository @('ls-files','--unmerged') -Quiet).Text) { throw '父仓索引有冲突。' }
    $moduleDiff=Invoke-JobsGit $Repository @('diff','--quiet','--','.gitmodules') -AllowFailure -Quiet
    if ($moduleDiff.Code -ne 0) { throw '.gitmodules 有未暂存差异，请先处理暂存边界。' }
    $fingerprint=Get-JobsAssociationFingerprint $Repository
    $existing=@(Get-JobsModules $Repository)
    $paths=New-Object 'Collections.Generic.List[string]'
    foreach ($folder in Get-ChildItem -LiteralPath $Repository -Directory -Force) {
        if ($folder.Name -notin $script:SkippedDirectories -and -not ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint) -and (Test-Path -LiteralPath (Join-Path $folder.FullName '.git'))) { $paths.Add($folder.Name) }
    }
    foreach ($module in $existing) { if ((Test-Path -LiteralPath (Join-Path (Resolve-JobsChildPath $Repository $module.Path) '.git')) -and $module.Path -notin $paths) { $paths.Add($module.Path) } }
    $plan=@()
    foreach ($path in $paths) {
        $child=Resolve-JobsChildPath $Repository $path
        $root=(Invoke-JobsGit $child @('rev-parse','--show-toplevel') -Quiet).Text
        if ([IO.Path]::GetFullPath($root) -ne [IO.Path]::GetFullPath($child)) { throw "不是独立子仓：$path" }
        $childGit=(Invoke-JobsGit $child @('rev-parse','--absolute-git-dir') -Quiet).Text
        $childCommon=(Invoke-JobsGit $child @('rev-parse','--git-common-dir') -Quiet).Text
        if (-not [IO.Path]::IsPathRooted($childCommon)) { $childCommon=Join-Path $child $childCommon }
        if ([IO.Path]::GetFullPath($childCommon) -ne [IO.Path]::GetFullPath($childGit)) { throw "子仓为链接工作树：$path" }
        $head=(Invoke-JobsGit $child @('rev-parse','--verify','HEAD^{commit}') -Quiet).Text
        $module=@($existing | Where-Object { $_.Path -eq $path })
        $isNew=$module.Count -eq 0
        if ($isNew) { $section=$path; $url=Get-JobsConfig $child 'remote.origin.url'; if (-not $url) { throw "子仓缺少 origin：$path" }; $url=Get-JobsRegistrationUrl $Repository $child $url }
        else { $section=$module[0].Section; $url=$module[0].Url; if (-not $url) { $url=Get-JobsConfig $child 'remote.origin.url' }; if (-not $url) { throw "子仓缺少 URL：$path" } }
        $target=Resolve-JobsChildPath (Join-Path $gitDirectory 'modules') $section
        if ([IO.Path]::GetFullPath($childGit) -ne [IO.Path]::GetFullPath($target)) {
            if (-not (Test-Path -LiteralPath (Join-Path $child '.git') -PathType Container)) { throw "子仓元数据在父仓之外：$path" }
            if (Test-Path -LiteralPath $target) { throw "元数据目标已存在，未覆盖：$target" }
        }
        $entries=(Invoke-JobsGit $Repository @('ls-files','--stage','--',$path) -Quiet).Lines
        if (@($entries | Where-Object { $_ -notmatch '^160000 [0-9a-f]+ 0\t' }).Count -gt 0) { throw "父仓以普通文件或冲突记录跟踪 $path，请先人工处理。" }
        $branch=(Invoke-JobsGit $child @('symbolic-ref','--quiet','--short','HEAD') -Quiet -AllowFailure).Text
        $plan+=[pscustomobject]@{Path=$path;Child=$child;Section=$section;Url=$url;Head=$head;New=$isNew;Branch=$branch;NeedLink=($entries.Count -eq 0 -or $Align)}
        Write-JobsLog "关联计划：$path；section=$section；URL=$url；登记当前指针=$($entries.Count -eq 0 -or $Align)"
    }
    $stale=@($existing | Where-Object { $_.Path -notin $paths })
    if ($Align) { foreach ($item in $stale) { Write-JobsLog "移除缺失关联与 gitlink：$($item.Path)（保留 Git 历史缓存）" } }
    if ($script:DryRun) { Write-JobsLog '只读计划：没有写入配置、索引或元数据。'; return }
    Confirm-JobsYes '按以上计划修改父仓 .gitmodules、索引和本地登记，并归集 Git 元数据；不提交、不推送。'
    if ((Get-JobsAssociationFingerprint $Repository) -cne $fingerprint) { throw '确认期间父仓配置或索引已变化。' }
    foreach ($item in $plan) { if ((Invoke-JobsGit $item.Child @('rev-parse','HEAD') -Quiet).Text -ne $item.Head) { throw '确认期间子仓 HEAD 已变化。' } }
    $lockPath=Join-Path $gitDirectory 'jobs-windows-associate.lock'
    $lock=[IO.File]::Open($lockPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try {
        [void](Backup-JobsAssociation $Repository)
        $file=Join-Path $Repository '.gitmodules'
        if ($Align) {
            foreach ($item in $stale) {
                [void](Invoke-JobsGit $Repository @('config','--file',$file,'--remove-section',('submodule.'+$item.Section)))
                [void](Invoke-JobsGit $Repository @('update-index','--force-remove','--',$item.Path))
                $local=Get-JobsConfig $Repository ('submodule.'+$item.Section+'.url')
                if ($local) { [void](Invoke-JobsGit $Repository @('config','--local','--remove-section',('submodule.'+$item.Section))) }
            }
        }
        foreach ($item in $plan) {
            $prefix='submodule.'+$item.Section
            if ($item.New) { [void](Invoke-JobsGit $Repository @('config','--file',$file,($prefix+'.path'),$item.Path)); if ($item.Branch) { [void](Invoke-JobsGit $Repository @('config','--file',$file,($prefix+'.branch'),$item.Branch)) } }
            if (-not (Get-JobsConfig $Repository ($prefix+'.url') $file)) { [void](Invoke-JobsGit $Repository @('config','--file',$file,($prefix+'.url'),$item.Url)) }
            if ($item.NeedLink) { [void](Invoke-JobsGit $Repository @('update-index','--add','--cacheinfo',('160000,'+$item.Head+','+$item.Path))) }
        }
        if (Test-Path -LiteralPath $file) { [void](Invoke-JobsGit $Repository @('add','--','.gitmodules')) }
        foreach ($item in $plan) {
            [void](Invoke-JobsGit $Repository @('submodule','init','--',$item.Path))
            [void](Invoke-JobsGit $Repository @('submodule','absorbgitdirs','--',$item.Path))
            if ((Invoke-JobsGit $item.Child @('rev-parse','HEAD') -Quiet).Text -ne $item.Head) { throw '子仓 HEAD 意外变化。' }
            if (-not (Test-Path -LiteralPath (Join-Path $item.Child '.git') -PathType Leaf)) { throw '元数据归集核验失败。' }
        }
        Write-JobsLog '关联已完成，保留本地差异供审查。'
    } finally { $lock.Dispose(); [IO.File]::Delete($lockPath) }
}
# 只有明确配置有效过滤器才恢复和验证；未配置时不安装。
function Restore-JobsMarkdownToc {
    param([string]$Repository)
    $clean=Get-JobsConfig $Repository 'filter.jobs-markdown-toc.clean'
    $smudge=Get-JobsConfig $Repository 'filter.jobs-markdown-toc.smudge'
    if (-not $clean -and -not $smudge) { Write-JobsLog "无目录过滤器，跳过：$Repository"; return }
    if (-not $clean -or -not $smudge) { throw "目录过滤器不完整：$Repository" }
    $tool=Join-Path $Repository '.jobs-markdown-toc/MarkdownToc.mjs'
    if (-not (Test-Path -LiteralPath $tool)) { throw "目录工具缺失：$Repository" }
    Push-Location -LiteralPath $Repository
    try {
        [void](Invoke-JobsNative 'node' @($tool,'restore'))
        [void](Invoke-JobsNative 'node' @($tool,'verify'))
    } finally { Pop-Location }
}
# 同步前逐仓保护源码、暂存与未跟踪内容；YES 仅作用于当前仓。
function Assert-JobsClean {
    param([string]$Repository)
    while ($true) {
        $state=(Invoke-JobsGit $Repository @('status','--porcelain','--untracked-files=all','--ignore-submodules=all') -Quiet).Text
        if (-not $state) { return }
        Write-JobsLog "未提交仓库：$Repository`n$state"
        if ($script:DryRun) { throw '预览发现未提交内容，未修改。' }
        $answer=Read-JobsEnterChoiceHost '外部处理后回车复检；精确 YES 舍弃当前仓源码及未跟踪文件；其它取消'
        if ($answer -ceq 'YES') {
            [void](Invoke-JobsGit $Repository @('reset','--hard','--no-recurse-submodules','HEAD'))
            [void](Invoke-JobsGit $Repository @('clean','-fd'))
        } elseif ($answer -ne '') { throw '已取消；保留仓库状态。' }
    }
}
# 远端默认分支由服务器 HEAD 决定，不猜 main/master。
function Get-JobsRemoteBranch {
    param([string]$Repository,[string]$Url)
    $metadata=Invoke-JobsGit $Repository @('ls-remote','--symref',$Url,'HEAD') -Quiet
    foreach ($line in $metadata.Lines) { if ($line -match '^ref: refs/heads/(.+)\s+HEAD$') { return $Matches[1] } }
    throw "无法确定远端默认分支：$Url"
}
# 只允许已有历史快进；游离 HEAD 的独有提交也保留。
function Update-JobsBranch {
    param([string]$Repository,[string]$Url,[string]$Branch,[string]$Remote='origin')
    if ($Branch -notmatch '^\S+$' -or $Branch.StartsWith('-')) { throw '目标分支无效。' }
    if (-not $Url -or $Url.StartsWith('-') -or $Url -match '[\x00-\x1f]' -or $Url -match '^[A-Za-z][A-Za-z0-9+.-]*::') { throw '下载 URL 无效或使用外部协议助手。' }
    [void](Invoke-JobsGit $Repository @('check-ref-format',('refs/heads/'+$Branch)) -Quiet)
    Write-JobsLog "Git 来源｜拉取`n仓库：$Repository`n分支：$Branch`n来源：$Url"
    [void](Invoke-JobsGit $Repository @('fetch','--no-recurse-submodules','--no-tags',$Url,('+refs/heads/'+$Branch+':refs/remotes/'+$Remote+'/'+$Branch)))
    $target=(Invoke-JobsGit $Repository @('rev-parse',('refs/remotes/'+$Remote+'/'+$Branch+'^{commit}')) -Quiet).Text
    Assert-JobsClean $Repository
    $head=Invoke-JobsGit $Repository @('rev-parse','--verify','HEAD') -AllowFailure -Quiet
    if ($head.Code -eq 0) {
        $preserved=Invoke-JobsGit $Repository @('merge-base','--is-ancestor',$head.Text,$target) -AllowFailure -Quiet
        if ($preserved.Code -ne 0) { throw "本地或游离 HEAD 存在独有提交，保留并停止：$Repository" }
    }
    $local=Invoke-JobsGit $Repository @('show-ref','--verify','--quiet',('refs/heads/'+$Branch)) -AllowFailure -Quiet
    if ($local.Code -eq 0) {
        $advance=Invoke-JobsGit $Repository @('merge-base','--is-ancestor',('refs/heads/'+$Branch),$target) -AllowFailure -Quiet
        if ($advance.Code -ne 0) { throw "目标本地分支领先或分叉：$Repository" }
        [void](Invoke-JobsGit $Repository @('checkout','--no-recurse-submodules','--no-overwrite-ignore',$Branch))
        [void](Invoke-JobsGit $Repository @('-c',('branch.'+$Branch+'.mergeOptions='),'merge','--ff-only','--no-autostash','--no-overwrite-ignore','--no-edit',$target))
    } else { [void](Invoke-JobsGit $Repository @('checkout','--no-recurse-submodules','--no-overwrite-ignore','-b',$Branch,$target)) }
    [void](Invoke-JobsGit $Repository @('branch',('--set-upstream-to='+$Remote+'/'+$Branch),$Branch))
    Restore-JobsMarkdownToc $Repository
    Write-JobsLog "同步成功：$Branch → $target；来源：$Url"
}
# 逐层使用直接父仓的 URL、branch 和实际分支，始终恢复本地跟踪分支。
function Sync-JobsModules {
    param([string]$Repository,[string]$ParentUrl,[bool]$Recursive=$true,[string[]]$Selected=@())
    $parentBranch=(Invoke-JobsGit $Repository @('symbolic-ref','--quiet','--short','HEAD') -AllowFailure -Quiet).Text
    foreach ($module in @(Get-JobsModules $Repository)) {
        if ($Selected.Count -gt 0 -and $module.Path -notin $Selected) { continue }
        if (-not $module.Url) { throw "子模块 URL 缺失：$($module.Path)" }
        $entry=(Invoke-JobsGit $Repository @('ls-files','--stage','--',$module.Path) -Quiet).Text
        if ($entry -notmatch '^160000 [0-9a-f]+ 0\t[^\r\n]+$') { throw "子模块缺少唯一正常 gitlink，请先修复关联：$($module.Path)" }
        $child=Resolve-JobsChildPath $Repository $module.Path
        $url=Resolve-JobsGitUrl $ParentUrl $module.Url
        if (-not $url -or $url.StartsWith('-') -or $url -match '[\x00-\x1f]' -or $url -match '^[A-Za-z][A-Za-z0-9+.-]*::') { throw '子模块 URL 无效或使用外部协议助手。' }
        $branch=$module.Branch
        if ($branch -eq '.') { $branch=$parentBranch; if (-not $branch) { throw 'branch=. 需要直接父仓位于分支。' } }
        Write-JobsLog "Git 来源｜子仓`n对象：$($module.Path)`n来源：$url`n目标：$child"
        if ($script:DryRun) { Write-JobsLog "只读计划：分支=$branch；递归=$Recursive"; continue }
        if (-not $branch) { $branch=Get-JobsRemoteBranch $Repository $url }
        if (-not (Test-Path -LiteralPath (Join-Path $child '.git'))) {
            if ((Test-Path -LiteralPath $child) -and @(Get-ChildItem -LiteralPath $child -Force).Count -gt 0) { throw "未初始化目标非空：$child" }
            $gitDirectory=(Invoke-JobsGit $Repository @('rev-parse','--absolute-git-dir') -Quiet).Text
            $cache=Resolve-JobsChildPath (Join-Path $gitDirectory 'modules') $module.Section
            if (Test-Path -LiteralPath $cache) { throw "存在旧 Git 缓存，先核验和恢复其工作树，未覆盖：$cache" }
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent $child))
            # no-checkout 让真实远端先写入配置，机器目录过滤器首次检出即可匹配。
            [void](Invoke-JobsGit '' @('clone','--no-checkout','--branch',$branch,'--',$url,$child))
            [void](Invoke-JobsGit $child @('checkout','--no-recurse-submodules','--no-overwrite-ignore',$branch))
            [void](Invoke-JobsGit $Repository @('submodule','init','--',$module.Path))
            [void](Invoke-JobsGit $Repository @('submodule','absorbgitdirs','--',$module.Path))
        }
        $actual=(Invoke-JobsGit $child @('rev-parse','--show-toplevel') -Quiet).Text
        if ([IO.Path]::GetFullPath($actual) -ne [IO.Path]::GetFullPath($child)) { throw '子仓路径不是独立 Git 根目录。' }
        Update-JobsBranch $child $url $branch
        if ($Recursive) { Sync-JobsModules $child $url $true }
    }
}
# 下载模式保留现有分支最新策略，维护模式可按清单、现有、选择或地址执行。
function Invoke-JobsDownload {
    param([string]$Repository,[bool]$Recursive=$true)
    $mode='只拉取已有登记（默认）';$selected=@();$modeState=@{};$selectionState=@{};$depthState=@{};$lastMode=''
    if(-not $script:DryRun){
        while($true){
            $choice=Select-JobsFzfItems '同步用途' @('只拉取已有登记（默认）','维护：配置清单全部','维护：目前已有的','维护：选择指定子模块','维护：添加一个地址') -State $modeState
            if($choice.Action -cne 'selected'){return};$mode=[string]$choice.Items[0]
            if($mode -cne $lastMode){$selectionState=@{};$depthState=@{};$selected=@();$lastMode=$mode}
            if($mode -notlike '维护*'){break}
            $returnToRoot=$false
            while($true){
                if($mode -like '*选择指定子模块'){
                    $modules=@(Get-JobsModules $Repository|ForEach-Object{$_.Path})
                    $choice=Select-JobsFzfItems '选择子模块（可多选）' $modules -Multiple -Child -State $selectionState
                    if($choice.Action -ceq 'back'){$returnToRoot=$true;break}
                    if($choice.Action -cne 'selected'){return};$selected=@($choice.Items)
                    if($selected.Count -eq 0){return}
                } elseif($mode -like '*目前已有的'){
                    $selected=@(Get-JobsModules $Repository|Where-Object{Test-Path -LiteralPath (Join-Path (Join-Path $Repository $_.Path) '.git')}|ForEach-Object{$_.Path})
                    if($selected.Count -eq 0){Write-JobsLog '没有已初始化子仓，无需更新。';$returnToRoot=$true;break}
                }
                $depth=Select-JobsFzfItems '选择同步层级' @('向下递归同步','仅直属子模块') -Child -State $depthState
                if($depth.Action -ceq 'back'){
                    if($mode -like '*选择指定子模块'){continue};$returnToRoot=$true;break
                }
                if($depth.Action -cne 'selected'){return}
                $Recursive=([string]$depth.Items[0] -ceq '向下递归同步');break
            }
            if($returnToRoot){continue};break
        }
    }
    $remote=Get-JobsConfig $Repository 'remote.origin.url'
    $branch=(Invoke-JobsGit $Repository @('symbolic-ref','--quiet','--short','HEAD') -AllowFailure -Quiet).Text
    if(-not $remote){throw '入口仓缺少 origin，先配置明确远端。'}
    if($mode -like '维护*'){
        # 所有可返回菜单均结束后才执行原有逐项 YES 与登记写入。
        if($mode -like '*配置清单全部'){
            foreach($name in @('JobsOCBaseConfigDemo','JobsSwiftBaseConfigDemo','JobsFlutterBaseConfigDemo')){
                if($name -notin @(Get-JobsModules $Repository|ForEach-Object{$_.Path})){
                    $url=Read-JobsEnterChoiceHost "请填写 $name 在当前父仓线路的真实完整 URL（不猜镜像地址）"
                    if(-not $url -or $url.StartsWith('-')){throw 'URL 不能为空或以 - 开头。'}
                    Confirm-JobsYes "新增并下载 $name；来源：$url"
                    [void](Invoke-JobsGit $Repository @('submodule','add','--',$url,$name))
                }
            }
        } elseif($mode -like '*添加一个地址'){
            $url=Read-JobsEnterChoiceHost '真实完整 Git URL';$path=Read-JobsEnterChoiceHost '本地相对目录'
            [void](Resolve-JobsChildPath $Repository $path)
            if(-not $url -or $url.StartsWith('-')){throw 'URL 无效。'}
            Confirm-JobsYes "新增并下载：$url → $path"
            [void](Invoke-JobsGit $Repository @('submodule','add','--',$url,$path));$selected=@($path)
        }
    } elseif(-not $script:DryRun){
        if ($branch) {
            $upstream=Get-JobsConfig $Repository ('branch.'+$branch+'.remote')
            $merge=Get-JobsConfig $Repository ('branch.'+$branch+'.merge')
            if (-not $upstream -or $upstream -eq '.' -or $merge -notmatch '^refs/heads/(.+)$') { throw '当前入口分支需要明确远程上游。' }
            $remote=Get-JobsConfig $Repository ('remote.'+$upstream+'.url')
            Update-JobsBranch $Repository $remote $Matches[1] $upstream
        } else {
            $targetBranch=''
            $super=(Invoke-JobsGit $Repository @('rev-parse','--show-superproject-working-tree') -AllowFailure -Quiet).Text
            if ($super) {
                foreach ($module in @(Get-JobsModules $super)) {
                    $path=Resolve-JobsChildPath $super $module.Path
                    if ([IO.Path]::GetFullPath($path) -eq [IO.Path]::GetFullPath($Repository)) { $targetBranch=$module.Branch; break }
                }
                if ($targetBranch -eq '.') {
                    $targetBranch=(Invoke-JobsGit $super @('symbolic-ref','--quiet','--short','HEAD') -Quiet).Text
                    if (-not $targetBranch) { throw '入口 branch=. 要求直接父仓位于明确分支。' }
                }
            }
            if (-not $targetBranch) { $targetBranch=Get-JobsRemoteBranch $Repository $remote }
            Update-JobsBranch $Repository $remote $targetBranch
        }
    }
    Sync-JobsModules $Repository $remote $Recursive $selected
    Write-JobsLog '同步完成；子仓保持本地跟踪分支，gitlink 差异留待审查，未提交或推送。'
}
# 回退菜单支持上一提交、tag 与 reflog；执行前保留恢复分支。
function Invoke-JobsReset {
    param([string]$Repository)
    if((Invoke-JobsGit $Repository @('diff','--cached','--name-only') -Quiet).Text){throw '暂存区有改动，请先处理后回退。'}
    $sourceState=@{};$targetState=@{};$modeState=@{};$previousSource=''
    while($true){
        $choice=Select-JobsFzfItems '回退来源' @('上一提交','tag','reflog') -State $sourceState
        if($choice.Action -cne 'selected'){return};$source=[string]$choice.Items[0]
        if($source -cne $previousSource){$targetState=@{};$modeState=@{};$previousSource=$source}
        $returnToSource=$false
        while($true){
            $target='HEAD^';$targetCount=0
            if($source -ceq 'tag'){$targets=@((Invoke-JobsGit $Repository @('tag','--sort=-version:refname') -Quiet).Lines)}
            elseif($source -ceq 'reflog'){$targets=@((Invoke-JobsGit $Repository @('reflog','--format=%H %gs','-n','100') -Quiet).Lines)}
            else{$targets=@()}
            if($source -cne '上一提交'){
                $targetCount=$targets.Count
                if($targetCount -eq 0){Write-JobsLog '当前来源没有可选择提交，返回来源菜单。';$returnToSource=$true;break}
                $item=Select-JobsFzfItems ('选择 '+$source) $targets -Child -State $targetState
                if($item.Action -ceq 'back'){$returnToSource=$true;break};if($item.Action -cne 'selected'){return}
                $target=[string]$item.Items[0];if($source -ceq 'reflog'){$target=($target -split ' ')[0]}
            }
            $sha=(Invoke-JobsGit $Repository @('rev-parse','--verify',($target+'^{commit}')) -Quiet).Text
            $mode=Select-JobsFzfItems '回退方式' @('soft（保留工作区和索引）','hard（丢弃工作区和索引）') -Child -State $modeState
            if($mode.Action -ceq 'back'){if($targetCount -gt 1){continue};$returnToSource=$true;break}
            if($mode.Action -cne 'selected'){return}
            $mode=[string]$mode.Items[0]
            Confirm-JobsYes "回退到 $sha；模式 $mode"
            $backup='jobs-before-reset-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N').Substring(0,8)
            [void](Invoke-JobsGit $Repository @('branch',$backup,'HEAD'))
            $flag='--soft';if($mode -like 'hard*'){$flag='--hard'}
            [void](Invoke-JobsGit $Repository @('reset',$flag,$sha))
            Write-JobsLog "原提交恢复分支：$backup；hard 不能靠分支恢复未提交文件。";return
        }
        if($returnToSource){continue}
    }
}
# 悬空对象恢复为分支或二进制文件，不直接合并所有对象造成连续冲突。
function Invoke-JobsRecover {
    param([string]$Repository)
    $objects=(Invoke-JobsGit $Repository @('fsck','--full','--no-reflogs','--unreachable') -Quiet).Lines
    $candidates=@($objects | Where-Object { $_ -match '^(dangling|unreachable) (commit|tree|blob) [0-9a-f]+$' })
    if ($candidates.Count -eq 0) { Write-JobsLog '未找到可恢复的悬空对象。'; return }
    $selected=Select-JobsItem '选择恢复对象' $candidates
    $parts=$selected -split ' '; $kind=$parts[1]; $sha=$parts[2]
    Confirm-JobsYes "恢复 $kind $sha 为新分支或 recovered 文件；不覆盖原文件、不自动合并。"
    if ($kind -in @('commit','tree')) {
        if ($kind -eq 'tree') { $sha=(Invoke-JobsGit $Repository @('commit-tree',$sha,'-m',('恢复 tree '+$sha)) -Quiet).Text }
        $name='recovered-'+$kind+'-'+$sha.Substring(0,12)
        [void](Invoke-JobsGit $Repository @('branch',$name,$sha)); Write-JobsLog "恢复分支：$name，可自行检查后合并。"
    } else {
        $folder=Join-Path $Repository 'recovered/blobs'; [void][IO.Directory]::CreateDirectory($folder)
        $file=Join-Path $folder ($sha+'.bin')
        if (Test-Path -LiteralPath $file) { throw "目标已存在：$file" }
        # cmd 原生重定向可能破坏路径；使用进程输出字节流保留原始 blob。
        $start=New-Object Diagnostics.ProcessStartInfo
        $start.FileName=(Get-Command git -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $start.WorkingDirectory=$Repository; $start.Arguments='cat-file blob '+$sha; $start.UseShellExecute=$false; $start.RedirectStandardOutput=$true; $start.RedirectStandardError=$true
        $process=[Diagnostics.Process]::Start($start); $stream=[IO.File]::Open($file,[IO.FileMode]::CreateNew)
        try { $process.StandardOutput.BaseStream.CopyTo($stream); $errors=$process.StandardError.ReadToEnd(); $process.WaitForExit(); if ($process.ExitCode -ne 0) { throw $errors } }
        finally { $stream.Dispose(); $process.Dispose() }
        Write-JobsLog "二进制对象已恢复：$file"
    }
}
# 批量提交按后代先父仓顺序，明确确认后才 add/commit，失败即停。
function Invoke-JobsBatchCommit {
    param([string]$Root)
    $repositories=@(Get-JobsRepositories $Root | Sort-Object Length -Descending)
    foreach ($repository in $repositories) { Write-JobsLog "提交范围：$repository" }
    if ($script:DryRun) { return }
    Confirm-JobsYes '批量暂存并提交以上仓库全部改动；不执行推送。'
    $message=Read-JobsEnterChoiceHost '提交说明（回车使用时间）'; if (-not $message) { $message='自动提交：'+(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') }
    foreach ($repository in $repositories) {
        if ((Invoke-JobsGit $repository @('status','--porcelain') -Quiet).Text) { [void](Invoke-JobsGit $repository @('add','--all')); [void](Invoke-JobsGit $repository @('commit','-m',$message)) }
        else { Write-JobsLog "无改动，跳过：$repository" }
    }
}
# 提交关键词按字面量匹配，展示选择提交详情。
function Invoke-JobsSearch {
    param([string]$Repository)
    $keyword=Read-JobsEnterChoiceHost '提交说明关键词'; if (-not $keyword) { throw '关键词不能为空。' }
    $items=@((Invoke-JobsGit $Repository @('log','--all','--fixed-strings',('--grep='+$keyword),'--format=%H %ad %s','--date=short') -Quiet).Lines)
    if ($items.Count -eq 0) { Write-JobsLog '没有匹配提交。'; return }
    $item=Select-JobsItem '选择提交' $items
    [void](Invoke-JobsGit $Repository @('show','--stat','--format=fuller',($item -split ' ')[0],'--'))
}
# 分支交点优先 fork-point，失败采用所有最近共同祖先。
function Invoke-JobsForkPoint {
    param([string]$Repository)
    $branches=@((Invoke-JobsGit $Repository @('for-each-ref','--format=%(refname)','refs/heads','refs/remotes') -Quiet).Lines)
    $leftState=@{};$rightState=@{};$oldLeft=''
    while($true){
        $choice=Select-JobsFzfItems '基线分支' $branches -State $leftState
        if($choice.Action -cne 'selected'){return};$left=[string]$choice.Items[0]
        if($oldLeft -cne $left){$rightState=@{};$oldLeft=$left}
        $choice=Select-JobsFzfItems '目标分支' $branches -Child:($branches.Count -gt 1) -State $rightState
        if($choice.Action -ceq 'back'){continue};if($choice.Action -cne 'selected'){return};$right=[string]$choice.Items[0];break
    }
    $point=Invoke-JobsGit $Repository @('merge-base','--fork-point',$left,$right) -AllowFailure -Quiet
    if($point.Code -ne 0){$point=Invoke-JobsGit $Repository @('merge-base','--all',$left,$right) -Quiet}
    foreach($sha in $point.Lines){[void](Invoke-JobsGit $Repository @('show','--no-patch','--format=fuller',$sha))}
}
# 从已登记子树移除运行态索引记录，同时保留真实文件。
function Invoke-JobsRuntimeCleanup {
    param([string]$Repository)
    $repositories=@($Repository)
    foreach ($module in @(Get-JobsModules $Repository)) { $child=Resolve-JobsChildPath $Repository $module.Path; if (Test-Path -LiteralPath (Join-Path $child '.git')) { $repositories+=$child } }
    $patterns=@('codex配置文件夹/','**/.codex/sessions/','**/.codex/.tmp/','**/plugins/cache/','**/tmp/arg0/','**/shell_snapshots/','**/session_index.jsonl','**/state_*.sqlite','**/state_*.sqlite-*','**/.codex/logs*.sqlite','**/.codex/logs*.sqlite-*')
    $plans=@()
    foreach ($repo in $repositories) {
        $files=@((Invoke-JobsGit $repo @('ls-files','-z') -Quiet).Text -split "`0" | Where-Object { $_ -match '(^|/)(codex配置文件夹|\.codex/(sessions|\.tmp)|plugins/cache|tmp/arg0|shell_snapshots)(/|$)|(^|/)(session_index\.jsonl|state_.*\.sqlite(?:-.*)?|logs.*\.sqlite(?:-.*)?)$' })
        $plans+=@{Repo=$repo;Files=$files}; Write-JobsLog "运行态计划：$repo；移除索引 $($files.Count) 项，真实文件保留。"
    }
    if ($script:DryRun) { return }
    Confirm-JobsYes '写入忽略规则，并从以上仓库索引移除匹配运行态文件；不提交、不删除文件。'
    foreach ($plan in $plans) {
        [void](Backup-JobsAssociation $plan.Repo)
        $ignore=Join-Path $plan.Repo '.gitignore'; $current=''; if (Test-Path -LiteralPath $ignore) { $current=[IO.File]::ReadAllText($ignore) }
        foreach ($pattern in $patterns) { if ($pattern -cnotin @($current -split '\r?\n')) { $current+="`n"+$pattern } }
        [IO.File]::WriteAllText($ignore,$current+"`n",(New-Object Text.UTF8Encoding($false)))
        foreach ($file in $plan.Files) { [void](Invoke-JobsGit $plan.Repo @('--literal-pathspecs','rm','--cached','--',$file)) }
    }
}
# 有效行数钩子使用 Git for Windows 自带 sh 启动 PowerShell，保留已有钩子。
function Install-JobsMarkdownHook {
    param([string]$Repository)
    $hook=(Invoke-JobsGit $Repository @('rev-parse','--git-path','hooks/pre-commit') -Quiet).Text
    if (-not [IO.Path]::IsPathRooted($hook)) { $hook=Join-Path $Repository $hook }
    if (Test-Path -LiteralPath $hook) { throw '已有 pre-commit 钩子，保留原文件；请先自行整合。' }
    Confirm-JobsYes '安装 pre-commit：更新含“当前总行数：0 行”的 Markdown 并仅重新暂存原本整文件暂存的文档；部分暂存停止。'
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $hook))
    $worker=Join-Path (Split-Path -Parent $hook) 'jobs-markdown-lines.ps1'
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'MarkdownLines.ps1/MarkdownLines.ps1') -Destination $worker -ErrorAction Stop
    [IO.File]::WriteAllText($hook,"#!/bin/sh`nexec powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File `"`$(dirname `"`$0`")/jobs-markdown-lines.ps1`"`n",(New-Object Text.UTF8Encoding($false)))
    Write-JobsLog "钩子已安装：$hook"
}
# Windows PowerShell 5.1 的原生调用会丢失空参数，统一按 Win32 规则保留空口令与路径。
function ConvertTo-JobsSshArgument {
    param([AllowEmptyString()][string]$Value)
    $value=[regex]::Replace($Value,'(\\*)"','$1$1\"')
    $value=[regex]::Replace($value,'(\\+)$','$1$1')
    return '"'+$value+'"'
}
# SSH 专用有界进程调用；输出只交调用方判定，不把私钥或认证响应写日志。
function Invoke-JobsSshProcess {
    param([string]$Program,[string[]]$Arguments,[int]$TimeoutMilliseconds=20000)
    $command=Get-Command $Program -CommandType Application -ErrorAction Stop | Select-Object -First 1
    $info=New-Object Diagnostics.ProcessStartInfo
    $info.FileName=$command.Source
    $info.Arguments=(@($Arguments | ForEach-Object { ConvertTo-JobsSshArgument $_ }) -join ' ')
    $info.UseShellExecute=$false
    $info.CreateNoWindow=$true
    $info.RedirectStandardInput=$true
    $info.RedirectStandardOutput=$true
    $info.RedirectStandardError=$true
    $info.StandardOutputEncoding=New-Object Text.UTF8Encoding($false)
    $info.StandardErrorEncoding=New-Object Text.UTF8Encoding($false)
    $info.EnvironmentVariables['GH_PROMPT_DISABLED']='1'
    # auth status 已显式指定主机；避免 GH_HOST 为未登录用户合成空账号 401。
    if ($Program -eq 'gh' -and $Arguments.Count -ge 2 -and $Arguments[0] -ceq 'auth' -and $Arguments[1] -ceq 'status') {
        $info.EnvironmentVariables.Remove('GH_HOST')
    }
    $info.EnvironmentVariables['GIT_TERMINAL_PROMPT']='0'
    $info.EnvironmentVariables['SSH_ASKPASS_REQUIRE']='never'
    $process=New-Object Diagnostics.Process
    $process.StartInfo=$info
    try {
        if (-not $process.Start()) { throw "$Program 无法启动。" }
        $process.StandardInput.Close()
        $outputTask=$process.StandardOutput.ReadToEndAsync()
        $errorTask=$process.StandardError.ReadToEndAsync()
        $timer=[Diagnostics.Stopwatch]::StartNew()
        while (-not $process.WaitForExit(100)) {
            if ($timer.ElapsedMilliseconds -ge $TimeoutMilliseconds) {
                $process.Kill()
                $process.WaitForExit()
                throw "$Program 超时，已停止本次调用。"
            }
        }
        $process.WaitForExit()
        return @{Code=$process.ExitCode;Text=$outputTask.Result;Error=$errorTask.Result}
    } finally { $process.Dispose() }
}
# 只为 SSH 入口检查 fzf，避免改变其它业务的选择器及依赖。
function Select-JobsSshAction {
    param([switch]$EmailMismatch)
    $command=Get-Command fzf -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $command) { throw '缺少 fzf。请先运行 winget install --id junegunn.fzf -e，重新打开终端后再试；官方来源：https://github.com/junegunn/fzf/releases' }
    $version=Invoke-JobsSshProcess $command.Source @('--version')
    $help=Invoke-JobsSshProcess $command.Source @('--help')
    if ($version.Code -ne 0 -or -not $version.Text.Trim() -or $help.Code -ne 0) { throw 'fzf 无法正常运行，请修复后重试。' }
    foreach ($flag in @('--height','--layout','--border','--header','--bind','--prompt','--no-sort')) {
        if (-not $help.Text.Contains($flag)) { throw "fzf 缺少 $flag，请更新后重试。" }
    }
    if ([Console]::IsInputRedirected) { throw '没有可交互终端，已停止密钥配置。' }
    $savedOptions=[Environment]::GetEnvironmentVariable('FZF_DEFAULT_OPTS','Process')
    $savedOptionsFile=[Environment]::GetEnvironmentVariable('FZF_DEFAULT_OPTS_FILE','Process')
    $savedOutputEncoding=$OutputEncoding
    $savedConsoleEncoding=[Console]::OutputEncoding
    try {
        $env:FZF_DEFAULT_OPTS=''
        $env:FZF_DEFAULT_OPTS_FILE=''
        $OutputEncoding=New-Object Text.UTF8Encoding($false)
        [Console]::OutputEncoding=New-Object Text.UTF8Encoding($false)
        $options=@('--height=50%','--layout=reverse','--border','--no-sort','--expect=left','--bind=up:up,down:down,tab:down,btab:up,esc:abort,ctrl-c:abort')
        if ($EmailMismatch) {
            $rows=@('← 返回邮箱输入','同步更新邮箱','重新生成密钥（保留原密钥）')
            $options+=@('--sync','--bind=load:pos(2)','--prompt=邮箱不一致 > ','--header=方向键 / Tab 选择；Enter 确认；← 返回邮箱；Esc / Ctrl+C 取消')
        } else {
            Write-JobsEnterChoiceText 'ED25519（推荐）：现代算法，密钥更短，签名通常更快，适合新环境。' -ForegroundColor Cyan
            Write-JobsEnterChoiceText 'RSA 4096：用于不支持 ED25519 的旧系统。' -ForegroundColor Cyan
            $rows=@('ED25519（推荐）','RSA 4096','打开 GitHub 公钥网页','打开 GitHub Token 网页','打开本机密钥文件夹')
            $options+=@('--prompt=密钥算法 > ','--header=方向键 / Tab 选择；Enter 确认；← 返回自述；Esc / Ctrl+C 取消')
        }
        $selected=@($rows | & $command.Source @options)
        $code=$LASTEXITCODE
    } finally {
        [Environment]::SetEnvironmentVariable('FZF_DEFAULT_OPTS',$savedOptions,'Process')
        [Environment]::SetEnvironmentVariable('FZF_DEFAULT_OPTS_FILE',$savedOptionsFile,'Process')
        $OutputEncoding=$savedOutputEncoding
        [Console]::OutputEncoding=$savedConsoleEncoding
    }
    if ($code -in @(0,1) -and $selected.Count -and $selected[0] -ceq 'left') { return 'Back' }
    if ($selected.Count -eq 2 -and $selected[0] -ceq '') { $selected = @($selected[1]) }
    if ($code -eq 130 -or $code -eq 1) {
        if ($EmailMismatch) { return 'Cancel' }
        throw '用户已取消，未配置密钥。'
    }
    if ($code -ne 0) { throw "fzf 失败（$code），未配置密钥。" }
    if ($selected.Count -ne 1 -or $selected[0] -cnotin $rows) { throw 'fzf 返回空选或无效结果，未配置密钥。' }
    if ($EmailMismatch -and $selected[0] -ceq $rows[0]) { return 'Back' }
    return $selected[0]
}
# 辅助入口执行后返回根菜单，只有实际算法选择才进入密钥业务。
function Select-JobsSshAlgorithm {
    while ($true) {
        $action=Select-JobsSshAction
        switch -CaseSensitive ($action) {
            'Back' { [void](Confirm-JobsSshCliIntro) }
            'ED25519（推荐）' { return 'ed25519' }
            'RSA 4096' { return 'rsa' }
            '打开 GitHub 公钥网页' { Start-Process 'https://github.com/settings/ssh/new' }
            '打开 GitHub Token 网页' { Start-Process 'https://github.com/settings/tokens' }
            '打开本机密钥文件夹' {
                $folder=Join-Path ([Environment]::GetFolderPath('UserProfile')) '.ssh'
                Test-JobsSshRegularPath $folder
                [void][IO.Directory]::CreateDirectory($folder)
                Start-Process explorer.exe -ArgumentList @($folder)
            }
            default { throw '算法选择异常，未配置密钥。' }
        }
    }
}
# 运行目录与密钥配置不跟随重解析点，避免把个人文件写到其它位置。
function Test-JobsSshRegularPath {
    param([string]$Path)
    if (Test-Path -LiteralPath $Path) {
        if ((Get-Item -LiteralPath $Path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "SSH 路径是重解析点，已停止：$Path" }
    }
}
# 仅解析一行 OpenSSH 公钥，保留完整备注供精确比较。
function ConvertFrom-JobsSshPublicLine {
    param([string]$Line)
    $line=$Line.TrimEnd([char[]]"`r`n")
    if ($line -cnotmatch '^(ssh-ed25519|ssh-rsa)[ \t]+([A-Za-z0-9+/]+={0,2})(?:[ \t]+([^\r\n]*))?$') { return }
    return [pscustomobject]@{Type=$Matches[1]; Identity=($Matches[1]+' '+$Matches[2]); Comment=[string]$Matches[3]}
}
# 只信任实际公钥类型、位数和私钥派生结果；旧版工具未返回的备注不能当作已匹配。
function Get-JobsSshPair {
    param([string]$Key,[ValidateSet('ed25519','rsa')][string]$Algorithm)
    Test-JobsSshRegularPath ($Key+'.pub')
    $public=ConvertFrom-JobsSshPublicLine ([IO.File]::ReadAllText($Key+'.pub'))
    if (-not $public) { throw "无法识别单行公钥：$Key.pub" }
    if ($public.Type -cne ('ssh-'+$Algorithm)) { return }
    $fingerprint=Invoke-JobsSshProcess 'ssh-keygen' @('-l','-E','sha256','-f',($Key+'.pub'))
    if ($fingerprint.Code -ne 0 -or $fingerprint.Text -cnotmatch '^(\d+)\s+(SHA256:[A-Za-z0-9+/]+)\s') { throw "无法核对公钥指纹：$Key.pub" }
    $sha=$Matches[2]
    if ($Algorithm -eq 'rsa' -and $Matches[1] -ne '4096') { return }
    Test-JobsSshRegularPath $Key
    $derived=Invoke-JobsSshProcess 'ssh-keygen' @('-y','-P','','-f',$Key)
    if ($derived.Code -ne 0) { throw "无法以空口令验证个人私钥，已停止：$Key" }
    $private=ConvertFrom-JobsSshPublicLine $derived.Text
    if (-not $private -or $private.Identity -cne $public.Identity) { throw "公私钥不配对，已停止：$Key" }
    return [pscustomobject]@{
        Key=$Key; Algorithm=$Algorithm; Identity=$public.Identity; Fingerprint=$sha
        PublicComment=$public.Comment; PrivateComment=$private.Comment
    }
}
# 只读取本工具托管块中的当前身份，用来排列多个同算法候选，不据此打开任意文件。
function Get-JobsSshPreferredPath {
    param([string]$Folder)
    $config=Join-Path $Folder 'config'
    Test-JobsSshRegularPath $config
    if (-not [IO.File]::Exists($config)) { return '' }
    $text=[IO.File]::ReadAllText($config)
    if ($text -cmatch '(?ms)^# BEGIN JOBS PERSONAL SSH\r?\n(.*?)^# END JOBS PERSONAL SSH\r?$' -and
        $Matches[1] -match '(?m)^[ \t]*IdentityFile[ \t]+"([^"\r\n]+)"[ \t]*\r?$') {
        return $Matches[1].Replace('%%','%').Replace('\','/').Replace('~/.ssh/',$Folder.Replace('\','/')+'/')
    }
    return ''
}
# 仅处理本工具两种命名、摘要后缀与历史 id_rsa_personal。实际算法看公钥，不信文件名。
function Find-JobsSshKey {
    param([string]$Folder,[ValidateSet('ed25519','rsa')][string]$Algorithm,[string]$Email,[switch]$Details)
    Test-JobsSshRegularPath $Folder
    if (-not [IO.Directory]::Exists($Folder)) { return }
    $preferred=Get-JobsSshPreferredPath $Folder
    $best=$null
    $bestRank=100
    $failure=''
    $pattern='^id_(?:ed25519|rsa)_personal(?:_(?:[0-9a-f]{12}(?:_[1-9][0-9]*)?|(?:[0-9a-f]{10}|[0-9]{1,10})_[1-9][0-9]*))?\.pub$'
    foreach ($file in @(Get-ChildItem -LiteralPath $Folder -Filter 'id_*_personal*.pub' -File -Force -ErrorAction Stop | Sort-Object Name)) {
        if ($file.Name -cnotmatch $pattern) { continue }
        $key=$file.FullName.Substring(0,$file.FullName.Length-4)
        try { $pair=Get-JobsSshPair $key $Algorithm }
        catch { $failure=$_.Exception.Message; continue }
        if (-not $pair) { continue }
        $rank=2
        if ($key.Replace('\','/') -ieq $preferred) { $rank=0 }
        elseif ($file.Name -ceq ('id_'+$Algorithm+'_personal.pub')) { $rank=1 }
        if ($pair.PublicComment -cne $Email) { $rank+=4 }
        if ($pair.PrivateComment -cne $Email) { $rank+=4 }
        if ($rank -lt $bestRank) { $best=$pair; $bestRank=$rank }
    }
    if (-not $best -and $failure) { throw $failure }
    if ($Details) { return $best }
    if ($best -and $bestRank -lt 4) { return $best.Key }
    return ''
}
# 新私钥只给当前 Windows 用户访问权限，不修改已有密钥的 ACL。
function Protect-JobsSshPrivateKey {
    param([string]$Key)
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $result=Invoke-JobsSshProcess 'icacls.exe' @($Key,'/inheritance:r','/grant:r',('*'+$sid+':(F)'))
    if ($result.Code -ne 0) { throw "无法保护新私钥权限，已停止：$Key" }
}
# 根据所选算法分配个人密钥名，重名时追加邮箱摘要与序号，不覆盖现存内容。
function New-JobsSshKey {
    param([string]$Folder,[string]$Algorithm,[string]$Email)
    [void][IO.Directory]::CreateDirectory($Folder)
    $base=Join-Path $Folder ('id_'+$Algorithm+'_personal')
    $key=$base
    $hash=[Security.Cryptography.SHA256]::Create()
    try { $suffix=([BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($Email)))).Replace('-','').Substring(0,12).ToLowerInvariant() } finally { $hash.Dispose() }
    $index=0
    while ((Test-Path -LiteralPath $key) -or (Test-Path -LiteralPath ($key+'.pub'))) {
        $index++
        $key=$base+'_'+$suffix
        if ($index -gt 1) { $key+='_'+$index }
    }
    # 在受保护的临时目录生成，发布时两个目标都必须未被占用。
    $work=Join-Path $Folder ('.jobs-ssh-'+[guid]::NewGuid().ToString('N'))
    $fresh=Join-Path $work 'key'
    [void](New-Item -ItemType Directory -Path $work -ErrorAction Stop)
    try {
        Protect-JobsSshWorkDirectory $work
        $arguments=@('-q','-t',$Algorithm,'-C',$Email,'-f',$fresh,'-N','')
        if ($Algorithm -eq 'rsa') { $arguments+=@('-b','4096') }
        $result=Invoke-JobsSshProcess 'ssh-keygen' $arguments
        if ($result.Code -ne 0) { throw 'ssh-keygen 未完成，现有密钥保留。' }
        Protect-JobsSshPrivateKey $fresh
        $newPair=Get-JobsSshPair $fresh $Algorithm
        if (-not $newPair -or $newPair.PrivateComment -cne $Email -or $newPair.PublicComment -cne $Email) {
            throw '新密钥备注未通过核验，请检查 OpenSSH 版本。'
        }
        [IO.File]::Move($fresh+'.pub',$key+'.pub')
        try { [IO.File]::Move($fresh,$key) }
        catch {
            Write-JobsSshLog "目标私钥已被占用或不可写，未覆盖原件。新公钥仍在 $key.pub，请核对。"
            throw
        }
    } finally {
        try {
            [IO.File]::Delete($fresh)
            [IO.File]::Delete($fresh+'.pub')
            [IO.Directory]::Delete($work)
        } catch { Write-JobsSshLog "警告：临时目录未能清理，请检查 $work。" }
    }
    Write-JobsSshLog "已生成个人密钥（空口令）：$key"
    return $key
}
# 在密钥目录独占创建说明；既有任意同名项都保留，写失败不阻断 SSH 配置。
function Write-JobsSshReadme {
    param([string]$Folder,[string]$Key)
    $readme=Join-Path $Folder 'README.md'
    if ($null -ne (Get-Item -LiteralPath $readme -Force -ErrorAction SilentlyContinue)) {
        Write-JobsSshLog '密钥目录 README.md 已被占用，原内容保持不变，跳过生成。'
        return
    }
    $text=@'
# 🔑Jobs GitHub SSH 密钥目录说明

![Jobs出品，必属精品](https://picsum.photos/1500/400)

[toc]

---

## 🔥 <span id="前言">前言</span>

本目录属于当前系统用户，用于保存 SSH 密钥、连接配置和已信任主机记录。本说明由 Jobs SSH 配置工具首次生成；已有 README.md 或任意同名项时保留并跳过，不覆盖、不追加、不更新。

本轮实际私钥文件名：`__JOBS_SSH_KEY__`；对应公钥文件名：`__JOBS_SSH_KEY__.pub`。这里只说明文件用途，不包含私钥正文、Token 或密码。

## 一、<span id="ssh-files">目录中的文件</span> <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a>

| 文件 | 作用与使用方式 |
| --- | --- |
| `config` | OpenSSH 客户端连接配置，保存 Host、User、IdentityFile 等选项，决定访问 GitHub 时使用哪把私钥。 |
| `id_ed25519_personal` | ED25519 个人私钥，必须仅由本人妥善保管，不能上传到 GitHub、代码仓库、聊天或公开网盘。 |
| `id_ed25519_personal.pub` | 上述私钥对应的公钥，可复制到 [GitHub SSH 公钥设置](https://github.com/settings/ssh/new)；上传的是完整公钥行。 |
| `id_rsa_personal` / `id_rsa_personal.pub` | 选择 RSA 4096 时的私钥与公钥，分别遵循相同的保管与登记规则。 |
| `known_hosts` | 保存已验证的远端服务器主机公钥，用于识别服务器、防止连接到冒充主机；它不是你的个人公钥清单。 |
| `README.md` | 本说明文件，仅解释目录用途，不参与 SSH 认证。 |

同算法和邮箱匹配的个人密钥可以复用。公钥、私钥或已加载的 agent 备注与邮箱不符时，可选择保留指纹并同步备注，也可保留原文件并另建密钥。新密钥遇到同名文件时追加邮箱摘要和必要序号，例如 `id_ed25519_personal_摘要_2`，其公钥始终为同名文件追加 `.pub`。以本轮实际文件名和 `config` 中的 IdentityFile 为准，不要根据示例改名。旧密钥、配置备份及其它账户文件也可能存在，本表不代表目录中只允许这些文件。

## 二、<span id="ssh-safety">公私钥区别与安全保管</span> <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a>

- 私钥用于证明你的身份，文件没有 `.pub` 后缀；公钥用于让 GitHub 识别对应私钥，文件带 `.pub` 后缀。两者必须配对，文件名不是 GitHub 账号。
- 新建密钥使用空口令，应保护本机登录权限、磁盘与离线备份。只公开公钥，不分享私钥、Token 或密码；私钥泄漏时应立即在 GitHub 删除对应公钥并更换密钥。
- 不要删除或盲目替换 `known_hosts` 来绕过主机指纹警告，应先通过官方来源核实主机变更。
- 此说明不会证明公钥已在 GitHub 登记。密钥文件存在、本机配置成功与 GitHub 认证通过是不同阶段。

## 三、<span id="ssh-test">添加公钥后测试</span> <a href="#前言" style="font-size:17px; color:green;"><b>🔼</b></a> <a href="#🔚" style="font-size:17px; color:green;"><b>🔽</b></a>

- 登录正确的 GitHub 账号，打开 [新增 SSH 公钥](https://github.com/settings/ssh/new)，类型选 Authentication Key，粘贴对应 `.pub` 文件的完整公钥并保存；不要粘贴私钥正文。
- GUI 使用“测试 SSH 连接”按钮；终端脚本可用相同邮箱与算法重新运行，会优先复用匹配的密钥，再测试连接。不要为重复测试删除已有密钥。
- 终端可运行 `ssh -T git@github.com` 检查当前 SSH 配置；工具内测试会强制使用本轮私钥。首次连接须核对官方主机指纹，不能盲目信任未知主机。
- 成功时 GitHub 返回 `Hi 用户名! You've successfully authenticated`，并说明不提供 Shell 访问；该成功响应的退出码通常是 1。`Permission denied (publickey)` 表示尚未认证成功，应核对公钥登记账号、实际使用的私钥及网络。

<a id="🔚" href="#前言" style="font-size:17px; color:green; font-weight:bold;">我是有底线的➤点我回到首页</a>
'@
    $text=$text.Replace('__JOBS_SSH_KEY__',[IO.Path]::GetFileName($Key))
    $stream=$null
    $created=$false
    try {
        $stream=[IO.File]::Open($readme,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::Read)
        $created=$true
        $bytes=(New-Object Text.UTF8Encoding($false)).GetBytes($text+"`r`n")
        $stream.Write($bytes,0,$bytes.Length)
        $stream.Flush()
        Write-JobsSshLog '已在密钥目录生成 README.md 文件用途说明。'
    } catch {
        if (-not $created -and $null -ne (Get-Item -LiteralPath $readme -Force -ErrorAction SilentlyContinue)) {
            Write-JobsSshLog '密钥目录 README.md 已被占用，保留先到的文件，跳过生成。'
        } else {
            Write-JobsSshLog '提示：无法创建或写入密钥目录 README.md；密钥与 SSH 配置流程继续。'
        }
    } finally { if ($null -ne $stream) { $stream.Dispose() } }
}
# 托管块置前保证本次 IdentityFile 优先；保留原正文，已有配置先完整备份。
function Set-JobsSshConfiguration {
    param([string]$Folder,[string]$Key)
    $config=Join-Path $Folder 'config'
    Test-JobsSshRegularPath $config
    $text=''; if (Test-Path -LiteralPath $config) { $text=[IO.File]::ReadAllText($config) }
    $begin='# BEGIN JOBS PERSONAL SSH'
    $end='# END JOBS PERSONAL SSH'
    $beginCount=([regex]::Matches($text,'(?m)^# BEGIN JOBS PERSONAL SSH\r?$')).Count
    $endCount=([regex]::Matches($text,'(?m)^# END JOBS PERSONAL SSH\r?$')).Count
    if ($beginCount -ne $endCount -or $beginCount -gt 1) { throw 'SSH config 托管标记异常，原配置未改动。' }
    $remaining=$text
    if ($beginCount -eq 1) {
        $pattern='(?ms)^# BEGIN JOBS PERSONAL SSH\r?\n.*?^# END JOBS PERSONAL SSH(?:\r?\n|$)'
        if ($remaining -notmatch $pattern) { throw 'SSH config 托管块不完整，原配置未改动。' }
        $remaining=[regex]::Replace($remaining,$pattern,'')
    }
    $identity=$Key.Replace('\','/').Replace('%','%%')
    if ($identity -match '[\r\n"]') { throw '密钥路径不能安全写入 SSH config。' }
    $block=$begin+"`r`nHost github.com github-personal`r`n  HostName github.com`r`n  User git`r`n  IdentitiesOnly yes`r`n  IdentityFile `""+$identity+"`"`r`n"+"Host *`r`n"+$end+"`r`n"
    $updated=$block+$remaining
    if ($updated -ceq $text) { Write-JobsSshLog 'SSH config 已匹配本次私钥。'; return }
    if (Test-Path -LiteralPath $config) {
        $backup=$config+'.backup-'+[guid]::NewGuid().ToString('N')
        Copy-Item -LiteralPath $config -Destination $backup -ErrorAction Stop
        Write-JobsSshLog "SSH config 备份：$backup"
    }
    [IO.File]::WriteAllText($config,$updated,(New-Object Text.UTF8Encoding($false)))
    Write-JobsSshLog "已配置 github.com / github-personal 的 IdentityFile：$Key"
}
# agent 只按这把公钥的完整类型、数据和 SHA256 指纹识别，忽略其它身份及证书。
function Get-JobsSshAgentState {
    param($Pair)
    $state=[pscustomobject]@{Available=$false; Loaded=$false; Comment=''}
    if (-not (Get-Command ssh-add -CommandType Application -ErrorAction SilentlyContinue)) { return $state }
    $list=Invoke-JobsSshProcess 'ssh-add' @('-L')
    if ($list.Code -eq 2 -or ($list.Code -eq 1 -and $list.Error -match 'Error connecting to agent|Could not open a connection')) { return $state }
    $state.Available=$true
    if ($list.Code -eq 1 -and ($list.Text+$list.Error) -match 'agent has no identities') { return $state }
    if ($list.Code -ne 0) { throw '无法确认 ssh-agent 的身份列表，未把查询失败当作没有密钥。' }
    foreach ($line in ($list.Text -split '[\r\n]+')) {
        $entry=ConvertFrom-JobsSshPublicLine $line
        if (-not $entry -or $entry.Identity -cne $Pair.Identity) { continue }
        $fingerprints=Invoke-JobsSshProcess 'ssh-add' @('-l','-E','sha256')
        $pattern='(?m)^\d+[ \t]+'+[regex]::Escape($Pair.Fingerprint)+'[ \t]+'
        if ($fingerprints.Code -ne 0 -or $fingerprints.Text -cnotmatch $pattern) { throw 'ssh-agent 的公钥与指纹清单不一致，已停止。' }
        $state.Loaded=$true
        $state.Comment=$entry.Comment
        break
    }
    return $state
}
# 只重载已确认的单个身份，不清空 agent，不改变 Windows 服务设置。
function Add-JobsSshAgentKey {
    param([string]$Key,$Pair,[string]$Email,$Before,[switch]$Refresh)
    if (-not $Before.Available) {
        Write-JobsSshLog '待完成：ssh-agent 不可用或缺少 ssh-add，未加载或核验缓存。已核对本地密钥，OpenSSH 可直接使用 IdentityFile。'
        return $false
    }
    $current=Get-JobsSshAgentState $Pair
    if (-not $current.Available) { throw 'ssh-agent 在配置过程中断开，未能完成缓存核验。' }
    if ($current.Loaded -and $current.Comment -ceq $Email) {
        Write-JobsSshLog "ssh-agent 已匹配本次邮箱和指纹 $($Pair.Fingerprint)。"
        return $true
    }
    if ($current.Loaded) {
        if (-not $Refresh -or -not $Before.Loaded -or $current.Comment -cne $Before.Comment) {
            throw 'ssh-agent 身份已变化，请重新核对本次密钥。'
        }
        $removed=Invoke-JobsSshProcess 'ssh-add' @('-k','-d',($Key+'.pub'))
        if ($removed.Code -ne 0) { throw 'ssh-agent 拒绝移除本次密钥的旧缓存。' }
    }
    $added=Invoke-JobsSshProcess 'ssh-add' @('-k',$Key)
    if ($added.Code -ne 0) { throw 'ssh-agent 未能加载本次密钥。' }
    $after=Get-JobsSshAgentState $Pair
    if (-not $after.Loaded -or $after.Comment -cne $Email) { throw 'ssh-agent 重读的备注或指纹未通过核验。' }
    Write-JobsSshLog "ssh-agent 已加载并核对本次邮箱和指纹 $($Pair.Fingerprint)。"
    return $true
}
# 同步失败时只恢复刚才操作的身份，不覆盖操作期间由其它程序改过的备注。
function Restore-JobsSshAgentKey {
    param($Pair,$Before,[string]$Email,[string]$Backup)
    $current=Get-JobsSshAgentState $Pair
    if (-not $current.Available) { throw 'agent 已断开' }
    if ($current.Loaded -eq $Before.Loaded -and $current.Comment -ceq $Before.Comment) { return }
    if ($current.Loaded) {
        if ($current.Comment -cne $Email) { throw 'agent 备注已变化' }
        $removed=Invoke-JobsSshProcess 'ssh-add' @('-k','-d',($Pair.Key+'.pub'))
        if ($removed.Code -ne 0) { throw '无法撤回本次加载' }
    }
    if ($Before.Loaded) {
        $restoreKey=$Pair.Key
        # 旧缓存有可能与原文件的备注本来就不同，恢复时也不能改写原文件。
        if ($Before.Comment -cne $Pair.PrivateComment -and $Before.Comment -match '^[^\s@\p{Cc}\p{Cf}]+@[^\s@\p{Cc}\p{Cf}]+$') {
            $restoreKey=$Backup+'.agent'
            [IO.File]::Copy($Backup,$restoreKey)
            $change=Invoke-JobsSshProcess 'ssh-keygen' @('-q','-c','-P','','-C',$Before.Comment,'-f',$restoreKey)
            if ($change.Code -ne 0) { $restoreKey=$Pair.Key }
        }
        $restored=Invoke-JobsSshProcess 'ssh-add' @('-k',$restoreKey)
        if ($restored.Code -ne 0) { throw '无法恢复原身份' }
    }
    $check=Get-JobsSshAgentState $Pair
    if (-not $check.Available -or $check.Loaded -ne $Before.Loaded -or $check.Comment -cne $Before.Comment) { throw '无法验证 agent 恢复结果' }
}
# 只允许同步当前密钥及成对的 Sourcetree 硬链接，避免修改其它路径共享的文件。
function Assert-JobsSshKeyLinks {
    param([string]$Key)
    Initialize-JobsSshFileLinkApi
    $count=[Jobs.SshFileLinks]::LinkCount($Key)
    if ($count -ne [Jobs.SshFileLinks]::LinkCount($Key+'.pub')) { throw '公私钥硬链接数不一致，已停止。' }
    if ($count -eq 1) { return }
    $folder=Split-Path -Parent $Key
    $privateId=Get-JobsSshFileIdentity $Key
    $publicId=Get-JobsSshFileIdentity ($Key+'.pub')
    $known=1
    foreach ($alias in @(Get-ChildItem -LiteralPath $folder -Filter '*-GitHub.pub' -File -Force)) {
        if ($alias.Name -cnotmatch '^[A-Za-z0-9][A-Za-z0-9-]{0,38}-GitHub\.pub$' -or ($alias.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
        if ((Get-JobsSshFileIdentity $alias.FullName) -cne $publicId) { continue }
        $other=$alias.FullName.Substring(0,$alias.FullName.Length-4)
        if ((Get-JobsSshFileIdentity $other) -ceq $privateId) { $known++ }
    }
    if ($known -ne $count) { throw '发现其它硬链接，未授权修改共享文件。' }
}
# 副本落盘前先将临时目录及继承权限限定为当前用户。
function Protect-JobsSshWorkDirectory {
    param([string]$Folder)
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $acl=Invoke-JobsSshProcess 'icacls.exe' @($Folder,'/inheritance:r','/grant:r',('*'+$sid+':(OI)(CI)(F)'))
    if ($acl.Code -ne 0) { throw '无法保护临时密钥目录，未写入密钥。' }
}
# 验证暂存或写回结果仍是原公钥且两个备注均已更新。
function Assert-JobsSshPairEmail {
    param($Original,[string]$Key,[string]$Email)
    $pair=Get-JobsSshPair $Key $Original.Algorithm
    if (-not $pair -or $pair.Identity -cne $Original.Identity -or $pair.Fingerprint -cne $Original.Fingerprint -or
        $pair.PublicComment -cne $Email -or $pair.PrivateComment -cne $Email) {
        throw '公私钥备注或 SHA256 指纹未通过核验，请检查 OpenSSH 是否支持私钥备注读写。'
    }
}
# 在两个文件均独占打开且仍匹配预期快照时原位更新，保留原 ACL 和 Sourcetree 文件身份。
function Set-JobsSshPairContents {
    param([string]$Key,[string]$Expected,[string]$Source)
    Assert-JobsSshKeyLinks $Key
    $handles=@()
    $hash=[Security.Cryptography.SHA256]::Create()
    try {
        foreach ($extension in @('','.pub')) {
            $path=$Key+$extension
            Test-JobsSshRegularPath $path
            $file=[IO.File]::Open($path,'Open','ReadWrite','None')
            $handles+=@{File=$file;Extension=$extension}
            $actual=[BitConverter]::ToString($hash.ComputeHash($file)).Replace('-','')
            if ($actual -cne (Get-FileHash -LiteralPath ($Expected+$extension) -Algorithm SHA256).Hash) { throw '确认后文件发生变化，已停止写入。' }
        }
        $done=$false
        try {
            foreach ($item in $handles) {
                $stream=[IO.File]::OpenRead($Source+$item.Extension)
                try {
                    $item.File.Position=0
                    $stream.CopyTo($item.File)
                    $item.File.SetLength($stream.Length)
                    $item.File.Flush($true)
                } finally { $stream.Dispose() }
            }
            $done=$true
        } finally {
            if (-not $done) {
                foreach ($item in $handles) {
                    $stream=[IO.File]::OpenRead($Expected+$item.Extension)
                    try {
                        $item.File.Position=0
                        $stream.CopyTo($item.File)
                        $item.File.SetLength($stream.Length)
                        $item.File.Flush($true)
                    } finally { $stream.Dispose() }
                }
            }
        }
    } finally {
        foreach ($item in $handles) { $item.File.Dispose() }
        $hash.Dispose()
    }
}
# 先验证受保护的副本，再同步原文件及缓存。失败时不生成其他密钥、不继续远端登记。
function Update-JobsSshKeyEmail {
    param($Pair,[string]$Email,$Agent)
    $key=$Pair.Key
    $work=Join-Path (Split-Path -Parent $key) ('.jobs-ssh-'+[guid]::NewGuid().ToString('N'))
    $old=Join-Path $work 'original'
    $next=Join-Path $work 'updated'
    $writeStarted=$false
    $applied=$false
    $agentStarted=$false
    $complete=$false
    $preserve=$false
    [void](New-Item -ItemType Directory -Path $work -ErrorAction Stop)
    try {
        Protect-JobsSshWorkDirectory $work
        foreach ($ext in @('','.pub')) {
            Test-JobsSshRegularPath ($key+$ext)
            [IO.File]::Copy($key+$ext,$old+$ext)
        }
        Protect-JobsSshPrivateKey $old
        $original=Get-JobsSshPair $old $Pair.Algorithm
        if (-not $original -or $original.Identity -cne $Pair.Identity -or $original.Fingerprint -cne $Pair.Fingerprint -or
            $original.PublicComment -cne $Pair.PublicComment -or $original.PrivateComment -cne $Pair.PrivateComment) {
            throw '显示清单后密钥或备注已变化，已停止同步。'
        }
        if ($Pair.PrivateComment -cne $Email -or $Pair.PublicComment -cne $Email) {
            [IO.File]::Copy($old,$next)
            if ($Pair.PrivateComment -cne $Email) {
                $change=Invoke-JobsSshProcess 'ssh-keygen' @('-q','-c','-P','','-C',$Email,'-f',$next)
                if ($change.Code -ne 0) { throw 'OpenSSH 无法更新私钥备注，原件未变更。' }
            }
            [IO.File]::WriteAllText($next+'.pub',$Pair.Identity+' '+$Email+"`n",(New-Object Text.UTF8Encoding($false)))
            Assert-JobsSshPairEmail $Pair $next $Email
            $writeStarted=$true
            Set-JobsSshPairContents $key $old $next
            $applied=$true
        }
        Assert-JobsSshPairEmail $Pair $key $Email
        $agentStarted=$Agent.Available
        $loaded=Add-JobsSshAgentKey $key $Pair $Email $Agent -Refresh
        $complete=$true
        Write-JobsSshLog "本地公私钥邮箱已同步，原指纹保持 $($Pair.Fingerprint)。"
        return $loaded
    } finally {
        if (-not $complete) {
            if ($applied) {
                try { Set-JobsSshPairContents $key $next $old }
                catch { $preserve=$true }
            }
            if ($writeStarted) {
                try {
                    foreach ($ext in @('','.pub')) {
                        Test-JobsSshRegularPath ($key+$ext)
                        if ((Get-FileHash -LiteralPath ($old+$ext)).Hash -cne (Get-FileHash -LiteralPath ($key+$ext)).Hash) { $preserve=$true }
                    }
                } catch { $preserve=$true }
            }
            if ($agentStarted -and -not $preserve) {
                try { Restore-JobsSshAgentKey $Pair $Agent $Email $old }
                catch { Write-JobsSshLog '警告：未能核验 ssh-agent 原缓存，请手动检查该指纹的加载状态。' }
            }
        }
        if ($preserve) { Write-JobsSshLog "警告：回滚未完整完成，原件备份保留在 $work，请核对后处理。" }
        else {
            try {
                foreach ($path in @($old,($old+'.pub'),($old+'.agent'),($old+'.agent.pub'),$next,($next+'.pub'))) { [IO.File]::Delete($path) }
                [IO.Directory]::Delete($work)
            } catch { Write-JobsSshLog "警告：临时密钥目录未能清理，请检查 $work。" }
        }
    }
}
# 只分析活跃账号的结构化状态，授权响应和令牌不进入日志。
function Get-JobsSshGithubAuthState {
    try {
        $result=Invoke-JobsSshProcess 'gh' @('auth','status','--active','--hostname','github.com','--json','hosts')
    } catch {
        if ($_.Exception.Message -match '超时|timeout|timed out') { return 'timeout' }
        return 'check_failed'
    }
    try {
        $response=$result.Text | ConvertFrom-Json -ErrorAction Stop
        if ($null -eq $response.hosts -or $response.hosts -isnot [pscustomobject]) { return 'check_failed' }
        $properties=@($response.hosts.PSObject.Properties)
        $hostProperty=$properties | Where-Object { $_.Name -ceq 'github.com' } | Select-Object -First 1
        if (-not $hostProperty) {
            if ($properties.Count -eq 0 -and $result.Code -in @(0,1)) { return 'not_logged_in' }
            return 'check_failed'
        }
        if ($hostProperty.Value -isnot [array]) { return 'check_failed' }
        $accounts=@($hostProperty.Value)
        if ($accounts.Count -eq 0 -and $result.Code -in @(0,1)) { return 'not_logged_in' }
        if ($result.Code -ne 0) { return 'check_failed' }
        $active=@($accounts | Where-Object { $_.active -is [bool] -and $_.active })
        if ($active.Count -ne 1) { return 'check_failed' }
        if ($active[0].state -ceq 'success') { return 'ready' }
        if ($active[0].state -ceq 'timeout') { return 'timeout' }
        if ($active[0].state -cne 'error' -or $active[0].error -isnot [string]) { return 'check_failed' }
        $diagnostic=$active[0].error
        if ($diagnostic -match '(?i)HTTP[ :]+401\b') { return 'invalid' }
        if ($diagnostic -match '(?i)HTTP[ :]+403\b') { return 'forbidden' }
        if ($diagnostic -match '(?i)timeout|timed out|connection|resolve|network|certificate|tls|dial tcp|no such host') { return 'network' }
        return 'check_failed'
    } catch { return 'check_failed' }
}
# 所有提示均为本地固定文本，不能回显原始授权响应。
function Get-JobsSshGithubAuthFailure {
    param([string]$State)
    switch -CaseSensitive ($State) {
        'not_logged_in' { return 'gh 已安装，但尚未登录 github.com。请运行 gh auth login --hostname github.com，或在公钥网页添加。' }
        'invalid' { return 'gh 已安装，但当前 GitHub 登录凭据被拒绝（HTTP 401）。请重新登录授权，或在公钥网页添加；无需重新生成本地密钥。' }
        'forbidden' { return 'gh 已安装，但 GitHub 拒绝授权检查请求（HTTP 403）。请检查授权与访问限制，或在公钥网页添加。' }
        'timeout' { return 'gh 已安装，但登录状态检测超时，未判断凭据是否有效。请检查网络后重试，或在公钥网页添加。' }
        'network' { return 'gh 已安装，但网络或证书问题导致登录状态检测失败，未判断凭据是否有效。请检查网络后重试。' }
        default { return 'gh 已安装，但无法确认登录状态。请检查 gh 版本及网络后重试，或在公钥网页添加；未将检测失败判定为授权失效。' }
    }
}
# 仅在已登录账号的已验证邮箱匹配时自动登记，缺认证或权限时交官方页面兜底。
function Register-JobsSshPublicKey {
    param([string]$Key,[string]$Email)
    $public=[IO.File]::ReadAllText($Key+'.pub').Trim()
    try { Set-Clipboard -Value $public; Write-JobsSshLog '公钥已复制到剪贴板。' } catch { Write-JobsSshLog "提示：剪贴板不可用，公钥文件：$Key.pub" }
    $registered=$false
    $failure='未检测到 GitHub CLI（gh）。可安装 gh 后授权，或在 GitHub 公钥网页添加。'
    if (Get-Command gh -CommandType Application -ErrorAction SilentlyContinue) {
        try {
            $authState=Get-JobsSshGithubAuthState
            if ($authState -cne 'ready') { throw (Get-JobsSshGithubAuthFailure $authState) }
            $account=Invoke-JobsSshProcess 'gh' @('api','--hostname','github.com','user','--jq','.login')
            $emails=Invoke-JobsSshProcess 'gh' @('api','--hostname','github.com','user/emails','--paginate','--jq','.[] | select(.verified) | .email')
            if ($account.Code -ne 0 -or $emails.Code -ne 0) { throw 'GitHub 登录或邮箱读取权限不可用。' }
            $login=$account.Text.Trim()
            if ($login -notmatch '^[A-Za-z0-9][A-Za-z0-9-]*$') { throw 'GitHub 当前账号无法验证。' }
            $verified=@(($emails.Text -split '[\r\n]+') | Where-Object { $_ -ieq $Email })
            if ($verified.Count -eq 0) { throw '邮箱不属于当前 GitHub CLI 账号的已验证邮箱，未向该账号登记。' }
            Write-JobsSshLog ('GitHub 登记账号：'+$login)
            $keys=Invoke-JobsSshProcess 'gh' @('api','--hostname','github.com','user/keys','--paginate','--jq','.[].key')
            if ($keys.Code -ne 0) { throw '当前账号缺少公钥管理权限。' }
            $parts=@($public -split '\s+',3)
            $keyValue=$parts[0]+' '+$parts[1]
            $existing=@(($keys.Text -split '[\r\n]+') | Where-Object { $fields=@($_ -split '\s+',3); $fields.Count -ge 2 -and (($fields[0..1] -join ' ') -ceq $keyValue) })
            if ($existing.Count -eq 0) {
                $title='Jobs personal '+[Environment]::MachineName+' '+[IO.Path]::GetFileName($Key)
                $added=Invoke-JobsSshProcess 'gh' @('api','--hostname','github.com','--method','POST','user/keys','-f',('title='+$title),'-f',('key='+$public))
                if ($added.Code -ne 0) { throw 'GitHub 拒绝登记公钥；请检查认证、admin:public_key 权限或公钥归属。' }
                $record=$added.Text | ConvertFrom-Json
                if (-not $record.id -or -not $record.key -or ((@($record.key -split '\s+',3)[0..1] -join ' ') -cne $keyValue)) { throw 'GitHub 返回结果无法验证，未标记登记成功。' }
                Write-JobsSshLog '公钥已自动登记到匹配邮箱的 GitHub 账号。'
            } else { Write-JobsSshLog '当前 GitHub 账号已登记本次公钥，无需重复添加。' }
            $registered=$true
        } catch { $failure=$_.Exception.Message }
    }
    if (-not $registered) {
        Write-JobsSshLog ('待完成：公钥未自动登记。'+$failure)
        Write-JobsSshLog '请在 GitHub 官方页面登录相应账号并粘贴公钥：https://github.com/settings/ssh/new'
        try { Start-Process 'https://github.com/settings/ssh/new' } catch { Write-JobsSshLog '提示：无法打开浏览器，请使用上方官方地址。' }
    }
    return $registered
}
# 仅通过 GitHub 官方 HTTPS 元数据准备首次主机密钥，已有条目不自动替换。
function Initialize-JobsSshKnownHosts {
    param([string]$Folder)
    $known=Join-Path $Folder 'known_hosts'
    Test-JobsSshRegularPath $known
    if (Test-Path -LiteralPath $known) {
        $found=Invoke-JobsSshProcess 'ssh-keygen' @('-F','github.com','-f',$known)
        if ($found.Code -eq 0) { Write-JobsSshLog '保留已有 GitHub known_hosts 条目；连接时继续严格校验。'; return $true }
        if ($found.Code -ne 1) { Write-JobsSshLog '待完成：无法检查 known_hosts，保留原文件。'; return $false }
    }
    $source='https://api.github.com/meta'
    Write-JobsSshLog "主机密钥来源：GitHub 官方 HTTPS $source → $known"
    $savedProtocol=[Net.ServicePointManager]::SecurityProtocol
    try {
        [Net.ServicePointManager]::SecurityProtocol=$savedProtocol -bor [Net.SecurityProtocolType]::Tls12
        $response=Invoke-WebRequest -Uri $source -UseBasicParsing -TimeoutSec 15 -Headers @{'User-Agent'='Jobs-Personal-SSH';Accept='application/vnd.github+json'}
        $metadata=$response.Content | ConvertFrom-Json
        $keys=@($metadata.ssh_keys)
        if ($keys.Count -eq 0) { throw '官方响应没有主机密钥。' }
        $lines=@()
        foreach ($entry in $keys) {
            if ($entry -notmatch '^(ssh-ed25519|ecdsa-sha2-nistp256|ssh-rsa) [A-Za-z0-9+/]+={0,2}$') { throw '官方响应包含无效主机密钥格式。' }
            $parts=@($entry -split ' ',2)
            $bytes=[Convert]::FromBase64String($parts[1])
            if ($bytes.Length -lt 8) { throw '官方主机密钥过短。' }
            $length=([int]$bytes[0]*16777216)+([int]$bytes[1]*65536)+([int]$bytes[2]*256)+[int]$bytes[3]
            if ($length -lt 1 -or $length -gt $bytes.Length-4 -or [Text.Encoding]::ASCII.GetString($bytes,4,$length) -cne $parts[0]) { throw '官方主机密钥类型与内容不一致。' }
            $lines+='github.com '+$entry
        }
        $prefix=''; if ((Test-Path -LiteralPath $known) -and (Get-Item -LiteralPath $known).Length -gt 0) { $prefix="`r`n" }
        [IO.File]::AppendAllText($known,$prefix+($lines -join "`r`n")+"`r`n",(New-Object Text.UTF8Encoding($false)))
        Write-JobsSshLog '已加入来自 GitHub 官方 HTTPS 的主机密钥。'
        return $true
    } catch { Write-JobsSshLog '待完成：无法取得或验证 GitHub 官方主机密钥，未新增 known_hosts 条目。'; return $false }
    finally { [Net.ServicePointManager]::SecurityProtocol=$savedProtocol }
}
# Win32 文件身份和硬链接均不读取私钥正文，也不要求符号链接或管理员权限。
function Initialize-JobsSshFileLinkApi {
    if (('Jobs.SshFileLinks' -as [type])) { return }
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
namespace Jobs {
    public static class SshFileLinks {
        [StructLayout(LayoutKind.Sequential)]
        private struct FileInformation {
            public uint Attributes;
            public System.Runtime.InteropServices.ComTypes.FILETIME CreationTime;
            public System.Runtime.InteropServices.ComTypes.FILETIME AccessTime;
            public System.Runtime.InteropServices.ComTypes.FILETIME WriteTime;
            public uint VolumeSerial, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
        }
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        private static extern SafeFileHandle CreateFile(string path, uint access, uint sharing,
            IntPtr security, uint disposition, uint flags, IntPtr template);
        [DllImport("kernel32.dll", SetLastError=true)]
        private static extern bool GetFileInformationByHandle(SafeFileHandle file, out FileInformation information);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        private static extern bool CreateHardLink(string destination, string source, IntPtr security);
        public static string Identity(string path) {
            uint count;
            return Inspect(path, out count);
        }
        public static uint LinkCount(string path) {
            uint count;
            Inspect(path, out count);
            return count;
        }
        private static string Inspect(string path, out uint count) {
            using (SafeFileHandle file = CreateFile(path, 0, 7, IntPtr.Zero, 3, 0x00200000, IntPtr.Zero)) {
                if (file.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
                FileInformation information;
                if (!GetFileInformationByHandle(file, out information))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                if ((information.Attributes & (0x400U | 0x10U)) != 0)
                    throw new IOException("E_SSH_LINK_REPARSE_OR_DIRECTORY");
                count = information.Links;
                return information.VolumeSerial.ToString("X8") + ":" + information.IndexHigh.ToString("X8") + information.IndexLow.ToString("X8");
            }
        }
        public static void Create(string source, string destination) {
            if (!CreateHardLink(destination, source, IntPtr.Zero))
                throw new Win32Exception(Marshal.GetLastWin32Error());
        }
    }
}
'@ -ErrorAction Stop
}
# 与源文件同一文件身份才视为已有正确硬链接，拒绝复制品和重解析点。
function Get-JobsSshFileIdentity {
    param([string]$Path)
    Initialize-JobsSshFileLinkApi
    return [Jobs.SshFileLinks]::Identity($Path)
}
function New-JobsSshHardLink {
    param([string]$Source,[string]$Destination)
    Initialize-JobsSshFileLinkApi
    [Jobs.SshFileLinks]::Create($Source,$Destination)
}
# 仅为本轮严格认证返回的实际账号添加一对硬链接；失败不改变认证结论。
function Add-JobsSshSourceTreeAliases {
    param([string]$Folder,[string]$Key,[string]$Account)
    if (-not $Account -or $Account -cne $script:SshAuthenticatedAccount -or $Account -notmatch '^[A-Za-z0-9][A-Za-z0-9-]{0,38}$') { return }
    try {
        Test-JobsSshRegularPath $Folder
        $folderPath=[IO.Path]::GetFullPath($Folder).TrimEnd([char[]]'\/')
        $keyFolder=[IO.Path]::GetFullPath((Split-Path -Parent $Key)).TrimEnd([char[]]'\/')
        if (-not [string]::Equals($folderPath,$keyFolder,[StringComparison]::OrdinalIgnoreCase)) { throw 'E_SSH_KEY_DIRECTORY' }
        $pairs=@(
            @{Source=$Key;Alias=(Join-Path $Folder ($Account+'-GitHub'))},
            @{Source=($Key+'.pub');Alias=(Join-Path $Folder ($Account+'-GitHub.pub'))}
        )
        foreach ($pair in $pairs) {
            $source=Get-Item -LiteralPath $pair.Source -Force -ErrorAction Stop
            if ($source.PSIsContainer -or ($source.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'E_SSH_KEY_SOURCE' }
            $pair.Identity=Get-JobsSshFileIdentity $pair.Source
        }
        foreach ($pair in $pairs) {
            $existing=Get-Item -LiteralPath $pair.Alias -Force -ErrorAction SilentlyContinue
            if ($null -ne $existing) {
                if ($existing.PSIsContainer -or ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint) -or (Get-JobsSshFileIdentity $pair.Alias) -cne $pair.Identity) {
                    Write-JobsSshLog ("Sourcetree 密钥别名与已有文件冲突，已保留："+$pair.Alias+"。SSH 认证仍已通过；账户用户名应为 $Account。")
                    return
                }
            }
        }
        foreach ($pair in $pairs) {
            $existing=Get-Item -LiteralPath $pair.Alias -Force -ErrorAction SilentlyContinue
            if ($null -ne $existing -and -not $existing.PSIsContainer -and -not ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint) -and (Get-JobsSshFileIdentity $pair.Alias) -ceq $pair.Identity) { continue }
            try { New-JobsSshHardLink $pair.Source $pair.Alias }
            catch {
                $existing=Get-Item -LiteralPath $pair.Alias -Force -ErrorAction SilentlyContinue
                if ($null -ne $existing -and -not $existing.PSIsContainer -and -not ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint) -and (Get-JobsSshFileIdentity $pair.Alias) -ceq $pair.Identity) { continue }
                throw
            }
        }
        Write-JobsSshLog ("已为认证账号 $Account 配置 Sourcetree 密钥硬链接；Sourcetree 账户用户名也应填写 $Account。")
    } catch {
        Write-JobsSshLog ("提示：Sourcetree 密钥别名未完成，已保留已有文件、原密钥和配置；SSH 认证仍已通过。账户用户名应为 $Account，无需管理员权限，也未复制私钥正文。")
    }
}
# 只验证本次密钥，拒绝密码提示与未知主机自动信任，避免旧 agent 密钥造成误报。
function Test-JobsSshConnection {
    param([string]$Folder,[string]$Key)
    $script:SshAuthenticatedAccount=''
    $emptyConfig=Join-Path ([IO.Path]::GetTempPath()) ('JobsSsh-empty-'+[guid]::NewGuid().ToString('N'))
    [IO.File]::WriteAllText($emptyConfig,'',(New-Object Text.UTF8Encoding($false)))
    try {
        $arguments=@('-F',$emptyConfig,'-T','-i',$Key,'-o','IdentitiesOnly=yes','-o','IdentityAgent=none','-o','BatchMode=yes','-o','ConnectTimeout=10','-o','ConnectionAttempts=1','-o','StrictHostKeyChecking=yes','-o','UpdateHostKeys=no','-o',('UserKnownHostsFile="'+(Join-Path $Folder 'known_hosts').Replace('\','/').Replace('%','%%')+'"'),'git@github.com')
        $result=Invoke-JobsSshProcess 'ssh' $arguments 15000
        $message=$result.Text+$result.Error
        $match=[regex]::Match($message,"(?m)^Hi ([A-Za-z0-9][A-Za-z0-9-]{0,38})! You've successfully authenticated, but GitHub does not provide shell access\.\r?$")
        if ($result.Code -eq 1 -and $match.Success) {
            $script:SshAuthenticatedAccount=$match.Groups[1].Value
            Write-JobsSshLog ("本次私钥的 GitHub SSH 认证已通过，账号："+$script:SshAuthenticatedAccount+'。')
            return $true
        }
        Write-JobsSshLog '待完成：本次私钥的 GitHub SSH 认证未通过；请检查公钥登记、网络与 known_hosts 中已验证的 GitHub 主机指纹。未自动信任未知主机。'
        return $false
    } catch { Write-JobsSshLog '待完成：SSH 连接检查无法完成或超时；本地密钥与配置已保留。'; return $false }
    finally { Remove-Item -LiteralPath $emptyConfig -Force -ErrorAction SilentlyContinue }
}
# 邮箱不一致时显示明确目标和指纹，隐藏控制字符，左键退回邮箱。
function Select-JobsSshEmailAction {
    param($Pair,[string]$Email,$Agent)
    $cache='未加载本次密钥'
    if (-not $Agent.Available) { $cache='不可用，仅可核验本地文件' }
    elseif ($Agent.Loaded) { $cache=$Agent.Comment }
    Write-JobsEnterChoiceText "个人密钥：$($Pair.Key)" -ForegroundColor Green
    Write-JobsEnterChoiceText "算法：$($Pair.Algorithm)　指纹：$($Pair.Fingerprint)" -ForegroundColor Green
    foreach ($line in @("公钥备注：$($Pair.PublicComment)","私钥备注：$($Pair.PrivateComment)","ssh-agent：$cache","目标邮箱：$Email")) {
        Write-JobsEnterChoiceText ($line -replace '[\p{Cc}\p{Cf}]','?') -ForegroundColor Yellow
    }
    Write-JobsEnterChoiceText '同步只改本次公私钥的备注并核对可用的 agent。重新生成会保留原密钥文件并切换托管配置。' -ForegroundColor Yellow
    return Select-JobsSshAction -EmailMismatch
}
# 使用算法和邮箱确定已有身份。取消或返回不触发生成、配置写入或联网。
function Invoke-JobsSshSetup {
    param([string]$Email,[ValidateSet('ed25519','rsa')][string]$Algorithm)
    foreach ($program in @('ssh-keygen','ssh','icacls.exe')) { [void](Get-Command $program -CommandType Application -ErrorAction Stop) }
    $email=$Email.Trim()
    if (-not $email -or $email -match '[\p{Cc}\p{Cf}]' -or $email -notmatch '^[^\s@]+@[^\s@]+\.[^\s@]+$') { throw '请输入有效个人邮箱。' }
    $folder=Join-Path ([Environment]::GetFolderPath('UserProfile')) '.ssh'
    Test-JobsSshRegularPath $folder
    $pair=Find-JobsSshKey $folder $Algorithm $email -Details
    $sync=$false
    if ($pair) {
        $agent=Get-JobsSshAgentState $pair
        if ($pair.PublicComment -cne $email -or $pair.PrivateComment -cne $email -or ($agent.Loaded -and $agent.Comment -cne $email)) {
            $choice=Select-JobsSshEmailAction $pair $email $agent
            switch -CaseSensitive ($choice) {
                'Back' { return [pscustomobject]@{Action='back'} }
                'Cancel' { return [pscustomobject]@{Action='cancel'} }
                '同步更新邮箱' { $sync=$true }
                '重新生成密钥（保留原密钥）' { $pair=$null }
                default { throw '邮箱操作无效，未修改密钥。' }
            }
        }
    }
    if (-not $pair) {
        $key=New-JobsSshKey $folder $Algorithm $email
        $pair=Get-JobsSshPair $key $Algorithm
        if (-not $pair) { throw '新密钥的算法验证未通过。' }
        $agent=Get-JobsSshAgentState $pair
    } else {
        $key=$pair.Key
        if (-not $sync) { Write-JobsSshLog "复用匹配邮箱及算法的个人密钥：$key" }
    }
    if ($sync) { $agentLoaded=Update-JobsSshKeyEmail $pair $email $agent }
    else {
        Assert-JobsSshPairEmail $pair $key $email
        $agentLoaded=Add-JobsSshAgentKey $key $pair $email $agent
    }
    Write-JobsSshReadme $folder $key
    Set-JobsSshConfiguration $folder $key
    $registered=Register-JobsSshPublicKey $key $email
    $knownHostsReady=Initialize-JobsSshKnownHosts $folder
    $authenticated=$false
    if ($knownHostsReady) { $authenticated=Test-JobsSshConnection $folder $key }
    if ($authenticated) { Add-JobsSshSourceTreeAliases $folder $key $script:SshAuthenticatedAccount }
    Write-JobsSshLog 'SourceTree：已准备 OpenSSH 配置；请在 工具 → 选项 → 一般 中使用 OpenSSH。未自动修改 SourceTree 设置，也未把 PuTTY/Pageant 标记为已配置。'
    Write-JobsSshLog "本地配置完成；agent加载=$agentLoaded；GitHub公钥登记=$registered；本次私钥认证=$authenticated；私钥：$key"
    return [pscustomobject]@{Action='done';Key=$key;AgentLoaded=$agentLoaded;Registered=$registered;Authenticated=$authenticated}
}
# SSH 业务沿用公共日志，不加载窗口或事件回调。
function Write-JobsSshLog {
    param([string]$Message)
    Write-JobsLog $Message
}
# 完成算法选择和邮箱校验后才创建本次日志。
function Start-JobsSshCliLog {
    $script:LogFile=Join-Path ([IO.Path]::GetTempPath()) ('JobsGit-ssh-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+$PID+'.log')
    Write-JobsSshLog "日志：$script:LogFile"
}
# 返回用户指定的可编辑默认邮箱，不读取或修改全局 Git 配置。
function Get-JobsSshDefaultEmail {
    return 'lg295060456@gmail.com'
}
# 首次进入或从算法页返回时，等待空回车。
function Confirm-JobsSshCliIntro {
    Write-JobsEnterChoiceText '==================== 私人账户 SSH 密钥配置 ====================' -ForegroundColor Green
    Write-JobsEnterChoiceText '选择算法并填写邮箱。同算法的个人密钥优先复用。备注不符时，可同步更新邮箱或保留原密钥并另建。' -ForegroundColor Green
    Write-JobsEnterChoiceText '同步更新会核对公私钥及可用的 ssh-agent。新密钥使用空口令。后续配置 OpenSSH、复制公钥，尝试登记到匹配邮箱的 GitHub 账号并验证连接。' -ForegroundColor Green
    Write-JobsEnterChoiceText '仅在未占用时新建 .ssh/README.md 用途说明；已有同名文件、链接或目录均保留。' -ForegroundColor Green
    Write-JobsEnterChoiceText 'GitHub 严格认证通过后，以实际账号添加 Sourcetree 普通硬链接；不改原密钥名，冲突文件保留，无需管理员权限。' -ForegroundColor Green
    Write-JobsEnterChoiceText '权限、认证或 SourceTree 设置未完成时逐项说明；不自动提权、安装工具、提交或推送。按 Ctrl+C 随时取消。' -ForegroundColor Green
    if ([Console]::IsInputRedirected) { throw '请在可交互终端或双击 CMD 入口执行；未配置密钥。' }
    do {
        Write-JobsEnterChoiceText '直接按回车继续，Ctrl+C 取消：' -NoNewline -Question
        $introAnswer = [Console]::ReadLine()
        if ($null -eq $introAnswer) { throw '输入已结束，已取消。' }
    } while ($introAnswer.Length -ne 0)
    return $true
}
# 可返回的终端文本页单独传递返回、取消和输入。
function Read-JobsConfigurationText {
    param([string]$Prompt)
    Write-JobsEnterChoiceText ($Prompt + '：') -NoNewline -Question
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
# 空邮箱使用指定默认值，非法输入直接停止。
function Read-JobsSshEmail {
    $default=Get-JobsSshDefaultEmail
    $prompt='个人邮箱'
    if ($default) { $prompt+="（直接回车使用 $default）" }
    $inputValue = Read-JobsConfigurationText ($prompt + '；← 返回算法选择，Esc 取消')
    if ($inputValue.Action -ne 'selected') { return $inputValue }
    $email = $inputValue.Value
    if (-not $email) { $email=$default }
    $email=$email.Trim()
    if (-not $email -or $email -match '[\p{Cc}\p{Cf}]' -or $email -notmatch '^[^\s@]+@[^\s@]+\.[^\s@]+$') { throw '邮箱无效，未配置密钥。' }
    return @{ Action = 'selected'; Value = $email }
}
# CLI 平台检查独立封装，非 Windows 不执行真实 SSH 配置。
function Test-JobsSshCliEnvironment {
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { throw 'Windows SSH 入口需要 Windows；其它系统仅允许隔离验证。' }
    if ($PSVersionTable.PSVersion -lt [version]'5.1') { throw '需要 Windows PowerShell 5.1 或更新版本。' }
}
# 从备注选择返回邮箱时保留算法，继续返回才进入算法页。
function Invoke-JobsSshKey {
    if (-not (Confirm-JobsSshCliIntro)) { return }
    Test-JobsSshCliEnvironment
    while ($true) {
        $algorithm = Select-JobsSshAlgorithm
        while ($true) {
            $email = Read-JobsSshEmail
            if ($email.Action -eq 'back') { break }
            if ($email.Action -ne 'selected') { return }
            Start-JobsSshCliLog
            $result=Invoke-JobsSshSetup -Email $email.Value -Algorithm $algorithm
            if ($result.Action -eq 'back') { continue }
            if ($result.Action -eq 'cancel') { Write-JobsSshLog '已取消，未修改密钥。' }
            return
        }
    }
}
# GitHub API 通过 gh 已登录身份，避免明文 Token 输入与日志。
function Invoke-JobsCreateRepository {
    $name = ''
    $visibilityState = @{}
    $page = 'name'
    :configuration while ($true) {
        switch ($page) {
            'name' {
                $namePrompt = if ($name) { "新仓名（回车保留 $name）" } else { '新仓名' }
                $inputName = Read-JobsEnterChoiceHost $namePrompt
                if (-not $inputName) { $inputName = $name }
                if ($inputName -notmatch '^[A-Za-z0-9_.-]+$') { throw '仓名无效。' }
                if ($inputName -cne $name) { $visibilityState = @{} }
                $name = $inputName
                $page = 'visibility'
            }
            'visibility' {
                $choice = Select-JobsFzfItems '可见性' @('private','public') -Child -State $visibilityState
                if ($choice.Action -eq 'back') { $page = 'name'; continue configuration }
                if ($choice.Action -ne 'selected') { throw '选择已取消，未创建仓库。' }
                $visibility = $choice.Items[0]
                $page = 'confirm'
            }
            'confirm' {
                Write-JobsLog "风险：在当前 gh 登录账号创建 $visibility 仓库 $name；此操作创建真实远端。"
                $confirmation = Read-JobsConfigurationText '仅输入全大写 YES 执行；← 返回可见性；其它输入或 Esc 取消'
                if ($confirmation.Action -eq 'back') { $page = 'visibility'; continue configuration }
                if ($confirmation.Action -ne 'selected' -or $confirmation.Value -cne 'YES') { throw '用户已取消，未创建仓库。' }
                break configuration
            }
        }
    }
    [void](Invoke-JobsNative 'gh' @('auth','status','--hostname','github.com'))
    $result=Invoke-JobsNative 'gh' @('api','--hostname','github.com','user/repos','--method','POST','-f',('name='+$name),'-F',('private='+($visibility -eq 'private').ToString().ToLowerInvariant()),'--jq','.html_url')
    if ($result.Text -notmatch '^https://github\.com/[^/]+/[^/]+$') { throw '返回地址异常，请先检查远端，避免重复创建。' }
    Start-Process $result.Text
}
# 视频二进制上传一次，结果验证后复制地址，不修改 README。
function Invoke-JobsVideoUpload {
    $content=@{'.mp4'='video/mp4';'.mov'='video/quicktime';'.webm'='video/webm'}
    $page = 'repository'
    $repo = ''
    $lastFile = ''
    :configuration while ($true) {
        switch ($page) {
            'repository' {
                $repoPrompt = if ($repo) { "GitHub 仓库地址或 owner/repo（回车保留 $repo）" } else { 'GitHub 仓库地址或 owner/repo' }
                $inputRepo = Read-JobsEnterChoiceHost $repoPrompt
                if (-not $inputRepo) { $inputRepo = $repo }
                $nextRepo=$inputRepo.Trim().TrimEnd('/') -replace '^https://github\.com/','' -replace '^git@github\.com:','' -replace '\.git$',''
                if ($nextRepo -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { throw '仓库格式无效。' }
                if ($repo -cne $nextRepo) { $lastFile = '' }
                $repo = $nextRepo
                $page = 'file'
            }
            'file' {
                $filePrompt = if ($lastFile) { "视频路径（回车保留 $lastFile）" } else { '视频路径' }
                $inputFile = Read-JobsConfigurationText ($filePrompt + '；← 返回仓库输入；Esc 取消')
                if ($inputFile.Action -eq 'back') { $page = 'repository'; continue configuration }
                if ($inputFile.Action -ne 'selected') { throw '用户已取消，未上传视频。' }
                $candidate = if ($inputFile.Value) { $inputFile.Value.Trim('"') } else { $lastFile }
                if (-not $candidate) { throw '视频路径不能为空。' }
                $file = Get-Item -LiteralPath $candidate -ErrorAction Stop
                if ($file.PSIsContainer -or $file.Length -le 0 -or -not $content.ContainsKey($file.Extension.ToLowerInvariant())) { throw '需要非空 MP4/MOV/WEBM 文件。' }
                $lastFile = $file.FullName
                $page = 'confirm'
            }
            'confirm' {
                Write-JobsLog "风险：上传 $($file.FullName) 为 GitHub 附件：$repo；重复运行产生新附件，删除限制见 README。"
                $confirmation = Read-JobsConfigurationText '仅输入全大写 YES 执行；← 返回视频路径；其它输入或 Esc 取消'
                if ($confirmation.Action -eq 'back') { $page = 'file'; continue configuration }
                if ($confirmation.Action -ne 'selected' -or $confirmation.Value -cne 'YES') { throw '用户已取消，未上传视频。' }
                break configuration
            }
        }
    }
    [void](Invoke-JobsNative 'gh' @('auth','status','--hostname','github.com'))
    $metadata=(Invoke-JobsNative 'gh' @('api','--hostname','github.com',('repos/'+$repo),'--jq','[.id,.permissions.push] | @tsv') -Quiet).Text -split "`t"
    if ($metadata.Count -ne 2 -or $metadata[1] -ne 'true') { throw '需要目标仓库写权限。' }
    $result=Invoke-JobsNative 'gh' @('api','https://uploads.github.com/user-attachments/assets','--method','POST','--header','Content-Type: application/octet-stream','--input',$file.FullName,'--raw-field',('name='+$file.Name),'--raw-field',('content_type='+$content[$file.Extension.ToLowerInvariant()]),'--raw-field',('repository_id='+$metadata[0]),'--jq','.url')
    if ($result.Text -notmatch '^https://github\.com/user-attachments/assets/[A-Za-z0-9-]+$') { throw '返回异常；先检查是否已上传，勿盲目重试。' }
    Set-Clipboard -Value $result.Text
}
# 下载 SourceTree 库优先安全更新已有仓库，非空非仓目录停止。
function Invoke-JobsSourceTreeDownload {
    $url='https://github.com/JobsKits/SourceTree.sh.git'
    $target=Read-JobsEnterChoiceHost '下载目录（回车使用用户目录下 JobsCommand@SourceTree）'
    if (-not $target) { $target=Join-Path ([Environment]::GetFolderPath('UserProfile')) 'JobsCommand@SourceTree' }
    $target=[IO.Path]::GetFullPath($target.Trim('"'))
    Write-JobsLog "来源：$url`n目标：$target"
    if (Test-Path -LiteralPath (Join-Path $target '.git')) {
        [void](Resolve-JobsDirectory $target)
        if ((Get-JobsConfig $target 'remote.origin.url') -cne $url) { throw '已有仓库 origin 与 SourceTree.sh 官方配置不同，未接管。' }
        Update-JobsBranch $target $url (Get-JobsRemoteBranch $target $url)
    }
    else {
        if ((Test-Path -LiteralPath $target) -and @(Get-ChildItem -LiteralPath $target -Force).Count -gt 0) { throw '目标非空，未删除或覆盖。' }
        [void](Invoke-JobsGit '' @('clone','--',$url,$target))
    }
    Start-Process explorer.exe -ArgumentList @($target)
}
# 子模块重建先完整移动备份旧工作树，逐项 YES，再添加清单，不自动提交。
function Invoke-JobsRebuildModules {
    param([string]$Repository)
    $modules=@(Get-JobsModules $Repository)
    foreach ($item in $modules) { Write-JobsLog "将备份并重建关联：$($item.Path) → $($item.Url)" }
    if ($script:DryRun) { return }
    Confirm-JobsYes '备份并移除现有子模块关联，然后按 JobsCommand@SourceTree 五仓清单重新添加；旧工作树保存在备份，不自动提交。'
    Assert-JobsClean $Repository
    $parentGit=(Invoke-JobsGit $Repository @('rev-parse','--absolute-git-dir') -Quiet).Text
    $metadata=@{}
    foreach ($module in $modules) {
        $child=Resolve-JobsChildPath $Repository $module.Path
        if (Test-Path -LiteralPath (Join-Path $child '.git')) {
            Assert-JobsClean $child
            $actual=(Invoke-JobsGit $child @('rev-parse','--absolute-git-dir') -Quiet).Text
            $expected=Resolve-JobsChildPath (Join-Path $parentGit 'modules') $module.Section
            $standalone=Join-Path $child '.git'
            if ([IO.Path]::GetFullPath($actual) -ne [IO.Path]::GetFullPath($expected) -and -not (Test-Path -LiteralPath $standalone -PathType Container)) { throw "子模块元数据归属不明：$child" }
            if ([IO.Path]::GetFullPath($actual) -eq [IO.Path]::GetFullPath($expected)) { $metadata[$module.Path]=$actual }
        } else {
            $cache=Resolve-JobsChildPath (Join-Path $parentGit 'modules') $module.Section
            if (Test-Path -LiteralPath $cache) { throw "未初始化子仓有缓存，先核验其归属：$cache" }
        }
    }
    $backup=Backup-JobsAssociation $Repository
    $records=@()
    foreach ($module in $modules) {
        $child=Resolve-JobsChildPath $Repository $module.Path
        if (Test-Path -LiteralPath $child) { $destination=Join-Path $backup ('worktrees/'+$module.Path); [void][IO.Directory]::CreateDirectory((Split-Path -Parent $destination)); Move-Item -LiteralPath $child -Destination $destination }
        if ($metadata.ContainsKey($module.Path)) {
            $metaBackup=Join-Path $backup ('metadata/'+$module.Section)
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent $metaBackup))
            Move-Item -LiteralPath $metadata[$module.Path] -Destination $metaBackup
            $records+=@{Path=$module.Path;GitDirectory=$metadata[$module.Path];MetadataBackup=$metaBackup}
        }
        [void](Invoke-JobsGit $Repository @('update-index','--force-remove','--',$module.Path))
        $file=Join-Path $Repository '.gitmodules'
        [void](Invoke-JobsGit $Repository @('config','--file',$file,'--remove-section',('submodule.'+$module.Section)))
        if (Get-JobsConfig $Repository ('submodule.'+$module.Section+'.url')) { [void](Invoke-JobsGit $Repository @('config','--local','--remove-section',('submodule.'+$module.Section))) }
    }
    [IO.File]::WriteAllText((Join-Path $backup 'worktree-metadata-map.json'),($records|ConvertTo-Json -Depth 4),(New-Object Text.UTF8Encoding($false)))
    Write-JobsLog "原工作树与元数据按原始字节分开备份；恢复时按 worktree-metadata-map.json 还原原位置：$backup"
    foreach ($name in @('Flutter','iOS','Gits','Others')) {
        $path='JobsGenesis@JobsCommand@SourceTree.'+$name; $url='../JobsCommand-'+$name+'.git'
        Write-JobsLog "来源：$url → $path"
        [void](Invoke-JobsGit $Repository @('submodule','add','--',$url,$path))
    }
    [void](Invoke-JobsGit $Repository @('submodule','add','--','../JobsSh.git','JobsGenesis@JobsSh'))
    $url=Get-JobsConfig $Repository 'remote.origin.url'; Sync-JobsModules $Repository $url $true
    Write-JobsLog "重建完成，尚未提交或推送；备份：$backup"
}
# 独立入口统一首屏说明与确认，预览仅支持明确只读的操作。
function Invoke-JobsGitTool {
    param([string]$Action,[string]$Title,[string]$Description,[string]$EntryDirectory,[string]$Repository,[switch]$DryRun,[switch]$DirectOnly)
    $script:LogFile=$null; $script:DryRun=[bool]$DryRun
    $jobsMenuIntro = $Title + "`n" + $Description
    Write-JobsEnterChoiceText $Title -ForegroundColor Green
    Write-JobsEnterChoiceText $Description -ForegroundColor Green
    Write-JobsEnterChoiceText '运行范围由目标目录决定；危险步骤必须精确 YES。按 Ctrl+C 取消；日志写入系统临时目录。' -ForegroundColor Green
    $usesGit = $Action -in @('download','associate','align','convert','reset','recover','batch','runtime','search','forkpoint','hook','sourcetree','rebuild')
    if ($usesGit -and -not $DryRun) {
        Write-JobsEnterChoiceText '继续后检查 Git for Windows，缺失时安装，旧版升级至官方稳定版并复检。' -ForegroundColor Green
    }
    if ($DryRun -and $Action -notin @('download','associate','align','convert','batch','runtime','rebuild')) { throw '此入口不支持只读预览，未执行。' }
    if (-not $DryRun) {
        if ([Console]::IsInputRedirected) { throw '请通过 CMD 双击入口或交互 PowerShell 执行；没有交互输入时停止。' }
        do {
            Write-JobsEnterChoiceText '直接按回车继续，Ctrl+C 取消：' -NoNewline -Question
            $introAnswer = [Console]::ReadLine()
            if ($null -eq $introAnswer) { throw '输入已结束，已取消。' }
        } while ($introAnswer.Length -ne 0)
    }
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -and -not $DryRun) { throw '业务入口需要 Windows。macOS 只能进行解析与隔离模块验证。' }
    $script:LogFile=Join-Path ([IO.Path]::GetTempPath()) ('JobsGit-'+$Action+'-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+$PID+'.log')
    Write-JobsLog "日志：$script:LogFile"
    if ($usesGit -and -not $DryRun) {
        Import-Module (Join-Path $PSScriptRoot 'GitHealth.psm1') -Scope Local -ErrorAction Stop
        Invoke-JobsWindowsGitHealth
    }
    if ($usesGit -and $Action -ne 'sourcetree') {
        [void](Invoke-JobsGit '' @('--version') -Quiet)
        if ($DryRun -and -not $Repository) { $Repository=$EntryDirectory }
        if ($Action -in @('batch','convert')) {
            if (-not $Repository) { $Repository=Read-JobsEnterChoiceHost '扫描起点目录（可为普通仓库集合目录）' }
            if (-not $Repository) { $Repository=$EntryDirectory }
            $Repository=Resolve-JobsDirectory $Repository
        } else { $Repository=Get-JobsRepository $Repository $EntryDirectory }
        Write-JobsLog "目标仓库：$Repository"
    }
    switch ($Action) {
        'download' { Invoke-JobsDownload $Repository (-not $DirectOnly) }
        'associate' { Invoke-JobsAssociate $Repository }
        'align' { Invoke-JobsAssociate $Repository -Align }
        'convert' { foreach ($repo in @(Get-JobsRepositories $Repository | Sort-Object Length -Descending)) { Invoke-JobsAssociate $repo } }
        'reset' { Invoke-JobsReset $Repository }
        'recover' { Invoke-JobsRecover $Repository }
        'batch' { Invoke-JobsBatchCommit $Repository }
        'runtime' { Invoke-JobsRuntimeCleanup $Repository }
        'search' { Invoke-JobsSearch $Repository }
        'forkpoint' { Invoke-JobsForkPoint $Repository }
        'hook' { Install-JobsMarkdownHook $Repository }
        'ssh' { Invoke-JobsSshKey }
        'create' { Invoke-JobsCreateRepository }
        'video' { Invoke-JobsVideoUpload }
        'sourcetree' { Invoke-JobsSourceTreeDownload }
        'rebuild' { Invoke-JobsRebuildModules $Repository }
        default { throw "未知功能：$Action" }
    }
    Write-JobsLog '处理完成。'
}
Export-ModuleMember -Function *-Jobs*
