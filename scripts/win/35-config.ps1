# 35-config: every row of config\starter-config.tsv (key<TAB>value<TAB>note) on BOTH profiles, Work (default)
# and home: written with `hermes -p <profile> config set` and read back with `config get --json`. model.*
# rows belong to stages 20/25/30 and are skipped. An empty value cell sets an empty string. Values already
# right are skipped, so a re-run changes nothing. Less than a minute.
. (Join-Path $PSScriptRoot 'lib.ps1')
Start-Stage '35-config'
$tsv = Join-Path $StarterRoot 'config\starter-config.tsv'
if (-not (Test-Path $tsv)) { Fail 'config\starter-config.tsv is missing from the kit. The kit copy is incomplete; do not continue.' }
$rows = Read-KitTsv $tsv
if ($rows.Count -eq 0) { Fail 'config\starter-config.tsv has no rows.' }

$setLog = Join-Path $LogDir '35-config-set.txt'
foreach ($p in @('', 'home')) {
    $name = Get-ProfileName $p; $pa = Get-ProfileArgs $p
    if (-not (Get-HermesHome $p)) { Fail "Profile $name has no folder. Run 30-profiles first." }
    $set = 0; $skip = 0
    foreach ($r in $rows) {
        if ($r.Key -like 'model.*') { Info "Skipped $($r.Key) (model settings belong to stages 20/25/30)"; $skip++; continue }
        if (Test-ConfigSame $r.Value (Get-HermesConfigJson $p $r.Key)) { $skip++; continue }
        $out = Invoke-Hermes ($pa + @('config', 'set', $r.Key, $r.Value))
        if ($LastHermesExit -ne 0) {
            # Keys Hermes reads but `config set` doesn't list (agent.reasoning_effort) need --force.
            $out += "`n" + (Invoke-Hermes ($pa + @('config', 'set', $r.Key, $r.Value, '--force')))
            if ($LastHermesExit -ne 0) {
                Set-Content -Path $setLog -Value (Protect-Text $out) -Encoding UTF8
                Fail "Could not set $($r.Key) in the $name profile (log: logs\35-config-set.txt)."
            }
            Info "${name}: $($r.Key) needed --force (a key Hermes reads but does not list)"
        }
        $got = Get-HermesConfigJson $p $r.Key
        if (-not (Test-ConfigSame $r.Value $got)) { Fail "${name}: $($r.Key) did not read back as $($r.Value) (got $got)." }
        $set++; Say "  ${name}: set $($r.Key)"
    }
    Ok "$name profile: $($rows.Count) settings checked ($set written, $skip already right or skipped)"
}
Remove-Item $setLog -ErrorAction SilentlyContinue
Set-Flag 'CONFIG_ROWS' "$($rows.Count)"
Complete-Stage
