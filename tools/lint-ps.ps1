# Parse-check every .ps1 in a folder, flag non-ASCII bytes (PowerShell 5.1 misreads them in BOM-less
# files), check that every VERSIONS.lock key the scripts read exists, and unit-test lib.ps1's helpers.
# Usage: pwsh -NoProfile -File tools/lint-ps.ps1 scripts/win
# The tests run on a temporary copy of the kit (scripts, VERSIONS.lock, patches, assets, config), so nothing
# is written into the kit folder. Tests that need git or python3 are skipped (and say so) without them.
param([string]$Dir = 'scripts/win')
$ErrorActionPreference = 'Continue'
$Dir = (Resolve-Path $Dir).Path
$KitRoot = (Resolve-Path (Join-Path $Dir '..\..')).Path
$script:bad = 0; $script:passed = 0; $script:skipped = 0
function Test-That([string]$Name, [bool]$Pass) {
    if ($Pass) { $script:passed++ } else { $script:bad++; Write-Host "TEST FAIL  $Name" }
}
function Skip-Test([string]$Name) { $script:skipped++; Write-Host "TEST SKIP  $Name" }

# --- Parse and ASCII ----------------------------------------------------------------------------------------
$files = @(Get-ChildItem $Dir -Filter *.ps1) + @(Get-Item $PSCommandPath)
foreach ($f in $files) {
    $tokens = $null; $errs = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errs)
    $nonAscii = @([IO.File]::ReadAllBytes($f.FullName) | Where-Object { $_ -gt 127 }).Count
    if ($errs.Count -gt 0) { $script:bad++; Write-Host "PARSE ERRORS $($f.Name):"; $errs | ForEach-Object { Write-Host "   line $($_.Extent.StartLineNumber): $($_.Message)" } }
    elseif ($nonAscii -gt 0) { $script:bad++; Write-Host "NON-ASCII $($f.Name): $nonAscii bytes" }
    else { Write-Host "ok  $($f.Name)" }
}

# --- Temporary kit copy --------------------------------------------------------------------------------------
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('lint-ps-' + [guid]::NewGuid().ToString('N'))
$kit = Join-Path $tmp 'kit'
New-Item -ItemType Directory -Force -Path (Join-Path $kit 'scripts') | Out-Null
Copy-Item -Recurse $Dir (Join-Path $kit 'scripts\win')
Copy-Item (Join-Path $KitRoot 'VERSIONS.lock') $kit
Add-Content -Path (Join-Path $kit 'VERSIONS.lock') -Value "`n#LINT_COMMENTED_KEY=v1`r`nLINT_CRLF_KEY=v2`r" -NoNewline
foreach ($d in @('patches', 'assets', 'config')) { if (Test-Path (Join-Path $KitRoot $d)) { Copy-Item -Recurse (Join-Path $KitRoot $d) (Join-Path $kit $d) } }
if (-not $env:LOCALAPPDATA) { $env:LOCALAPPDATA = Join-Path $tmp 'localappdata' }
if (-not $env:USERPROFILE)  { $env:USERPROFILE = Join-Path $tmp 'home'; New-Item -ItemType Directory -Force -Path $env:USERPROFILE | Out-Null }
if (-not $env:USERNAME)     { $env:USERNAME = 'tester' }
$w = Join-Path $tmp 'work'; New-Item -ItemType Directory -Force -Path $w | Out-Null
. (Join-Path $kit 'scripts\win\lib.ps1')

