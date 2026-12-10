# End-to-end checks: pins, patch tree, plugin, settings and environments on both profiles, the Desktop app's
# patch markers, and one real chat per profile proving replies stream and Claude's thinking text is saved.
# The macOS-only parts (nightly backup, Office/OCR tools) have nothing to check here. Read-only except for
# the test chats. 3-8 minutes.
. (Join-Path $PSScriptRoot 'lib.ps1')
Start-Stage '50-verify'
$pluginId = Get-Lock 'PLUGIN_ID'; $pin = Get-Lock 'HERMES_COMMIT'; $version = Get-Lock 'HERMES_VERSION'
$effort = Get-Lock 'REASONING_EFFORT'; $wantFiles = [int](Get-Lock 'CORE_TREE_FILES')
$script:Fails = 0
function Check([string]$Name, [bool]$Pass) {
    if ($Pass) { Ok $Name } else { Warn "CHECK FAILED: $Name"; $script:Fails++ }
}

# --- Hermes code ------------------------------------------------------------------------------------------
$hv = Invoke-Hermes @('-p','default','--version')
Check "hermes --version is $version" ($hv -match [regex]::Escape($version))
$marker = Join-Path $HermesCheckout '.hermes-bootstrap-complete'
$pinned = ''
if (Test-Path $marker) { try { $pinned = (Get-Content $marker -Raw | ConvertFrom-Json).pinnedCommit } catch {} }
Check "Hermes is at the pinned commit $($pin.Substring(0,12))" (($pinned -eq $pin) -and ((Invoke-Git @('-C', $HermesCheckout, 'rev-parse', 'HEAD')).Trim() -eq $pin))
Check 'Hermes code has the DirectSDK streaming support' (Test-CoreStreaming $HermesCheckout)
$tree = Read-ShaList (Join-Path $StarterRoot 'patches\core\STARTER-TREE.sha256')
Check "Patched files match STARTER-TREE.sha256 ($wantFiles files)" (($tree.Count -eq $wantFiles) -and ((Get-ShaListMismatch $HermesCheckout $tree).Count -eq 0))
Check 'No other changes in the Hermes code' ((Get-ChangedCount $HermesCheckout) -eq $wantFiles)
Check 'Plugin script is the reviewed revision' ($null -ne (Get-PluginPatchHashes))
Check 'Profile list shows Work' ((Invoke-Hermes @('-p','default','profile','list')) -match 'Work')

# --- Desktop app ---------------------------------------------------------------------------------------------
$exe = Get-DesktopExe
if ($exe) {
    $rules = Get-DesktopMarkerRules (Join-Path $StarterRoot 'assets\desktop-markers.sh') @((Get-Lock 'DESKTOP_MARKERS_ARGS') -split '\s+' | Where-Object { $_ })
    $res = Test-DesktopMarkers (Get-DesktopDist $exe) $rules
    Set-Content -Path (Join-Path $LogDir '50-desktop-markers.txt') -Value $res.Lines -Encoding UTF8
    Check "Desktop app carries the kit's patches ($($rules.Count) marker checks)" (($rules.Count -gt 0) -and ($res.Assets -gt 0) -and ($res.Missing -eq 0))
} else {
    Warn 'Desktop app not built (stage 40 failed or was skipped); Hermes works from PowerShell. Marker check skipped.'
}

