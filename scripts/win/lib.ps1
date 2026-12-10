# Shared helpers for the Windows install scripts. Dot-sourced, never run directly.
# Written for Windows PowerShell 5.1 (the Windows 10 default) and PowerShell 7. ASCII only on purpose:
# PowerShell 5.1 misreads non-ASCII characters in BOM-less script files.
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}

$script:StarterRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$script:LogDir = Join-Path $StarterRoot 'logs'
$script:StatusFile = Join-Path $LogDir 'status.txt'
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$script:Stage = '?'

# Hermes lives in %LOCALAPPDATA%\hermes (code in hermes-agent, command in bin); Claude Code in
# %USERPROFILE%\.local\bin. The installers add both to the user PATH, but this process started before that.
$script:HermesRoot = Join-Path $env:LOCALAPPDATA 'hermes'
$script:HermesBinDir = Join-Path $HermesRoot 'bin'
$script:HermesCheckout = Join-Path $HermesRoot 'hermes-agent'
$script:ClaudeBinDir = Join-Path $env:USERPROFILE '.local\bin'
foreach ($d in @($ClaudeBinDir, $HermesBinDir)) {
    if (($env:Path -split ';') -notcontains $d) { $env:Path = "$d;$env:Path" }
}

# The Claude plugin refuses to run when these are set, and they would bill an API key instead of the plan.
$script:ConflictVars = @('ANTHROPIC_API_KEY','ANTHROPIC_AUTH_TOKEN','ANTHROPIC_BASE_URL','ANTHROPIC_FOUNDRY_API_KEY','CLAUDE_CODE_USE_BEDROCK','CLAUDE_CODE_USE_VERTEX','CLAUDE_CODE_USE_FOUNDRY')
$script:ConflictsFound = @()
foreach ($v in $ConflictVars) {
    if ([Environment]::GetEnvironmentVariable($v)) { $script:ConflictsFound += $v; Remove-Item "Env:\$v" -ErrorAction SilentlyContinue }
}
# Remember whether Claude Code launched us (the Claude app sets some of the vars above for its own session).
$script:InClaudeCode = [bool]($env:CLAUDECODE -or $env:CLAUDE_CODE_ENTRYPOINT)
# Where a variable would persist for Hermes: the User or Machine environment. '' = this session only.
function Get-PersistentSource([string]$Name) {
    if ([Environment]::GetEnvironmentVariable($Name, 'User')) { return 'your user environment variables' }
    if ([Environment]::GetEnvironmentVariable($Name, 'Machine')) { return 'the system environment variables' }
    return ''
}
# These scripts run inside Claude Code; keep its session markers away from the claude processes Hermes starts.
foreach ($v in @('CLAUDECODE','CLAUDE_CODE_ENTRYPOINT','CLAUDE_CODE_SSE_PORT','CLAUDE_CODE_EXECPATH')) { Remove-Item "Env:\$v" -ErrorAction SilentlyContinue }

function Get-Lock([string]$Key) {
    foreach ($line in (Get-Content (Join-Path $StarterRoot 'VERSIONS.lock'))) {
        $t = $line.Trim()
        if ($t.StartsWith('#')) { continue }
        if ($t.StartsWith("$Key=")) { return $t.Substring($Key.Length + 1) }
    }
    return ''
}

function Protect-Text([string]$Text) {
    if ($null -eq $Text) { return '' }
    $t = $Text
    if ($env:USERPROFILE) { $t = $t.Replace($env:USERPROFILE, '~') }
    if ($env:USERNAME) { $t = $t -replace [regex]::Escape($env:USERNAME), '<user>' }
    return $t
}

function Add-Status([string]$Kind, [string]$Msg) {
    $line = "{0}`t{1}`t{2}`t{3}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Stage, $Kind, (Protect-Text $Msg)
    Add-Content -Path $StatusFile -Value $line -Encoding UTF8
}
function Say([string]$m)  { Write-Host $m }
function Ok([string]$m)   { Write-Host "  OK    $m";   Add-Status 'OK' $m }
function Info([string]$m) { Write-Host "  INFO  $m";   Add-Status 'INFO' $m }
function Warn([string]$m) { Write-Host "  WARN  $m";   Add-Status 'WARN' $m }
function Fail([string]$m, [int]$Code = 1) {
    Write-Host "  FAIL  $m"; Add-Status 'FAIL' $m
    Write-Host ""; Write-Host "STOPPED in ${Stage}: $m"; Write-Host "Do not work around this. Report it to the user."
    Set-Content -Path (Join-Path $LogDir "$Stage.exit") -Value $Code -Encoding ASCII
    exit $Code
}
function Start-Stage([string]$Name) {
    $script:Stage = $Name
    Remove-Item (Join-Path $LogDir "$Name.exit") -ErrorAction SilentlyContinue
    Say ""; Say "=== $Name ==="; Add-Status 'START' $Name
}
function Complete-Stage {
    Say "=== ${Stage}: done ==="; Add-Status 'DONE' $Stage
    Set-Content -Path (Join-Path $LogDir "$Stage.exit") -Value 0 -Encoding ASCII
    exit 0
}
# Facts for the report in logs\flags.txt (KEY=value, the last value of a key wins).
function Set-Flag([string]$Key, [string]$Value) {
    Add-Content -Path (Join-Path $LogDir 'flags.txt') -Value (Protect-Text "$Key=$Value") -Encoding ASCII
}
function Get-Flag([string]$Key) {
    $f = Join-Path $LogDir 'flags.txt'
    if (-not (Test-Path $f)) { return '' }
    $v = ''
    foreach ($l in (Get-Content $f)) { if ($l.StartsWith("$Key=")) { $v = $l.Substring($Key.Length + 1) } }
    return $v
}