# --- VERSIONS.lock keys the scripts read --------------------------------------------------------------------------
$keys = @{}
foreach ($f in (Get-ChildItem $Dir -Filter *.ps1)) {
    foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), "Get-Lock '([A-Z0-9_]+)'")) { $keys[$m.Groups[1].Value] = $true }
}
foreach ($k in ($keys.Keys | Sort-Object)) {
    $v = Get-Lock $k
    if (-not $v -or $v -eq 'TODO') { $script:bad++; Write-Host "LOCK KEY MISSING OR TODO: $k" }
}
foreach ($k in @('HERMES_COMMIT','PLUGIN_SHA')) { Test-That "$k is a 40-hex commit" ((Get-Lock $k) -match '^[0-9a-f]{40}$') }
foreach ($k in @('HERMES_INSTALL_PS1_SHA256','PLUGIN_DIRECTSDK_SHA256','PLUGIN_INIT_SHA256','PLUGIN_SETUP_SHA256','PLUGIN_SCRIPT_SHA256','DESKTOP_MARKERS_SHA256')) {
    Test-That "$k is a sha256" ((Get-Lock $k) -match '^[0-9a-f]{64}$')
}

# --- Versions ----------------------------------------------------------------------------------------------------
foreach ($t in @(@('2.1.300','2.1.293',$true), @('2.1.293','2.1.293',$true), @('2.1.29','2.1.293',$false),
                 @('2.2.0','2.1.293',$true), @('1.9.999','2.1.293',$false), @('3.11.2rc1','3.11.2',$true))) {
    Test-That "version $($t[0]) >= $($t[1])" ((Test-VersionAtLeast $t[0] $t[1]) -eq $t[2])
}
$sr = Split-Requirement 'pandas>=3.1.1,<3.2'
Test-That 'requirement name' ($sr.Name -eq 'pandas')
Test-That 'requirement constraints' (($sr.Constraints -join '|') -eq '>=3.1.1|<3.2')
Test-That 'requirement ==' (((Split-Requirement 'openpyxl==3.1.5').Constraints -join '') -eq '==3.1.5')
foreach ($t in @(@('3.1.4','>=3.1.1',$true), @('3.1.0','>=3.1.1',$false), @('3.1.9','<3.2',$true), @('3.2.0','<3.2',$false),
                 @('3.2','<3.2',$false), @('3.1.5','==3.1.5',$true), @('3.1.6','==3.1.5',$false), @('3.12.0','<3.12',$false),
                 @('3.11.2','<=3.11.2',$true), @('3.11.3','<=3.11.2',$false), @('2.0','>1.9',$true), @('1.9','>1.9',$false), @('1','~=1',$false))) {
    Test-That "constraint $($t[0]) $($t[1])" ((Test-VersionConstraint $t[0] $t[1]) -eq $t[2])
}
foreach ($req in ((Get-Lock 'DATA_ENV_REQUIREMENTS') -split '\|')) {
    $q = Split-Requirement $req
    Test-That "lock requirement parses: $req" (($q.Name -match '^[a-z]') -and ($q.Constraints.Count -ge 1) -and (@($q.Constraints | Where-Object { $_ -notmatch '^(>=|<=|==|<|>)[0-9]' }).Count -eq 0))
}

# --- Hashes --------------------------------------------------------------------------------------------------------
$probe = Join-Path $w 'crlf-probe.txt'
[IO.File]::WriteAllText($probe, "a`r`nb`r`n"); $h1 = Get-ShaLf $probe
[IO.File]::WriteAllText($probe, "a`nb`n");     $h2 = Get-ShaLf $probe
Test-That 'Get-ShaLf: CRLF and LF hash the same' ($h1 -eq $h2)
Test-That 'Get-ShaLf: known value (sha256 of "a\nb\n")' ($h2 -eq '911169ddaaf146aff539f58c26c489af3b892dff0fe283c1c264c65ae5aa59a2')
Test-That 'Get-FileSha: same as Get-ShaLf on an LF file' ((Get-FileSha $probe) -eq $h2)
Test-That 'Get-ShaLf: missing file is empty' ((Get-ShaLf (Join-Path $w 'nope')) -eq '')

