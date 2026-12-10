# Build the Hermes desktop app on this PC from the patched, pinned source (15-patches first), check the
# Desktop patch markers (assets\desktop-markers.sh rules with DESKTOP_MARKERS_ARGS), and create Start menu +
# Desktop shortcuts. Building locally (not the Store/MSIX app) keeps it pinned and works on Windows 10.
# The build output under the Hermes code folder is the app itself, so there is nothing to copy.
# Takes 5-15 minutes. Run it in the background and wait for logs\40-desktop.exit.
. (Join-Path $PSScriptRoot 'lib.ps1')
Start-Stage '40-desktop'
$markersSh = Join-Path $StarterRoot 'assets\desktop-markers.sh'
if ((Get-ShaLf $markersSh) -ne (Get-Lock 'DESKTOP_MARKERS_SHA256')) { Fail 'assets\desktop-markers.sh does not match its checksum in VERSIONS.lock (DESKTOP_MARKERS_SHA256). The kit copy is damaged or changed; do not use it.' }
if (-not (Get-HermesExe)) { Fail 'hermes command not found. Run 10-hermes first.' }
$tree = Read-ShaList (Join-Path $StarterRoot 'patches\core\STARTER-TREE.sha256')
if ($tree.Count -eq 0 -or (Get-ShaListMismatch $HermesCheckout $tree).Count -gt 0) { Fail 'The Hermes code is not the patched tree. Run 15-patches first; never build an unpatched app.' }
$rules = Get-DesktopMarkerRules $markersSh @((Get-Lock 'DESKTOP_MARKERS_ARGS') -split '\s+' | Where-Object { $_ })
if ($rules.Count -eq 0) { Fail 'No marker rules found in assets\desktop-markers.sh.' }
$markersFile = Join-Path $LogDir '40-markers.txt'
function Test-AppMarkers([string]$Exe) {
    $res = Test-DesktopMarkers (Get-DesktopDist $Exe) $rules
    Set-Content -Path $markersFile -Value $res.Lines -Encoding UTF8
    return (($res.Assets -gt 0) -and ($res.Missing -eq 0))
}
function Set-Shortcuts([string]$Exe) {
    # Same shortcut targets the official installer creates.
    $shell = New-Object -ComObject WScript.Shell
    $workDir = Split-Path -Parent $Exe
    $icon = Join-Path $workDir 'resources\icon.ico'
    if (-not (Test-Path $icon)) { $icon = $Exe }
    foreach ($lnk in @((Join-Path ([Environment]::GetFolderPath('Programs')) 'Hermes.lnk'),
                       (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Hermes.lnk'))) {
        try {
            $sc = $shell.CreateShortcut($lnk)
            $sc.TargetPath = $Exe; $sc.WorkingDirectory = $workDir; $sc.IconLocation = "$icon,0"; $sc.Description = 'Hermes Agent'
            $sc.Save()
            Ok "Shortcut: $(Protect-Text $lnk)"
        } catch { Warn "Could not create shortcut $(Protect-Text $lnk) : $($_.Exception.Message)" }
    }
}

function Set-DesktopFlag([string]$Exe) {
    $asar = Join-Path (Split-Path -Parent $Exe) 'resources\app.asar'
    if (Test-Path $asar) { Set-Flag 'DESKTOP' ((Get-FileSha $asar).Substring(0,12)) }
}

# Re-run: an app built earlier that already carries every marker -> only refresh the shortcuts.
$exe = Get-DesktopExe
if ($exe -and (Test-AppMarkers $exe)) {
    Ok 'The built app is already the patched build and every marker is present (not rebuilt)'
    Set-Shortcuts $exe
    Set-DesktopFlag $exe
    Complete-Stage
}

# A running copy of the app locks its files and the build can't replace them.
$rel = Join-Path $HermesCheckout 'apps\desktop\release'
$running = @(Get-Process -Name 'Hermes' -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($rel, [StringComparison]::OrdinalIgnoreCase) })
if ($running.Count -gt 0) { Fail 'The Hermes app is open. Close it (all its windows), then run this stage again.' }

$log = Join-Path $LogDir '40-desktop-build.log'
Info 'Building the desktop app (5-15 minutes; log: logs\40-desktop-build.log)'
$hermes = Get-HermesExe
Push-Location $env:USERPROFILE
& $hermes -p default desktop --build-only *> $log
$rc = $LASTEXITCODE
Pop-Location
if ($rc -ne 0) {
    Get-Content $log -Tail 30 | ForEach-Object { Say (Protect-Text $_) }
    Fail "Desktop build failed with code $rc (log: logs\40-desktop-build.log). Hermes still works in PowerShell ('hermes'); report this to the person who shared this kit."
}
$exe = Get-DesktopExe
if (-not $exe) { Fail "Build finished but no Hermes.exe was found under $(Protect-Text $rel)." }
Ok "Built $(Protect-Text $exe)"

# The kit's Desktop patches must be in the bundle (and the ones this kit leaves out must not be).
if (-not (Test-AppMarkers $exe)) {
    Get-Content $markersFile | ForEach-Object { Say "    $_" }
    Fail 'The new app is missing Desktop patch markers (logs\40-markers.txt). Report this to the person who shared this kit.'
}
Ok "Desktop patch markers: $(@(Get-Content $markersFile | Where-Object { $_ -like 'ok *' }).Count) ok ($(Get-Lock 'DESKTOP_MARKERS_ARGS'))"
Set-Shortcuts $exe
Set-DesktopFlag $exe
Complete-Stage
