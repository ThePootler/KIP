# Run from PowerShell on Windows. Use -Package to check an installed plugin instead.
param([string]$Package)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$scratch = 'D:\CodexWork\ChatGPT-KIP\panel-checks'
$work = Join-Path $scratch ([guid]::NewGuid().ToString())
$chat = [guid]::NewGuid().ToString()
$other = [guid]::NewGuid().ToString()
$turn = [guid]::NewGuid().ToString()
$marker = Join-Path $work "ChatGPT-KIP\paused\$chat"
$null = New-Item -ItemType Directory -Force -Path (Split-Path $marker)

function Start-CheckProcess($file, $arguments, $inputJson) {
    $info = [Diagnostics.ProcessStartInfo]::new($file, $arguments)
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $info.RedirectStandardOutput = $info.RedirectStandardError = $true
    $info.EnvironmentVariables['PLUGIN_ROOT'] = $Package
    $info.EnvironmentVariables['LOCALAPPDATA'] = $work
    $info.EnvironmentVariables['PATH'] = "$env:SystemRoot\System32;$env:SystemRoot\System32\WindowsPowerShell\v1.0"
    if (-not $bundled) { $info.EnvironmentVariables['PATH'] += ";$env:ProgramFiles\dotnet" }
    if ($bundled) {
        $info.EnvironmentVariables['DOTNET_ROOT_X64'] = Join-Path $work 'no-installed-runtime'
        $info.EnvironmentVariables['DOTNET_BUNDLE_EXTRACT_BASE_DIR'] = Join-Path $work 'runtime'
    }
    $process = [Diagnostics.Process]::Start($info)
    if ($inputJson) { $process.StandardInput.WriteLine($inputJson) }
    $process.StandardInput.Close()
    return $process
}

