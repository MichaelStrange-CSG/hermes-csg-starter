# Pick the best model the user's Claude plan answers on for the Work (default) profile, trying
# VERSIONS.lock MODEL_PREFERENCE in order with a real test message, then set the reasoning effort.
# 20-plugin already pointed the profile at the Claude subscription plugin. 1-3 minutes.
. (Join-Path $PSScriptRoot 'lib.ps1')
Start-Stage '25-model'
$pluginId = Get-Lock 'PLUGIN_ID'; $effort = Get-Lock 'REASONING_EFFORT'
$models = @((Get-Lock 'MODEL_PREFERENCE').Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$pa = Get-ProfileArgs ''
if ((Get-HermesConfig '' 'model.provider') -ne $pluginId) { Fail 'model.provider is not the Claude plugin. Run 20-plugin first.' }
$testLog = Join-Path $LogDir '25-model-tests.log'
$ask = 'Reply with exactly the word READY and nothing else.'

# Re-run: keep the first preference when it is already set and still answers. Any other current model (a
# later preference left by an earlier attempt, or none) -> the full order is tried again from the first.
$cur = Get-HermesConfig '' 'model.default'; $chosen = ''
if ($cur -eq $models[0]) {
    Info "Model already set to $cur; checking it still answers"
    $out = Invoke-HermesTimed ($pa + @('chat','-Q','-q',$ask)) 240
    Add-Content -Path $testLog -Value (Protect-Text "$out`n--- $cur (re-check) ---") -Encoding UTF8
    if ($out -match 'READY') { $chosen = $cur }
}
if (-not $chosen) {
    foreach ($m in $models) {
        $null = Invoke-Hermes ($pa + @('config','set','model.default',$m))
        if ($LastHermesExit -ne 0) { Fail 'config set model.default failed' }
        Info "Testing model $m (one short message on the user's Claude plan)"
        $out = Invoke-HermesTimed ($pa + @('chat','-Q','-q',$ask)) 240
        Add-Content -Path $testLog -Value (Protect-Text "$out`n--- $m ---") -Encoding UTF8
        if ($out -match 'READY') { $chosen = $m; break }
        Warn "Model $m did not answer on this plan (details in logs\25-model-tests.log)"
    }
}
if (-not $chosen) { Fail "No Claude model answered. Check 'claude auth status' and the plan, and see logs\25-model-tests.log." }
if ((Get-HermesConfig '' 'model.default') -ne $chosen) { Fail "model.default did not save as $chosen" }
Set-Flag 'MODEL' $chosen
Ok "Work profile model: $chosen via $pluginId"

# Default thinking depth, same as the reference setup. Hermes reads agent.reasoning_effort though
# `config set` doesn't list it as known, hence --force to skip that notice.
$null = Invoke-Hermes ($pa + @('config','set','agent.reasoning_effort',$effort,'--force'))
if ((Get-HermesConfig '' 'agent.reasoning_effort') -ne $effort) { Fail "agent.reasoning_effort did not save as $effort" }
Set-Flag 'EFFORT' $effort
Ok "Reasoning effort: $effort"
Complete-Stage