# --- Hashes -------------------------------------------------------------------------------------------------
# sha256 with CR bytes removed, so a CRLF checkout hashes the same as the LF original.
function Get-ShaLf([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
    $bytes = [IO.File]::ReadAllBytes($Path)
    $lf = New-Object System.Collections.Generic.List[byte] $bytes.Length
    foreach ($b in $bytes) { if ($b -ne 13) { $lf.Add($b) } }
    $sha = [Security.Cryptography.SHA256]::Create()
    return (($sha.ComputeHash($lf.ToArray()) | ForEach-Object { $_.ToString('x2') }) -join '')
}
function Get-FileSha([string]$Path) { return (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash.ToLower() }

# --- Kit data files -------------------------------------------------------------------------------------------
# patches/core/ORDER.txt: "<first 12 hex of the patch's sha256>  <patch file>" per line, applied top to
# bottom. Comments (#) and blank lines are skipped.
function Read-PatchOrder([string]$Path) {
    $list = @()
    foreach ($raw in (Get-Content -LiteralPath $Path)) {
        $t = $raw.Trim()
        if (-not $t -or $t.StartsWith('#')) { continue }
        $parts = @($t -split '\s+')
        if ($parts.Count -lt 2) { continue }
        $list += ,([pscustomobject]@{ Sha12 = $parts[0].ToLower(); File = $parts[1] })
    }
    return ,$list
}
# A sha256sum-style list, "<64 hex>  <relative path>" per line (patches/core/STARTER-TREE.sha256).
function Read-ShaList([string]$Path) {
    $list = @()
    foreach ($raw in (Get-Content -LiteralPath $Path)) {
        $m = [regex]::Match($raw.TrimEnd("`r"), '^([0-9a-f]{64}) [ *](.+)$')
        if ($m.Success) { $list += ,([pscustomobject]@{ Sha = $m.Groups[1].Value; Path = $m.Groups[2].Value }) }
    }
    return ,$list
}
# Entries whose file under $Root has a different CR-stripped sha256 (or is missing). Empty = all match.
function Get-ShaListMismatch([string]$Root, $Entries) {
    $bad = @()
    foreach ($e in $Entries) {
        $p = Join-Path $Root ($e.Path -replace '/', [IO.Path]::DirectorySeparatorChar)
        if ((Get-ShaLf $p) -ne $e.Sha) { $bad += $e.Path }
    }
    return ,$bad
}
# config/starter-config.tsv: key<TAB>value<TAB>source<TAB>note. Split on single tabs by hand so an empty
# value cell stays an empty value. Skips comments (#), blank lines and the header row (key "key").
function Read-KitTsv([string]$Path) {
    $rows = @()
    foreach ($raw in (Get-Content -LiteralPath $Path -Encoding UTF8)) {
        $cells = $raw.TrimEnd("`r").Split("`t")
        $key = $cells[0].Trim()
        if (-not $key -or $key.StartsWith('#') -or $key -eq 'key') { continue }
        $value = ''; $src = ''; $note = ''
        if ($cells.Count -gt 1) { $value = $cells[1] }
        if ($cells.Count -gt 2) { $src = $cells[2] }
        if ($cells.Count -gt 3) { $note = $cells[3] }
        $rows += ,([pscustomobject]@{ Key = $key; Value = $value; Source = $src; Note = $note })
    }
    return ,$rows
}

# --- Config values ----------------------------------------------------------------------------------------------
# Parse JSON without PowerShell 7 unrolling a one-element array. Throws on invalid JSON.
function ConvertFrom-KitJson([string]$Text) {
    if ($PSVersionTable.PSVersion.Major -ge 7) { return ,(ConvertFrom-Json -InputObject $Text -NoEnumerate) }
    return ,(ConvertFrom-Json -InputObject $Text)
}
# A TSV value as `hermes config set` takes it: JSON when it parses, else true/false/null words, a quoted
# string, or the bare text.
function ConvertFrom-ConfigValue([string]$Value) {
    $s = $Value.Trim()
    if ($s -match '^(\[|\{|"|-?[0-9]|true$|false$|null$)') { try { return ,(ConvertFrom-KitJson $s) } catch {} }
    $low = $s.ToLower()
    if (@('true','yes','on') -contains $low) { return $true }
    if (@('false','no','off') -contains $low) { return $false }
    if (@('null','none','~') -contains $low) { return $null }
    if ($s.Length -ge 2 -and $s[0] -eq $s[-1] -and ($s[0] -eq [char]39 -or $s[0] -eq [char]34)) { return $s.Substring(1, $s.Length - 2) }
    return $s
}
function Test-IsNumber($x) { return ($x -is [int] -or $x -is [long] -or $x -is [double] -or $x -is [decimal] -or $x -is [single] -or $x -is [bigint]) }
function Test-ValueEqual($A, $B) {
    if ($null -eq $A -or $null -eq $B) { return ($null -eq $A -and $null -eq $B) }
    if ($A -is [bool] -or $B -is [bool]) { return (($A -is [bool]) -and ($B -is [bool]) -and ($A -eq $B)) }
    if ((Test-IsNumber $A) -and (Test-IsNumber $B)) { return ([double]$A -eq [double]$B) }
    if ($A -is [string] -or $B -is [string]) { return (($A -is [string]) -and ($B -is [string]) -and [string]::Equals($A, $B)) }
    if ($A -is [array] -or $B -is [array]) {
        if (-not (($A -is [array]) -and ($B -is [array]))) { return $false }
        if ($A.Count -ne $B.Count) { return $false }
        for ($i = 0; $i -lt $A.Count; $i++) { if (-not (Test-ValueEqual $A[$i] $B[$i])) { return $false } }
        return $true
    }
    if ($A -is [Management.Automation.PSCustomObject] -and $B -is [Management.Automation.PSCustomObject]) {
        $ka = @($A.PSObject.Properties | ForEach-Object { $_.Name } | Sort-Object)
        $kb = @($B.PSObject.Properties | ForEach-Object { $_.Name } | Sort-Object)
        if (($ka -join "`n") -cne ($kb -join "`n")) { return $false }
        foreach ($k in $ka) { if (-not (Test-ValueEqual $A.$k $B.$k)) { return $false } }
        return $true
    }
    return ("$A" -ceq "$B")
}
# Does the TSV value $Want equal what `hermes config get <key> --json` printed ($GotJson)?
function Test-ConfigSame([string]$Want, [string]$GotJson) {
    if ($null -eq $GotJson) { return $false }
    try { $g = ConvertFrom-KitJson $GotJson.Trim() } catch { return $false }
    return (Test-ValueEqual (ConvertFrom-ConfigValue $Want) $g)
}

# --- Versions ---------------------------------------------------------------------------------------------------
function ConvertTo-VersionParts([string]$V) {
    return @($V.Trim() -split '\.' | ForEach-Object { $d = ($_ -replace '[^0-9].*$',''); if ($d) { [int]$d } else { 0 } })
}
function Test-VersionAtLeast([string]$A, [string]$B) {
    $pa = ConvertTo-VersionParts $A
    $pb = ConvertTo-VersionParts $B
    for ($i = 0; $i -lt 4; $i++) {
        $x = 0; $y = 0
        if ($i -lt $pa.Count) { $x = [int]$pa[$i] }
        if ($i -lt $pb.Count) { $y = [int]$pb[$i] }
        if ($x -gt $y) { return $true }
        if ($x -lt $y) { return $false }
    }
    return $true
}
# 'pandas>=3.1.1,<3.2' -> Name pandas, Constraints @('>=3.1.1','<3.2').
function Split-Requirement([string]$Req) {
    $m = [regex]::Match($Req.Trim(), '^([A-Za-z0-9_.\-]+)(.*)$')
    $cons = @()
    foreach ($c in ($m.Groups[2].Value -split ',')) { if ($c.Trim()) { $cons += $c.Trim() } }
    return [pscustomobject]@{ Name = $m.Groups[1].Value; Constraints = $cons }
}
# Does version $Got meet one constraint ('>=3.1.1', '<3.2', '<=1', '>1', '==3.1.5')?
function Test-VersionConstraint([string]$Got, [string]$C) {
    $m = [regex]::Match($C.Trim(), '^([<>=!]+)\s*(.+)$')
    if (-not $m.Success) { return $false }
    $op = $m.Groups[1].Value; $v = $m.Groups[2].Value
    switch ($op) {
        '>=' { return (Test-VersionAtLeast $Got $v) }
        '<'  { return (-not (Test-VersionAtLeast $Got $v)) }
        '<=' { return (Test-VersionAtLeast $v $Got) }
        '>'  { return ((Test-VersionAtLeast $Got $v) -and ($Got -ne $v)) }
        '==' { return ($Got -eq $v) }
    }
    return $false
}

# --- Running programs --------------------------------------------------------------------------------------------
# One argument quoted for a Windows command line (CommandLineToArgvW rules). Characters cmd.exe acts on
# are quoted too, in case the hermes command is a .cmd launcher. An empty argument becomes "": Windows
# PowerShell 5.1 silently drops empty arguments to programs, and its own quoting strips the double
# quotes inside JSON values, so every hermes call goes through this.
function ConvertTo-WinArg([string]$A) {
    if ($A -eq '') { return '""' }
    if ($A -notmatch '[\s"<>|&^()%!,;=]') { return $A }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $bs = 0
    foreach ($ch in $A.ToCharArray()) {
        if ($ch -eq [char]92) { $bs++; continue }
        if ($ch -eq [char]34) { [void]$sb.Append([char]92, 2 * $bs + 1); [void]$sb.Append([char]34); $bs = 0; continue }
        if ($bs -gt 0) { [void]$sb.Append([char]92, $bs); $bs = 0 }
        [void]$sb.Append($ch)
    }
    if ($bs -gt 0) { [void]$sb.Append([char]92, 2 * $bs) }
    [void]$sb.Append('"')
    return $sb.ToString()
}
function Join-WinArgs([string[]]$ArgList) { return ((@($ArgList) | ForEach-Object { ConvertTo-WinArg $_ }) -join ' ') }

function Get-HermesExe { $c = Get-Command hermes -ErrorAction SilentlyContinue; if ($c) { return $c.Source }; return $null }
function Get-ClaudeExe { $c = Get-Command claude -ErrorAction SilentlyContinue; if ($c) { return $c.Source }; return $null }

# Run a program from the user's home folder with a time limit (seconds), output to files: a background
# Hermes gateway started by a command can keep a pipe open long after the command ends; a file can't
# hang us. Returns Out, Err and Exit (-1 = timed out or could not start).
function Invoke-Captured([string]$Exe, [string[]]$ArgList, [int]$Seconds = 600) {
    $outFile = Join-Path $LogDir ('run-' + [guid]::NewGuid().ToString('N') + '.txt')
    $res = [pscustomobject]@{ Out = ''; Err = ''; Exit = -1 }
    try {
        $p = Start-Process -FilePath $Exe -ArgumentList (Join-WinArgs $ArgList) -WorkingDirectory $env:USERPROFILE -NoNewWindow -PassThru `
             -RedirectStandardOutput $outFile -RedirectStandardError "$outFile.err"
        $null = $p.Handle   # keeps ExitCode readable after the process ends
        if ($p.WaitForExit($Seconds * 1000)) { $p.WaitForExit(); $res.Exit = $p.ExitCode }
        else {
            try { & taskkill /PID $p.Id /T /F 2>&1 | Out-Null } catch {}
            $res.Err = "[timed out after $Seconds s]`n"
        }
    } catch { $res.Err = "could not start ${Exe}: $($_.Exception.Message)`n" }
    if (Test-Path $outFile) { $res.Out = [IO.File]::ReadAllText($outFile) }
    if (Test-Path "$outFile.err") { $res.Err += [IO.File]::ReadAllText("$outFile.err") }
    Remove-Item $outFile, "$outFile.err" -ErrorAction SilentlyContinue
    return $res
}
# Run hermes (default limit 10 minutes); returns stdout+stderr as one string, sets $LastHermesExit and
# $LastHermesOut (stdout only). Never throws.
function Invoke-Hermes([string[]]$HArgs, [int]$Seconds = 600) {
    $exe = Get-HermesExe
    if (-not $exe) { $script:LastHermesExit = -1; $script:LastHermesOut = ''; return 'hermes command not found' }
    $r = Invoke-Captured $exe $HArgs $Seconds
    $script:LastHermesExit = $r.Exit
    $script:LastHermesOut = "$($r.Out)"
    $text = "$($r.Out)"
    if ($r.Err) { if ($text -and -not $text.EndsWith("`n")) { $text += "`n" }; $text += $r.Err }
    return $text.TrimEnd()
}
function Invoke-HermesTimed([string[]]$HArgs, [int]$Seconds) { return (Invoke-Hermes $HArgs $Seconds) }

# Always name the profile, the default one too: a bare `hermes` follows the sticky active profile,
# which the person may have switched. '' = Work (the default profile).
function Get-ProfileArgs([string]$Profile) { if ($Profile) { return @('-p', $Profile) }; return @('-p', 'default') }
function Get-ProfileName([string]$Profile) { if ($Profile) { return $Profile }; return 'Work' }
function Get-ProfileId([string]$Profile) { if ($Profile) { return $Profile }; return 'default' }
# Last line of `hermes config get <key>` in a profile (stdout only).
function Get-HermesConfig([string]$Profile, [string]$Key) {
    $null = Invoke-Hermes ((Get-ProfileArgs $Profile) + @('config', 'get', $Key)) 120
    return (@(("$LastHermesOut").Trim() -split "`n")[-1]).Trim()
}
# Last line of `hermes config get <key> --json` in a profile (a JSON value).
function Get-HermesConfigJson([string]$Profile, [string]$Key) {
    $null = Invoke-Hermes ((Get-ProfileArgs $Profile) + @('config', 'get', $Key, '--json')) 120
    return (@(("$LastHermesOut").Trim() -split "`n")[-1]).Trim()
}
# True when the plugin is enabled in the profile. --plain prints full names.
function Test-PluginEnabled([string]$Profile, [string]$Name) {
    foreach ($line in (Invoke-Hermes ((Get-ProfileArgs $Profile) + @('plugins', 'list', '--enabled', '--plain'))).Split("`n")) {
        $parts = @($line.Trim() -split '\s+')
        if ($parts.Count -gt 0 -and $parts[-1] -eq $Name) { return $true }
    }
    return $false
}
# A profile's home folder, from Hermes itself.
function Get-HermesHome([string]$Profile = '') {
    $null = Invoke-Hermes ((Get-ProfileArgs $Profile) + @('config', 'path')) 120
    $p = (@(("$LastHermesOut").Trim() -split "`n")[-1]).Trim()
    if ($p -and (Test-Path $p)) { return (Split-Path -Parent $p) }
    return $null
}

# --- git and patches --------------------------------------------------------------------------------------------
# git.exe: the one on PATH, else the PortableGit the Hermes installer staged under hermes\tools.
function Get-GitExe {
    $c = Get-Command git -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    $tools = Join-Path $HermesRoot 'tools'
    if (Test-Path $tools) {
        foreach ($d in (Get-ChildItem -Path $tools -Directory -Filter 'git-*' -ErrorAction SilentlyContinue)) {
            $g = Join-Path $d.FullName 'cmd\git.exe'
            if (Test-Path $g) { return $g }
        }
    }
    return $null
}
function Invoke-Git([string[]]$GArgs) {
    $git = Get-GitExe
    if (-not $git) { $script:LastGitExit = -1; return '' }
    $out = & $git @GArgs 2>&1 | ForEach-Object { "$_" }
    $script:LastGitExit = $LASTEXITCODE
    return ($out -join "`n")
}
# Changed, deleted and untracked (not ignored) files in a checkout; -1 when git can't tell.
function Get-ChangedFiles([string]$Dir) {
    $out = Invoke-Git @('-C', $Dir, 'status', '--porcelain', '--untracked-files=all')
    if ($LastGitExit -ne 0) { return $null }
    return ,@($out.Split("`n") | Where-Object { $_.Trim() })
}
function Get-ChangedCount([string]$Dir) {
    $f = Get-ChangedFiles $Dir
    if ($null -eq $f) { return -1 }
    return $f.Count
}

# Apply a kit patch inside $Dir, all files or none (git apply is atomic). The ceiling stops git from
# adopting a repository above the folder, which would silently skip paths. A CRLF checkout may need
# --ignore-whitespace. -Strip is git apply's -p (leading path parts to drop); -Reverse takes it back out.
# Returns $true on success; callers verify the result by hash.
function Invoke-KitPatch([string]$Dir, [string]$PatchFile, [int]$Strip = 1, [switch]$Reverse) {
    $git = Get-GitExe
    if (-not $git) { Say 'git.exe not found'; return $false }
    $oldCeil = $env:GIT_CEILING_DIRECTORIES
    $env:GIT_CEILING_DIRECTORIES = (Split-Path -Parent $Dir)
    Push-Location $Dir
    try {
        $base = @("-p$Strip"); if ($Reverse) { $base += '-R' }
        foreach ($ws in @($false, $true)) {
            $extra = @(); if ($ws) { $extra = @('--ignore-whitespace') }
            & $git apply --check @base @extra $PatchFile 2>&1 | Out-Null
            if ($LASTEXITCODE -eq 0) {
                & $git apply @base @extra $PatchFile 2>&1 | Out-Null
                return ($LASTEXITCODE -eq 0)
            }
        }
        Say (Protect-Text ((& $git apply --check @base $PatchFile 2>&1 | Select-Object -First 5 | ForEach-Object { "$_" }) -join "`n"))
        return $false
    } finally {
        Pop-Location
        $env:GIT_CEILING_DIRECTORIES = $oldCeil
    }
}

# --- Claude plugin ------------------------------------------------------------------------------------------------
# The plugin in a profile home: the three result hashes (CR stripped) and the pinned revision Hermes
# recorded when it installed it.
function Get-PluginFacts([string]$ProfileHome) {
    $id = Get-Lock 'PLUGIN_ID'
    $dir = Join-Path $ProfileHome "plugins\$id"
    $rev = ''
    $meta = Join-Path $ProfileHome 'plugins\.install-metadata.json'
    if (Test-Path $meta) {
        try {
            $j = Get-Content -LiteralPath $meta -Raw | ConvertFrom-Json
            $prop = $j.PSObject.Properties[$id]
            if ($prop -and $prop.Value.revision) { $rev = "$($prop.Value.revision)" }
        } catch {}
    }
    return [pscustomobject]@{
        Dir        = $dir
        Meta       = $meta
        Present    = (Test-Path (Join-Path $dir 'directsdk.py'))
        Directsdk  = ((Get-ShaLf (Join-Path $dir 'directsdk.py')) -eq (Get-Lock 'PLUGIN_DIRECTSDK_SHA256'))
        Init       = ((Get-ShaLf (Join-Path $dir '__init__.py')) -eq (Get-Lock 'PLUGIN_INIT_SHA256'))
        Setup      = ((Get-ShaLf (Join-Path $dir 'directsdk_setup.py')) -eq (Get-Lock 'PLUGIN_SETUP_SHA256'))
        Revision   = $rev
        RevisionOk = ($rev -eq (Get-Lock 'PLUGIN_SHA'))
    }
}
function Test-PluginComplete($Facts) { return [bool]($Facts.Directsdk -and $Facts.Init -and $Facts.Setup -and $Facts.RevisionOk) }
# The plugin patch files' sha256, read from patches/plugin/apply-v0235-directsdk.sh (WANT_PATCHFILES), the
# script the macOS stages run, after checking that script against PLUGIN_SCRIPT_SHA256. Returns a hashtable
# patch file name -> sha256, or $null when the script is not the pinned copy.
function Get-PluginPatchHashes {
    $sh = Join-Path $StarterRoot 'patches\plugin\apply-v0235-directsdk.sh'
    if ((Get-ShaLf $sh) -ne (Get-Lock 'PLUGIN_SCRIPT_SHA256')) { return $null }
    $text = [IO.File]::ReadAllText($sh)
    $names = @{ 'PLUGIN_PATCH' = 'directsdk-liveness-plugin.patch'; 'S36_PATCH' = 'directsdk-caller-identity.patch' }
    $map = @{}
    foreach ($k in $names.Keys) {
        $m = [regex]::Match($text, '\$' + $k + ':([0-9a-f]{64})')
        if ($m.Success) { $map[$names[$k]] = $m.Groups[1].Value }
    }
    if ($map.Count -ne 2) { return $null }
    return $map
}
# Windows port of patches/plugin/apply-v0235-directsdk.sh `apply` for one profile ('' = Work): back up,
# install the pinned plugin (only when directsdk.py/__init__.py/revision are not already right), apply the
# liveness patch (-p1) and the caller-identity patch (-p2), enable, then require all three result hashes
# (CR stripped) and the pinned revision. Re-running on a finished profile changes nothing. Fails the stage
# on any problem.
function Install-KitPlugin([string]$Profile) {
    $name = Get-ProfileName $Profile
    $pa = Get-ProfileArgs $Profile
    $id = Get-Lock 'PLUGIN_ID'; $src = Get-Lock 'PLUGIN_SOURCE'; $sha = Get-Lock 'PLUGIN_SHA'
    $hashes = Get-PluginPatchHashes
    if (-not $hashes) { Fail 'patches\plugin\apply-v0235-directsdk.sh is not the pinned copy (PLUGIN_SCRIPT_SHA256). The kit copy is damaged; do not use it.' }
    foreach ($f in $hashes.Keys) {
        if ((Get-ShaLf (Join-Path $StarterRoot "patches\plugin\$f")) -ne $hashes[$f]) { Fail "Patch file patches\plugin\$f changed. The kit copy is damaged; do not use it." }
    }
    $hh = Get-HermesHome $Profile
    if (-not $hh) { Fail "Could not find the $name profile folder." }
    $facts = Get-PluginFacts $hh
    if (Test-PluginComplete $facts) {
        Ok "${name}: plugin already at the pin with both patches (nothing changed)"
    } else {
        $bk = Join-Path $LogDir ("backup-plugin-$name-" + (Get-Date -Format 'yyyyMMdd-HHmmss'))
        New-Item -ItemType Directory -Force -Path $bk | Out-Null
        if (Test-Path $facts.Dir) { Copy-Item -LiteralPath $facts.Dir -Destination (Join-Path $bk 'plugin') -Recurse -Force }
        if (Test-Path $facts.Meta) { Copy-Item -LiteralPath $facts.Meta -Destination $bk -Force }
        if ($facts.Directsdk -and $facts.Init -and $facts.RevisionOk) {
            Info "${name}: pin and liveness patch already in place; not reinstalling"
        } else {
            Info "${name}: installing $src at $($sha.Substring(0,12))"
            $out = Invoke-Hermes ($pa + @('plugins', 'install', $src, '--ref', $sha, '--force', '--enable', '--yes-deps')) 900
            Set-Content -Path (Join-Path $LogDir "20-plugin-install-$name.log") -Value (Protect-Text $out) -Encoding UTF8
            if ($LastHermesExit -ne 0) { Say (Protect-Text (($out -split "`n" | Select-Object -Last 15) -join "`n")); Fail "Plugin install failed for $name (log: logs\20-plugin-install-$name.log)." }
            $facts = Get-PluginFacts $hh
            if (-not $facts.Present) { Fail "Plugin install reported success but $($facts.Dir)\directsdk.py is missing." }
            if (-not $facts.RevisionOk) { Fail "Installed plugin revision is '$($facts.Revision)', expected $sha. Not patching." }
            if (-not (Invoke-KitPatch $facts.Dir (Join-Path $StarterRoot 'patches\plugin\directsdk-liveness-plugin.patch') 1)) {
                Fail "Plugin liveness patch did not apply for $name. Earlier files are in logs\$(Split-Path -Leaf $bk)."
            }
            Ok "${name}: plugin pinned at $($sha.Substring(0,12)) and liveness patch applied"
        }
        $facts = Get-PluginFacts $hh
        if (-not $facts.Setup) {
            if (-not (Invoke-KitPatch $facts.Dir (Join-Path $StarterRoot 'patches\plugin\directsdk-caller-identity.patch') 2)) {
                Fail "Plugin caller-identity patch did not apply for $name. Earlier files are in logs\$(Split-Path -Leaf $bk)."
            }
            Ok "${name}: caller-identity patch applied"
        }
    }
    # A --force reinstall run without a terminal can leave the plugin disabled.
    if (-not (Test-PluginEnabled $Profile $id)) {
        $null = Invoke-Hermes ($pa + @('plugins', 'enable', '--no-allow-tool-override', $id))
        if (-not (Test-PluginEnabled $Profile $id)) { Fail "Plugin is not enabled in the $name profile." }
    }
    $facts = Get-PluginFacts $hh
    if (-not (Test-PluginComplete $facts)) {
        Fail ("${name}: plugin files are wrong after patching (directsdk.py {0}, __init__.py {1}, directsdk_setup.py {2}, revision {3}). Earlier files are in logs\backup-plugin-*. Stop and ask the person who shared this kit with you." -f $facts.Directsdk, $facts.Init, $facts.Setup, $facts.RevisionOk)
    }
    Ok "${name}: plugin verified (pinned revision, liveness and caller-identity patches by sha256, enabled)"
}
# The DirectSDK streaming support is upstream at v0.23.5 (providers\base.py, agent\turn_api_call.py), so
# the kit no longer patches the core for it; this checks both lines are there.
function Test-CoreStreaming([string]$Dir) {
    $a = Join-Path $Dir 'providers\base.py'; $b = Join-Path $Dir 'agent\turn_api_call.py'
    if (-not ((Test-Path $a) -and (Test-Path $b))) { return $false }
    return ([IO.File]::ReadAllText($a).Contains('supports_streaming: bool | None = field(default=None, kw_only=True)') -and
            [IO.File]::ReadAllText($b).Contains('streaming = getattr(profile, "supports_streaming", None)'))
}

# --- Python environments (documents, data) ------------------------------------------------------------------------
# `hermes pm environment` prints only the interpreter path on stdout (progress goes to stderr).
function Get-EnvPython([string]$Stdout) {
    $py = ''
    foreach ($l in ("$Stdout" -split "`n")) { $t = $l.Trim(); if ($t -match '(?i)python[0-9.]*(\.exe)?$') { $py = $t } }
    return $py
}
function Get-PyPackageVersion([string]$Py, [string]$Name) {
    $out = & $Py -I -c "import importlib.metadata as m; print(m.version('$Name'))" 2>$null
    if ($LASTEXITCODE -ne 0) { return '' }
    return ("$out").Trim()
}

# --- Desktop markers ------------------------------------------------------------------------------------------------
# Marker rules from assets/desktop-markers.sh, the one list both platforms use (pinned by
# DESKTOP_MARKERS_SHA256). Reads its rule lines `chk|absent|<switch function> ROW "what" 'regex' assets|main`,
# the options that set variables (`--starter) NO_S03=1; STARTER=1; shift ;;`), helper functions that pick
# chk or absent by a variable (`f() { if [ $VAR = 1 ]; then absent "$@"; else chk "$@"; fi; }`) and
# `if [ $VAR = 1 ]; then ... else ... fi` blocks around rules. $MarkerArgs = DESKTOP_MARKERS_ARGS.
function Get-DesktopMarkerRules([string]$ShPath, [string[]]$MarkerArgs = @()) {
    $lines = @(Get-Content -LiteralPath $ShPath | ForEach-Object { $_.TrimEnd("`r") })
    $on = @{}
    foreach ($line in $lines) {
        $o = [regex]::Match($line, '^\s*(--[a-z0-9-]+)\)(.*);;')
        if (-not $o.Success) { $o = [regex]::Match($line, '"(--[a-z0-9-]+)"\s*\]\s*&&\s*\{(.*)\}') }
        if ($o.Success -and ($MarkerArgs -contains $o.Groups[1].Value)) {
            foreach ($v in [regex]::Matches($o.Groups[2].Value, '([A-Za-z0-9_]+)=1')) { $on[$v.Groups[1].Value] = $true }
        }
    }
    $switchFns = @{}
    foreach ($line in $lines) {
        $f = [regex]::Match($line, '^\s*([A-Za-z0-9_]+)\(\)\s*\{\s*if \[ "?\$\{?([A-Za-z0-9_]+)\}?"? = "?1"? \]; then (chk|absent) "\$@"; else (chk|absent) "\$@"; fi; \}')
        if ($f.Success) { $switchFns[$f.Groups[1].Value] = @($f.Groups[2].Value, $f.Groups[3].Value, $f.Groups[4].Value) }
    }
    $rules = @(); $inIf = $false; $use = $true
    foreach ($line in $lines) {
        $m = [regex]::Match($line, '^\s*if \[ "?\$\{?([A-Za-z0-9_]+)\}?"? = "?1"? \]; then\s*$')
        if ($m.Success) { $use = [bool]$on[$m.Groups[1].Value]; $inIf = $true; continue }
        if ($inIf -and $line -match '^\s*else\s*$') { $use = -not $use; continue }
        if ($inIf -and $line -match '^\s*fi\s*$') { $inIf = $false; $use = $true; continue }
        $r = [regex]::Match($line, "^\s*([A-Za-z0-9_]+)\s+(\S+)\s+""([^""]*)""\s+'([^']*)'\s+(assets|main)\s*$")
        if (-not $r.Success -or -not $use) { continue }
        $kind = $r.Groups[1].Value
        if ($switchFns.ContainsKey($kind)) {
            $sf = $switchFns[$kind]
            if ($on[$sf[0]]) { $kind = $sf[1] } else { $kind = $sf[2] }
        }
        if ($kind -eq 'chk' -or $kind -eq 'absent') {
            # grep -E matches line by line: keep [^...] from matching across a newline here too.
            $rx = $r.Groups[4].Value.Replace('[^', '[^\n')
            $rules += ,([pscustomobject]@{ Kind = $kind; Row = $r.Groups[2].Value; What = $r.Groups[3].Value; Regex = $rx; Where = $r.Groups[5].Value })
        }
    }
    return ,$rules
}
# Check a built Desktop bundle's dist folder (...\resources\app.asar.unpacked\dist) against the rules.
# Returns Lines ("ok ..." / "MISS ..." / "FOUND ...") and Missing (rules that failed).
function Test-DesktopMarkers([string]$DistDir, $Rules) {
    $lines = @(); $miss = 0
    $latin1 = [Text.Encoding]::GetEncoding(28591)
    $assets = @()
    foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $DistDir 'assets') -Recurse -File -ErrorAction SilentlyContinue)) { $assets += ,([IO.File]::ReadAllText($f.FullName, $latin1)) }
    $main = ''
    $mainFile = Join-Path $DistDir 'electron-main.mjs'
    if (Test-Path $mainFile) { $main = [IO.File]::ReadAllText($mainFile, $latin1) }
    foreach ($r in $Rules) {
        $rx = New-Object System.Text.RegularExpressions.Regex($r.Regex)
        $found = $false
        if ($r.Where -eq 'main') { $found = $rx.IsMatch($main) }
        else { foreach ($t in $assets) { if ($rx.IsMatch($t)) { $found = $true; break } } }
        if ($r.Kind -eq 'chk') {
            if ($found) { $lines += "ok    $($r.Row) $($r.What)" } else { $lines += "MISS  $($r.Row) $($r.What)"; $miss++ }
        } else {
            if ($found) { $lines += "FOUND $($r.Row) $($r.What) (must be absent)"; $miss++ } else { $lines += "ok    $($r.Row) $($r.What) absent (declined)" }
        }
    }
    return [pscustomobject]@{ Lines = $lines; Missing = $miss; Assets = $assets.Count }
}
# The locally built Desktop app (Hermes.exe under the checkout's apps\desktop\release), or $null.
function Get-DesktopExe {
    $rel = Join-Path $HermesCheckout 'apps\desktop\release'
    foreach ($d in @('win-unpacked','win-arm64-unpacked','win-ia32-unpacked')) {
        $c = Join-Path $rel "$d\Hermes.exe"
        if (Test-Path $c) { return $c }
    }
    return $null
}
function Get-DesktopDist([string]$Exe) { return (Join-Path (Split-Path -Parent $Exe) 'resources\app.asar.unpacked\dist') }