# --- Per profile -------------------------------------------------------------------------------------------------
$tsv = Join-Path $StarterRoot 'config\starter-config.tsv'
$rows = @(); if (Test-Path $tsv) { $rows = Read-KitTsv $tsv }
Check "config\starter-config.tsv has rows ($($rows.Count))" ($rows.Count -gt 0)
foreach ($p in @('', 'home')) {
    $name = Get-ProfileName $p; $pa = Get-ProfileArgs $p
    $h = Get-HermesHome $p
    if (-not $h) { Check "${name}: profile folder found" $false; continue }
    $facts = Get-PluginFacts $h
    Check "${name}: plugin verified (pin, liveness, caller identity by sha256; enabled)" ((Test-PluginComplete $facts) -and (Test-PluginEnabled $p $pluginId))
    Check "${name}: provider is the Claude subscription" ((Get-HermesConfig $p 'model.provider') -eq $pluginId)
    $model = Get-HermesConfig $p 'model.default'
    Check "${name}: model $model is from the kit list" (@((Get-Lock 'MODEL_PREFERENCE').Split(',') | ForEach-Object { $_.Trim() }) -contains $model)
    Check "${name}: reasoning effort is $effort" ((Get-HermesConfig $p 'agent.reasoning_effort') -eq $effort)
    $badRows = @()
    foreach ($r in $rows) {
        if ($r.Key -like 'model.*') { continue }
        if (-not (Test-ConfigSame $r.Value (Get-HermesConfigJson $p $r.Key))) { $badRows += $r.Key }
    }
    Check "${name}: all settings from config\starter-config.tsv are set$(if ($badRows.Count) { ' (differ: ' + ($badRows -join ' ') + ')' })" ($badRows.Count -eq 0)

    # Python environments (38-envs): the paths it recorded, else ask Hermes again (same arguments = the
    # same environment, never a different one).
    $id = Get-ProfileId $p
    $docPy = (Get-Flag "DOCUMENTS_PY_$id") -replace '^~', $env:USERPROFILE
    $dataPy = (Get-Flag "DATA_PY_$id") -replace '^~', $env:USERPROFILE
    if (-not ($docPy -and (Test-Path -LiteralPath $docPy))) {
        $null = Invoke-Hermes ($pa + @('pm', 'environment', 'documents') + @((Get-Lock 'DOCUMENTS_ENV_ARGS') -split '\s+' | Where-Object { $_ })) 1800
        $docPy = Get-EnvPython $LastHermesOut
    }
    if (-not ($dataPy -and (Test-Path -LiteralPath $dataPy))) {
        $ra = @(); foreach ($q in ((Get-Lock 'DATA_ENV_REQUIREMENTS') -split '\|' | Where-Object { $_.Trim() })) { $ra += @('--requirement', $q.Trim()) }
        $null = Invoke-Hermes ($pa + @('pm', 'environment', 'data') + $ra) 1800
        $dataPy = Get-EnvPython $LastHermesOut
    }
    $docOk = $false; $dataOk = $false
    if ($docPy -and (Test-Path -LiteralPath $docPy)) { & $docPy -I -c 'import openpyxl, docx, pptx, reportlab, pypdf, pdfplumber, pypdfium2' 2>$null | Out-Null; $docOk = ($LASTEXITCODE -eq 0) }
    if ($dataPy -and (Test-Path -LiteralPath $dataPy)) { & $dataPy -I -c 'import pandas, matplotlib, openpyxl' 2>$null | Out-Null; $dataOk = ($LASTEXITCODE -eq 0) }
    Check "${name}: documents environment imports openpyxl, docx, pptx, reportlab, pypdf, pdfplumber, pypdfium2" $docOk
    Check "${name}: data environment imports pandas, matplotlib, openpyxl" $dataOk

    # Claude decides per message whether to think at all, so classify from the saved session:
    #   visible = thinking block with text; hidden = thinking block, empty text (thinking display broken);
    #   none = Claude didn't think this time (inconclusive, ask again, up to 3 tries).
    $answered = $false; $think = 'none'; $rlen = 0
    $alog = Join-Path $h 'logs\agent.log'
    $alogStart = 0; if (Test-Path $alog) { $alogStart = @(Get-Content $alog).Count }
    for ($try = 1; $try -le 3; $try++) {
        $out = Invoke-HermesTimed ($pa + @('chat','--format','stream-json','--reasoning','high','-q','What is 37*43 - 19*28 + 1234/2? Work it out carefully, then reply with only the final number.')) 300
        Set-Content -Path (Join-Path $LogDir "50-verify-$name.jsonl") -Value (Protect-Text $out) -Encoding UTF8
        if ($out -match '1676') { $answered = $true }
        $m = [regex]::Match($out, '"session_id": *"([^"]+)"')
        if (-not $m.Success) { continue }
        $exp = Join-Path $LogDir '.verify-export.jsonl'
        $null = Invoke-HermesTimed ($pa + @('sessions','export',$exp,'--session-id',$m.Groups[1].Value,'--yes')) 120
        if (Test-Path $exp) {
            foreach ($line in (Get-Content $exp -Encoding UTF8)) {
                if (-not $line.Trim()) { continue }
                foreach ($msg in (($line | ConvertFrom-Json).messages)) {
                    if ($msg.role -ne 'assistant') { continue }
                    if ($msg.reasoning -and $msg.reasoning.Length -gt $rlen) { $rlen = $msg.reasoning.Length }
                    $details = $msg.reasoning_details
                    if ($details -is [string]) { try { $details = $details | ConvertFrom-Json } catch { $details = @() } }
                    foreach ($envl in @($details)) {
                        foreach ($nm in @($envl.messages)) {
                            foreach ($c in @($nm.content)) {
                                if ($c.type -eq 'thinking') {
                                    if ($c.thinking) { $think = 'visible' } elseif ($think -eq 'none') { $think = 'hidden' }
                                }
                            }
                        }
                    }
                }
            }
            Remove-Item $exp -ErrorAction SilentlyContinue
        }
        if ($rlen -gt 0) { $think = 'visible' }
        if ($think -ne 'none') { break }
        Info "${name}: Claude answered without thinking (try $try of 3); asking again"
    }
    Check "${name}: Claude answered a test message correctly" $answered
    # The test chats must have used the streaming client, never the non-streaming one.
    $created = @()
    if (Test-Path $alog) { $created = @(Get-Content $alog | Select-Object -Skip $alogStart | Where-Object { $_ -like "*$pluginId client created*" }) }
    $streamed = @($created | Where-Object { $_ -like '*(chat_completion_stream_request*' }).Count
    $unstreamed = @($created | Where-Object { $_ -like '*(chat_completion_request*' }).Count
    Check "${name}: replies stream (streaming client used, never the non-streaming one)" (($streamed -gt 0) -and ($unstreamed -eq 0))
    Info "${name}: thinking: $think ($rlen characters)"
    if ($think -eq 'none') {
        Info "${name}: Claude chose not to think in 3 test messages, so this run could not show thinking text (the plugin files were checked by hash above). Look for text in the thinking panel in the app."
    } else {
        Check "${name}: thinking text is visible" ($think -eq 'visible')
    }
}

Info 'Not checked on Windows (macOS-only steps 02, 45, 48): admin step, Office/OCR tools and LibreOffice, nightly backup.'

Set-Flag 'VERIFY_FAILS' "$Fails"
if ($Fails -gt 0) { Fail "$Fails verification check(s) failed. See the WARN lines above and logs\50-*." }
Ok 'Everything checked out'
Complete-Stage
