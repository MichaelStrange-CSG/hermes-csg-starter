# The kit's core + Desktop patch stack (patches\core\ORDER.txt, in order) on the pinned Hermes checkout,
# then every file in patches\core\STARTER-TREE.sha256 must match (CR stripped, so a CRLF checkout counts).
# All patches or none: a patch that does not apply takes the ones before it back out. A re-run on a
# matching tree changes nothing. A checkout with any other local change is refused (never mixed with
# someone's edits). Must run before 40-desktop, which builds the app from this code.
. (Join-Path $PSScriptRoot 'lib.ps1')
Start-Stage '15-patches'
$pin = Get-Lock 'HERMES_COMMIT'
$dir = Join-Path $StarterRoot 'patches\core'
$orderFile = Join-Path $dir 'ORDER.txt'; $treeFile = Join-Path $dir 'STARTER-TREE.sha256'
$wantN = [int](Get-Lock 'CORE_PATCH_COUNT'); $wantFiles = [int](Get-Lock 'CORE_TREE_FILES')
$ha = $HermesCheckout
if (-not (Get-GitExe)) { Fail 'git.exe not found (the Hermes installer normally provides it). Run 10-hermes first.' }
$head = (Invoke-Git @('-C', $ha, 'rev-parse', 'HEAD')).Trim()
if ($head -ne $pin) { Fail "Hermes is not at the pinned commit $($pin.Substring(0,12)); not patching it. Run 10-hermes first." }

# --- The patch files themselves ---------------------------------------------------------------------------
if (-not ((Test-Path $orderFile) -and (Test-Path $treeFile))) { Fail 'patches\core\ORDER.txt or STARTER-TREE.sha256 is missing. The kit copy is incomplete; do not continue.' }
$patches = @()
foreach ($e in (Read-PatchOrder $orderFile)) {
    $pf = Join-Path $dir $e.File
    if (-not (Test-Path $pf)) { Fail "Patch file missing from the kit: patches\core\$($e.File)" }
    $got = (Get-ShaLf $pf).Substring(0, 12)
    if ($got -ne $e.Sha12) { Fail "Patch file patches\core\$($e.File) changed (sha256 starts $got, expected $($e.Sha12)). The kit copy is damaged; do not use it." }
    $patches += $e.File
}
if ($patches.Count -ne $wantN) { Fail "ORDER.txt lists $($patches.Count) patches; VERSIONS.lock says $wantN." }
$tree = Read-ShaList $treeFile
if ($tree.Count -ne $wantFiles) { Fail "STARTER-TREE.sha256 has $($tree.Count) lines; VERSIONS.lock says $wantFiles." }
Ok "$($patches.Count) patch files and the $($tree.Count)-file tree list match the kit's checksums"

function Test-TreeMatches { return ((Get-ShaListMismatch $ha $tree).Count -eq 0) }

# --- Already applied? ----------------------------------------------------------------------------------------
$n0 = Get-ChangedCount $ha
if ($n0 -lt 0) { Fail 'git could not read the state of the Hermes checkout.' }
if ((Test-TreeMatches) -and ($n0 -eq $wantFiles)) {
    Ok "Patch stack already applied: $wantFiles files identical to the tested tree (nothing changed)"
    Set-Flag 'PATCHES' "$wantN patches, $wantFiles files verified"
    Complete-Stage
}
if ($n0 -ne 0) {
    $changed = Get-ChangedFiles $ha
    $list = Join-Path $LogDir '15-changed-files.txt'
    Set-Content -Path $list -Value (Protect-Text ($changed -join "`n")) -Encoding UTF8
    $changed | Select-Object -First 10 | ForEach-Object { Say (Protect-Text "    $_") }
    Fail "The Hermes code has $n0 changed or extra files that do not match the tested patch stack (a partly applied stack or other edits; list in logs\15-changed-files.txt). Not patching over them. Ask the person who shared this kit with you."
}

# --- Apply in order --------------------------------------------------------------------------------------------
$applied = New-Object System.Collections.Generic.List[string]
function Undo-Applied {
    for ($i = $applied.Count - 1; $i -ge 0; $i--) {
        if (-not (Invoke-KitPatch $ha (Join-Path $dir $applied[$i]) 1 -Reverse)) { Warn "Could not take $($applied[$i]) back out." }
    }
    $left = Get-ChangedCount $ha
    if ($left -ne 0) { Warn "Taking the patches back out left $left files changed; the Hermes code needs a clean reinstall." }
}
foreach ($f in $patches) {
    if (Invoke-KitPatch $ha (Join-Path $dir $f) 1) {
        $applied.Add($f); Say "  applied $f"
    } else {
        Undo-Applied
        Fail "Patch $f did not apply; the $($applied.Count) patches before it were taken back out. Do not hand-merge. Ask the person who shared this kit with you."
    }
}
Ok "Applied $($applied.Count) patches in ORDER.txt order"

# --- Verify the result against the tested tree --------------------------------------------------------------------
$bad = Get-ShaListMismatch $ha $tree
if ($bad.Count -gt 0) {
    $bad | Select-Object -First 10 | ForEach-Object { Say "    differs: $_" }
    Undo-Applied
    Fail "$($bad.Count) patched files differ from the tested tree (STARTER-TREE.sha256); the patches were taken back out. Ask the person who shared this kit with you."
}
$n1 = Get-ChangedCount $ha
if ($n1 -ne $wantFiles) {
    Undo-Applied
    Fail "The patched checkout has $n1 changed files, the tested tree $wantFiles; the patches were taken back out. Ask the person who shared this kit with you."
}
Ok "All $wantFiles patched files match the tested tree"
Set-Flag 'PATCHES' "$wantN patches, $wantFiles files verified"
Complete-Stage