function Read-Result($process, [int]$timeout = 4000) {
    try {
        if (-not $process.WaitForExit($timeout)) { throw 'KIP command timed out.' }
        if ($process.ExitCode -ne 0) { throw $process.StandardError.ReadToEnd() }
        return $process.StandardOutput.ReadToEnd().Trim()
    } finally {
        if (-not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
        $process.Dispose()
    }
}

function Invoke-Hook($event, $session, $fields) {
    $payload = @{ hook_event_name = $event; session_id = $session; turn_id = $turn } + $fields
    $command = $hooks.$event[0].hooks[0].command
    # The desktop launches hook commands with PowerShell, including the JSON on stdin.
    $shellArgs = '-NoProfile -NonInteractive -Command "' + $command.Replace('"','\"') + '"'
    $process = Start-CheckProcess $powerShell $shellArgs ($payload | ConvertTo-Json -Depth 6 -Compress)
    $answer = Read-Result $process
    if ($answer) { return ($answer | ConvertFrom-Json).hookSpecificOutput }
}

function Invoke-Tool($inputFields, $session = $chat, $tool = 'mcp__cua_repl__js') {
    if ($tool -notmatch $hooks.PreToolUse[0].matcher) { throw "The hook matcher misses $tool." }
    Invoke-Hook 'PreToolUse' $session @{ tool_name = $tool; tool_use_id = 'test-call'; tool_input = $inputFields }
}

$powerShell = (Get-Process -Id $PID).Path
try {
    if (-not $Package) {
        $Package = Join-Path $work "test user's plugin"
        dotnet build (Join-Path $repo 'Kip\Kip.csproj') -c Release --artifacts-path "$work\artifacts" --nologo
        if ($LASTEXITCODE -ne 0) { throw 'KIP build failed.' }
        $null = New-Item -ItemType Directory -Path $Package
        Copy-Item -LiteralPath "$work\artifacts\bin\Kip\release" -Destination "$Package\bin" -Recurse
        Copy-Item -LiteralPath (Join-Path $repo 'plugin\hooks') -Destination $Package -Recurse
    }
    $hooks = (Get-Content -Raw -LiteralPath "$Package\hooks\hooks.json" | ConvertFrom-Json).hooks
    $exe = Join-Path $Package 'bin\KIP.exe'
    $bundled = -not (Test-Path -LiteralPath (Join-Path $Package 'bin\KIP.dll'))
    # The first hook also has to finish within Codex's timeout on a fresh installation.
    $first = Invoke-Hook 'UserPromptSubmit' $chat @{ prompt = 'KIP resume mouse' }
    if (-not $first.additionalContext) { throw 'Cold-start resume hook returned no reply.' }
    $waitArgs = '--wait "{0}"' -f $marker
    $wait = Start-CheckProcess $exe "$waitArgs 30" $null
    Start-Sleep -Milliseconds 250
    [IO.File]::WriteAllText($marker, '')
    if ((Read-Result $wait) -notlike 'PAUSED*') { throw 'Wait missed a new pause.' }
    $click = @{ code = 'await editor.click([1, 1])' }
    if ((Invoke-Tool $click).permissionDecision -ne 'deny') { throw 'Paused click passed.' }
    $sky = @{ code = 'await sky.click({window:selected, x:1, y:1})'; title = 'Direct desktop click' }
    if ((Invoke-Tool $sky $chat 'mcp__node_repl__js').permissionDecision -ne 'deny') { throw 'Paused sky call passed.' }
    foreach ($code in @('nodeRepl.write(2+2)', 'await browser.tabs.list()', 'const example = "sky.click()"')) {
        if (Invoke-Tool @{ code = $code } $chat 'mcp__node_repl__js') { throw 'Mouse pause blocked ordinary Node work.' }
    }
    if (Invoke-Tool $click $other) { throw 'Blocked a different chat.' }
    if (Invoke-Tool @{ completion_summary = 'Ended mouse use' }) { throw 'Blocked completion.' }
    if ((Invoke-Tool ($click + @{ completion_summary = 'Mixed' })).permissionDecision -ne 'deny') { throw 'Mixed input passed.' }
    foreach ($message in @('carry on','do not KIP resume mouse','what does KIP resume mouse mean?',
        'KIP resume mouse? Now add the text.', 'KIP resume mouse only if I confirm.',
        'KIP resume mousepad.', 'KIP resume mouse.exe', '"KIP resume mouse." is the command.',
        'First add the text. KIP resume mouse.')) {
        $reply = Invoke-Hook 'UserPromptSubmit' $chat @{ prompt = $message }
        if (-not $reply.additionalContext -or -not [IO.File]::Exists($marker)) { throw 'Ordinary prompt lost the pause.' }
    }
    $null = Invoke-Hook 'UserPromptSubmit' $other @{ prompt = 'KIP resume mouse. Now add the text and continue.' }
    if (-not [IO.File]::Exists($marker)) { throw 'Another chat resumed this one.' }
    $otherMarker = Join-Path $work "ChatGPT-KIP\paused\$other"
    [IO.File]::WriteAllText($otherMarker, '')
    foreach ($message in @(' KIP resume mouse ', 'KIP resume mouse.',
        'KIP resume mouse. Now add the text and continue .....',
        ('  kip RESUME mouse.' + [Environment]::NewLine + 'Now add the text and continue.  '))) {
        [IO.File]::WriteAllText($marker, '')
        $reply = Invoke-Hook 'UserPromptSubmit' $chat @{ prompt = $message }
        if ([IO.File]::Exists($marker) -or (Invoke-Tool $click)) { throw "Explicit resume failed for $message" }
        if (-not $reply.additionalContext.Contains('Continue with any instructions after the opening resume sentence.')) {
            throw 'Resume guidance lost the follow-on instructions.'
        }
        if (-not [IO.File]::Exists($otherMarker)) { throw 'Resume cleared another chat pause.' }
        if ((Invoke-Tool $sky $other 'mcp__node_repl__js').permissionDecision -ne 'deny') {
            throw 'Resume allowed another chat to use the desktop.'
        }
    }
    if ((Read-Result (Start-CheckProcess $exe "$waitArgs 0" $null)) -ne 'Wait elapsed.') { throw 'Wait did not expire.' }

    # Stand in for the running tray panel so the test never opens a window.
    $panel = [Threading.Mutex]::new($false, 'Local\ChatGPT-KIP.Panel')
    try {
        $reply = Invoke-Tool @{ code = 'await cua.getState()'; title = 'Read the desktop' }
        $receipt = Get-Content -LiteralPath "$work\ChatGPT-KIP\activity\$chat.json" -Raw | ConvertFrom-Json
        if ($receipt.turn -ne $turn -or $receipt.call -ne 'test-call' -or $receipt.title -ne 'Read the desktop') { throw 'Wrong activity receipt.' }
        $expected = "& '" + $exe.Replace("'","''") + "' --wait '" + $marker.Replace("'","''") + "' SECONDS | Out-Host"
        if (-not $reply.additionalContext.Contains($expected)) { throw 'Wrong wait command in hook reply.' }
        $waitCommand = $expected.Replace(' SECONDS ', ' 0 ')
        $shellArgs = '-NoProfile -NonInteractive -Command "' + $waitCommand + '"'
        if ((Read-Result (Start-CheckProcess $powerShell $shellArgs $null)) -ne 'Wait elapsed.') { throw 'Suggested PowerShell wait failed.' }
        $reply = Invoke-Tool $sky $chat 'mcp__node_repl__js'
        $receipt = Get-Content -LiteralPath "$work\ChatGPT-KIP\activity\$chat.json" -Raw | ConvertFrom-Json
        if ($receipt.turn -ne $turn -or $receipt.title -ne 'Direct desktop click' -or -not $reply.additionalContext.Contains($expected)) {
            throw 'Direct sky call did not report activity and supply the wait instruction.'
        }
    } finally { $panel.Dispose() }
    'Passed the installed hook commands, pause, resume, wait and activity receipt checks.'
} finally {
    if ((Split-Path ([IO.Path]::GetFullPath($work)) -Parent) -ne $scratch) { throw 'Unexpected scratch path.' }
    Remove-Item -LiteralPath $work -Recurse -Force
}
