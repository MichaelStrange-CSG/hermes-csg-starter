# Hermes' isolated Python environments for documents and data, in both profiles (Hermes keeps them per
# profile: <profile home>\environments\<name>), built by Hermes itself; nothing is pip-installed into any
# Python:
#   documents = hermes -p <profile> pm environment documents <DOCUMENTS_ENV_ARGS>  (Excel/Word/PowerPoint/PDF)
#   data      = hermes -p <profile> pm environment data --requirement ...          (pandas, matplotlib, openpyxl)
# Versions are compared with VERSIONS.lock (documents: older = FAIL, newer = INFO; data: the requirement
# bounds). Same arguments every time, so a re-run reuses the same environment. First profile 2-5 minutes,
# the second is quicker (shared download cache).
. (Join-Path $PSScriptRoot 'lib.ps1')
Start-Stage '38-envs'
if (-not (Get-HermesExe)) { Fail 'hermes command not found. Run 10-hermes first.' }
$docArgs = @((Get-Lock 'DOCUMENTS_ENV_ARGS') -split '\s+' | Where-Object { $_ })
$expect = @((Get-Lock 'DOCUMENTS_EXPECT') -split '\|' | Where-Object { $_.Trim() })
$reqs = @((Get-Lock 'DATA_ENV_REQUIREMENTS') -split '\|' | Where-Object { $_.Trim() })
if ($docArgs.Count -eq 0 -or $expect.Count -eq 0 -or $reqs.Count -eq 0) { Fail 'VERSIONS.lock is missing DOCUMENTS_ENV_ARGS, DOCUMENTS_EXPECT or DATA_ENV_REQUIREMENTS.' }
$reqArgs = @(); foreach ($r in $reqs) { $reqArgs += @('--requirement', $r.Trim()) }

# Build (or reuse) one environment; returns its python.exe path. Fails the stage on error.
function New-KitEnv([string]$Profile, [string]$EnvName, [string[]]$EnvArgs) {
    $name = Get-ProfileName $Profile; $id = Get-ProfileId $Profile
    $log = Join-Path $LogDir "38-$EnvName-$id.log"
    Info "${name}: preparing the $EnvName environment (log: logs\38-$EnvName-$id.log)"
    $out = Invoke-Hermes ((Get-ProfileArgs $Profile) + @('pm', 'environment', $EnvName) + $EnvArgs) 1800
    Set-Content -Path $log -Value (Protect-Text $out) -Encoding UTF8
    if ($LastHermesExit -ne 0) {
        Get-Content $log -Tail 15 | ForEach-Object { Say $_ }
        Fail "${name}: could not build the $EnvName environment (log: logs\38-$EnvName-$id.log)."
    }
    $py = Get-EnvPython $LastHermesOut
    if (-not ($py -and (Test-Path -LiteralPath $py))) { Fail "${name}: the $EnvName environment did not report a working python (log: logs\38-$EnvName-$id.log)." }
    $ph = Get-HermesHome $Profile
    if ($ph -and -not $py.StartsWith($ph, [StringComparison]::OrdinalIgnoreCase)) { Warn "${name}: $EnvName environment is outside the profile folder ($(Protect-Text $py))." }
    return $py
}

foreach ($p in @('', 'home')) {
    $name = Get-ProfileName $p; $id = Get-ProfileId $p
    # --- documents ---------------------------------------------------------------------------------------
    $docPy = New-KitEnv $p 'documents' $docArgs
    foreach ($e in $expect) {
        $parts = @($e.Trim() -split '\s+')
        $lib = $parts[0]; $want = $parts[-1]
        $got = Get-PyPackageVersion $docPy $lib
        if (-not $got) { Fail "${name}: documents environment is missing $lib." }
        if ($got -eq $want) { continue }
        if (Test-VersionAtLeast $got $want) { Info "${name} documents: $lib $got (newer than the tested $want)" }
        else { Fail "${name} documents: $lib is $got, older than the tested $want." }
    }
    Ok "${name}: documents environment, $($expect.Count) libraries at the tested versions or newer"
    Set-Flag "DOCUMENTS_PY_$id" $docPy

    # --- data ----------------------------------------------------------------------------------------------
    $dataPy = New-KitEnv $p 'data' $reqArgs
    foreach ($r in $reqs) {
        $sr = Split-Requirement $r
        $got = Get-PyPackageVersion $dataPy $sr.Name
        if (-not $got) { Fail "${name}: data environment is missing $($sr.Name)." }
        foreach ($c in $sr.Constraints) {
            if (-not (Test-VersionConstraint $got $c)) { Fail "${name} data: $($sr.Name) $got does not meet $c." }
        }
        Say "  ${name} data: $($sr.Name) $got ($($sr.Constraints -join ','))"
    }
    Ok "${name}: data environment, $($reqs.Count) requirements met"
    Set-Flag "DATA_PY_$id" $dataPy
}
Complete-Stage