# --- Lock, ORDER.txt, tree list, TSV --------------------------------------------------------------------------------
Test-That 'Get-Lock reads HERMES_COMMIT' ((Get-Lock 'HERMES_COMMIT') -ne '')
Test-That 'Get-Lock ignores commented-out keys' ((Get-Lock 'LINT_COMMENTED_KEY') -eq '')
Test-That 'Get-Lock reads a key after a CRLF line' ((Get-Lock 'LINT_CRLF_KEY') -eq 'v2')
$ord = Join-Path $w 'ORDER.txt'
[IO.File]::WriteAllText($ord, "# comment`r`n`r`n10885bb4b371  a.patch`r`n  85AC904B8F06   b.patch  `n")
$o = Read-PatchOrder $ord
Test-That 'Read-PatchOrder: two entries, CRLF and comments skipped' ($o.Count -eq 2 -and $o[0].File -eq 'a.patch' -and $o[1].Sha12 -eq '85ac904b8f06' -and $o[1].File -eq 'b.patch')
$realOrder = Join-Path $kit 'patches\core\ORDER.txt'
if (Test-Path $realOrder) {
    $ro = Read-PatchOrder $realOrder
    Test-That "ORDER.txt has CORE_PATCH_COUNT ($(Get-Lock 'CORE_PATCH_COUNT')) entries" ($ro.Count -eq [int](Get-Lock 'CORE_PATCH_COUNT'))
    foreach ($e in $ro) {
        $pf = Join-Path $kit "patches\core\$($e.File)"
        Test-That "ORDER.txt entry matches its patch file: $($e.File)" ((Test-Path $pf) -and ((Get-ShaLf $pf).Substring(0,12) -eq $e.Sha12))
    }
} else { Skip-Test 'patches/core/ORDER.txt not in the kit' }
$tl = Join-Path $w 'tree.sha256'
[IO.File]::WriteAllText($tl, ('a' * 64) + "  dir/one.py`r`n" + ('b' * 64) + " *two.ts`nnot a line`n")
$t = Read-ShaList $tl
Test-That 'Read-ShaList: two entries' ($t.Count -eq 2 -and $t[0].Path -eq 'dir/one.py' -and $t[1].Path -eq 'two.ts')
New-Item -ItemType Directory -Force -Path (Join-Path $w 'root\dir') | Out-Null
[IO.File]::WriteAllText((Join-Path $w 'root\dir\one.py'), "x`r`ny`r`n")
$lfSha = (Get-ShaLf (Join-Path $w 'root\dir\one.py'))
$mm = Get-ShaListMismatch (Join-Path $w 'root') @([pscustomobject]@{ Sha = $lfSha; Path = 'dir/one.py' }, [pscustomobject]@{ Sha = ('c' * 64); Path = 'gone.py' })
Test-That 'Get-ShaListMismatch: CRLF file matches, missing file listed' ($mm.Count -eq 1 -and $mm[0] -eq 'gone.py')
$realTree = Join-Path $kit 'patches\core\STARTER-TREE.sha256'
if (Test-Path $realTree) { Test-That "STARTER-TREE.sha256 has CORE_TREE_FILES ($(Get-Lock 'CORE_TREE_FILES')) entries" ((Read-ShaList $realTree).Count -eq [int](Get-Lock 'CORE_TREE_FILES')) }
else { Skip-Test 'patches/core/STARTER-TREE.sha256 not in the kit' }
$tsvf = Join-Path $w 'c.tsv'
[IO.File]::WriteAllText($tsvf, "# comment`r`nkey`tvalue`tsource`tnote`r`nupdates.check`tfalse`tS01`tnote one`r`nmemory.provider`t`tS08`tempty value`nlist.key`t[""a"",""b""]`tS04`n`r`nonly.key`n")
$rows = Read-KitTsv $tsvf
Test-That 'Read-KitTsv: four rows' ($rows.Count -eq 4)
Test-That 'Read-KitTsv: values' ($rows[0].Key -eq 'updates.check' -and $rows[0].Value -eq 'false' -and $rows[0].Source -eq 'S01' -and $rows[0].Note -eq 'note one')
Test-That 'Read-KitTsv: empty value stays empty' ($rows[1].Key -eq 'memory.provider' -and $rows[1].Value -eq '' -and $rows[1].Source -eq 'S08')
Test-That 'Read-KitTsv: JSON value kept' ($rows[2].Value -eq '["a","b"]')
Test-That 'Read-KitTsv: key-only row' ($rows[3].Key -eq 'only.key' -and $rows[3].Value -eq '')
$realTsv = Join-Path $kit 'config\starter-config.tsv'
if (Test-Path $realTsv) {
    $rr = Read-KitTsv $realTsv
    Test-That "config/starter-config.tsv has rows ($($rr.Count))" ($rr.Count -gt 0)
    foreach ($r in $rr) {
        Test-That "starter-config.tsv key looks like a config key: $($r.Key)" ($r.Key -match '^[A-Za-z0-9_]+(\.[A-Za-z0-9_\-]+)+$')
        $v = $r.Value.Trim()
        if ($v.StartsWith('[') -or $v.StartsWith('{')) {
            $okJson = $true; try { $null = ConvertFrom-KitJson $v } catch { $okJson = $false }
            Test-That "starter-config.tsv JSON value parses: $($r.Key)" $okJson
        }
        Test-That "starter-config.tsv value equals itself as JSON: $($r.Key)" (Test-ConfigSame $r.Value (ConvertTo-Json -InputObject (ConvertFrom-ConfigValue $r.Value) -Compress -Depth 10))
    }
} else { Skip-Test 'config/starter-config.tsv not in the kit yet' }

# --- Config value comparison ------------------------------------------------------------------------------------------
foreach ($c in @(
        @('false', 'false', $true), @('false', 'true', $false), @('False', 'false', $true), @('no', 'false', $true),
        @('8800', '8800', $true), @('8800', '8800.0', $true), @('8800', '"8800"', $false), @('900', '901', $false),
        @('', '""', $true), @('', 'null', $false), @('null', 'null', $true), @('~', 'null', $true),
        @('high', '"high"', $true), @('"high"', '"high"', $true), @("'high'", '"high"', $true), @('High', '"high"', $false),
        @('["computer_use"]', '["computer_use"]', $true), @('["computer_use"]', '"computer_use"', $false),
        @('[]', '[]', $true), @('[]', 'null', $false), @('["a","b"]', '["b","a"]', $false), @('["a","b"]', '[ "a", "b" ]', $true),
        @('{"a":1,"b":[true]}', '{"b":[true],"a":1}', $true), @('{"a":1}', '{"a":2}', $false),
        @('true', 'not json', $false), @('x', '', $false))) {
    Test-That "config same: '$($c[0])' vs '$($c[1])'" ((Test-ConfigSame $c[0] $c[1]) -eq $c[2])
}

# --- Command-line quoting ---------------------------------------------------------------------------------------------
foreach ($c in @(@('plain', 'plain'), @('', '""'), @('a b', '"a b"'), @('["x"]', '"[\"x\"]"'), @('C:\a b\', '"C:\a b\\"'),
                 @('C:\nospace\', 'C:\nospace\'), @('a\"b', '"a\\\"b"'), @('pandas>=3.1,<3.2', '"pandas>=3.1,<3.2"'), @('x&y', '"x&y"'))) {
    Test-That "ConvertTo-WinArg [$($c[0])]" ((ConvertTo-WinArg $c[0]) -ceq $c[1])
}
$py3 = Get-Command python3 -ErrorAction SilentlyContinue
if ($py3) {
    $want = @('config', 'set', 'tools.x', '["a","b c"]', '', 'C:\a b\', 'p>=1,<2', 'x&y', 'it''s', 'tab	in', 'back\\slash')
    $r = Invoke-Captured $py3.Source (@('-I', '-c', 'import json,sys; print(json.dumps(sys.argv[1:]))') + $want) 60
    $got = $null; try { $got = ConvertFrom-KitJson $r.Out.Trim() } catch {}
    Test-That 'Invoke-Captured passes every argument unchanged (round trip through a real process)' (($r.Exit -eq 0) -and (Test-ValueEqual ([object[]]$want) $got))
    $r2 = Invoke-Captured $py3.Source @('-I', '-c', 'import sys; sys.stderr.write("E\n"); sys.exit(3)') 60
    Test-That 'Invoke-Captured: exit code and stderr' ($r2.Exit -eq 3 -and $r2.Err.Trim() -eq 'E')
    $r3 = Invoke-Captured $py3.Source @('-I', '-c', 'import time; time.sleep(30)') 2
    Test-That 'Invoke-Captured: time limit' ($r3.Exit -eq -1 -and $r3.Err -match 'timed out')
} else { Skip-Test 'Invoke-Captured round trip (no python3 on PATH)' }

# --- Profiles: the Work profile is always named (-p default), never left to the sticky active profile ------------------
Test-That 'Get-ProfileArgs Work' (((Get-ProfileArgs '') -join ' ') -eq '-p default')
Test-That 'Get-ProfileArgs home' (((Get-ProfileArgs 'home') -join ' ') -eq '-p home')
Test-That 'Get-ProfileName / Get-ProfileId' ((Get-ProfileName '') -eq 'Work' -and (Get-ProfileId '') -eq 'default' -and (Get-ProfileName 'home') -eq 'home' -and (Get-ProfileId 'home') -eq 'home')
$bare = @()
foreach ($f in (Get-ChildItem $Dir -Filter *.ps1)) {
    $i = 0
    foreach ($line in [IO.File]::ReadAllLines($f.FullName)) {
        $i++
        if ($line -match "Invoke-Hermes(Timed)? @\('(config|plugins|profile|chat|sessions|pm|desktop)'") { $bare += "$($f.Name):$i" }
    }
}
Test-That "every hermes call names its profile (bare calls: $($bare -join ' '))" ($bare.Count -eq 0)

# --- Environments ------------------------------------------------------------------------------------------------------
Test-That 'Get-EnvPython: Windows path, last line' ((Get-EnvPython "C:\Users\x\AppData\Local\hermes\environments\documents\g1\venv\Scripts\python.exe`r`n") -eq 'C:\Users\x\AppData\Local\hermes\environments\documents\g1\venv\Scripts\python.exe')
Test-That 'Get-EnvPython: POSIX path' ((Get-EnvPython "/h/.hermes/environments/data/g2/venv/bin/python`n") -eq '/h/.hermes/environments/data/g2/venv/bin/python')
Test-That 'Get-EnvPython: nothing' ((Get-EnvPython "error: something`n") -eq '')

# --- Desktop markers ----------------------------------------------------------------------------------------------------
$realSh = Join-Path $kit 'assets\desktop-markers.sh'
if (Test-Path $realSh) {
    Test-That 'desktop-markers.sh is the pinned copy' ((Get-ShaLf $realSh) -eq (Get-Lock 'DESKTOP_MARKERS_SHA256'))
    $nRules = @(Get-Content $realSh | Where-Object { $_ -match "^\s*(chk|absent|chk_or_absent)\s+\S+\s+""" }).Count
    $lockArgs = @((Get-Lock 'DESKTOP_MARKERS_ARGS') -split '\s+' | Where-Object { $_ })
    $rk = Get-DesktopMarkerRules $realSh $lockArgs
    Test-That "markers ($lockArgs): one rule per active marker line" ($rk.Count -eq ($nRules - 1))
    $abs = (@($rk | Where-Object { $_.Kind -eq 'absent' } | ForEach-Object { $_.Row }) -join ',')
    Test-That "markers ($lockArgs): absent rows S03,S77,S77 (got $abs)" ($abs -eq 'S03,S77,S77')
    $rf = Get-DesktopMarkerRules $realSh @()
    Test-That 'markers (full stack): nothing absent' (@($rf | Where-Object { $_.Kind -eq 'absent' }).Count -eq 0 -and $rf.Count -eq ($nRules - 1))
    $rn = Get-DesktopMarkerRules $realSh @('--no-s03')
    Test-That 'markers (--no-s03): only S03 absent' ((@($rn | Where-Object { $_.Kind -eq 'absent' } | ForEach-Object { $_.Row }) -join ',') -eq 'S03')
    foreach ($r in $rk) { $okRx = $true; try { $null = New-Object System.Text.RegularExpressions.Regex($r.Regex) } catch { $okRx = $false }; Test-That "marker regex compiles: $($r.Row) $($r.What)" $okRx }
} else { Skip-Test 'assets/desktop-markers.sh not in the kit' }
# Old-style option line and if/else block, plus a synthetic bundle.
$fsh = Join-Path $w 'markers.sh'
[IO.File]::WriteAllText($fsh, @'
[ "${1:-}" = "--no-x" ] && { NO_X=1; shift; }
if [ $NO_X = 1 ]; then
absent X1 "x marker"            'x-marker'          assets
else
chk X1 "x marker"               'x-marker'          assets
fi
chk Y1 "y in main"              'payload\.y\(\)'     main
chk Z1 "z bounded"              'open:[^}]{0,10}close' assets
'@)
$fr = Get-DesktopMarkerRules $fsh @('--no-x')
Test-That 'synthetic markers: 3 rules, X1 absent' ($fr.Count -eq 3 -and $fr[0].Kind -eq 'absent' -and $fr[1].Where -eq 'main')
$dist = Join-Path $w 'dist'; New-Item -ItemType Directory -Force -Path (Join-Path $dist 'assets\sub') | Out-Null
[IO.File]::WriteAllText((Join-Path $dist 'assets\sub\a.js'), "var a=1;open:abc`nclose;")
[IO.File]::WriteAllText((Join-Path $dist 'electron-main.mjs'), 'x=payload.y();')
$res = Test-DesktopMarkers $dist $fr
Test-That 'synthetic bundle: Z1 must not match across a newline (grep -E is line based)' ($res.Missing -eq 1 -and ($res.Lines -join '|') -match 'MISS  Z1')
[IO.File]::WriteAllText((Join-Path $dist 'assets\sub\a.js'), "var a=1;open:abc close;")
$res = Test-DesktopMarkers $dist $fr
Test-That 'synthetic bundle: all good' ($res.Missing -eq 0 -and $res.Assets -eq 1)
[IO.File]::WriteAllText((Join-Path $dist 'assets\b.js'), 'has x-marker here')
$res = Test-DesktopMarkers $dist $fr
Test-That 'synthetic bundle: a declined marker present fails' ($res.Missing -eq 1 -and ($res.Lines -join '|') -match 'FOUND X1')

# --- Plugin ------------------------------------------------------------------------------------------------------------
$ph = Get-PluginPatchHashes
if ($ph) {
    Test-That 'plugin patch hashes from apply-v0235-directsdk.sh: liveness' ($ph['directsdk-liveness-plugin.patch'] -eq (Get-ShaLf (Join-Path $kit 'patches\plugin\directsdk-liveness-plugin.patch')))
    Test-That 'plugin patch hashes from apply-v0235-directsdk.sh: caller identity' ($ph['directsdk-caller-identity.patch'] -eq (Get-ShaLf (Join-Path $kit 'patches\plugin\directsdk-caller-identity.patch')))
} else { Test-That 'apply-v0235-directsdk.sh matches PLUGIN_SCRIPT_SHA256 and lists both patch hashes' $false }
$id = Get-Lock 'PLUGIN_ID'
$phome = Join-Path $w 'profile'; New-Item -ItemType Directory -Force -Path (Join-Path $phome "plugins\$id") | Out-Null
[IO.File]::WriteAllText((Join-Path $phome 'plugins\.install-metadata.json'), "{ ""$id"": { ""revision"": ""$(Get-Lock 'PLUGIN_SHA')"" }, ""other"": { ""revision"": ""x"" } }")
[IO.File]::WriteAllText((Join-Path $phome "plugins\$id\directsdk.py"), 'x')
$pf = Get-PluginFacts $phome
Test-That 'Get-PluginFacts: revision read, files not matching' ($pf.RevisionOk -and $pf.Present -and -not $pf.Directsdk -and -not (Test-PluginComplete $pf))
$core = Join-Path $w 'core'; New-Item -ItemType Directory -Force -Path (Join-Path $core 'providers'), (Join-Path $core 'agent') | Out-Null
[IO.File]::WriteAllText((Join-Path $core 'providers\base.py'), "x`r`n    supports_streaming: bool | None = field(default=None, kw_only=True)`r`n")
[IO.File]::WriteAllText((Join-Path $core 'agent\turn_api_call.py'), "    streaming = getattr(profile, ""supports_streaming"", None)`n")
Test-That 'Test-CoreStreaming: both lines found' (Test-CoreStreaming $core)
[IO.File]::WriteAllText((Join-Path $core 'agent\turn_api_call.py'), "nothing`n")
Test-That 'Test-CoreStreaming: missing line' (-not (Test-CoreStreaming $core))

# --- Invoke-KitPatch on CRLF files --------------------------------------------------------------------------------------------
if (Get-GitExe) {
    $pd = Join-Path $w 'patchdir'; New-Item -ItemType Directory -Force -Path (Join-Path $pd 'sub') | Out-Null
    $orig = "line one`nline two`nline three`n"
    $patch1 = Join-Path $w 'p1.patch'
    [IO.File]::WriteAllText($patch1, "diff --git a/sub/f.txt b/sub/f.txt`n--- a/sub/f.txt`n+++ b/sub/f.txt`n@@ -1,3 +1,4 @@`n line one`n+line inserted`n line two`n line three`n")
    $target = Join-Path $pd 'sub\f.txt'
    [IO.File]::WriteAllText($target, $orig.Replace("`n", "`r`n"))
    $before = Get-ShaLf $target
    Test-That 'Invoke-KitPatch: LF patch onto a CRLF file' (Invoke-KitPatch $pd $patch1 1)
    [IO.File]::WriteAllText((Join-Path $w 'want.txt'), "line one`nline inserted`nline two`nline three`n")
    Test-That 'Invoke-KitPatch: result equals the LF result (CR stripped)' ((Get-ShaLf $target) -eq (Get-ShaLf (Join-Path $w 'want.txt')))
    Test-That 'Invoke-KitPatch: second apply refused' (-not (Invoke-KitPatch $pd $patch1 1))
    Test-That 'Invoke-KitPatch -Reverse' (Invoke-KitPatch $pd $patch1 1 -Reverse)
    Test-That 'Invoke-KitPatch -Reverse restores the file' ((Get-ShaLf $target) -eq $before)
    $patch2 = Join-Path $w 'p2.patch'
    [IO.File]::WriteAllText($patch2, "diff --git a/plug/sub/f.txt b/plug/sub/f.txt`n--- a/plug/sub/f.txt`n+++ b/plug/sub/f.txt`n@@ -1,3 +1,3 @@`n line one`n-line two`n+line 2`n line three`n")
    Test-That 'Invoke-KitPatch -Strip 2' (Invoke-KitPatch $pd $patch2 2)
    Test-That 'Invoke-KitPatch -Strip 2 result' (([IO.File]::ReadAllText($target) -replace "`r", '') -eq "line one`nline 2`nline three`n")
    Test-That 'Invoke-KitPatch: a patch that does not fit is refused and changes nothing' ((-not (Invoke-KitPatch $pd $patch1 1)) -and (([IO.File]::ReadAllText($target) -replace "`r", '') -eq "line one`nline 2`nline three`n"))
    $old = $env:GIT_CEILING_DIRECTORIES
    Test-That 'Invoke-KitPatch restores GIT_CEILING_DIRECTORIES' ($env:GIT_CEILING_DIRECTORIES -eq $old)
} else { Skip-Test 'Invoke-KitPatch (no git on PATH)' }

Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
Write-Host "tests passed: $passed  skipped: $skipped"
Write-Host "problems: $bad"
exit $bad
