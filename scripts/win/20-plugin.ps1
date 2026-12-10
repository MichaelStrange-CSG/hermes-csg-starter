# 20-plugin: the Claude Subscription DirectSDK plugin in the Work (default) profile, at the pinned commit plus
# the liveness and caller-identity patches, and enabled. Windows port of the reviewed
# patches\plugin\apply-v0235-directsdk.sh (its sha256 is checked first, and the patch file hashes come from
# it): every result file is checked by sha256 (CR stripped) and anything unexpected stops the stage. The
# profile is pointed at the plugin first (model.provider/base_url/api_mode), as on macOS. The DirectSDK
# streaming support is built into this Hermes version, so the Hermes code is only checked here. The home
# profile gets the same plugin in 30-profiles. About 1 minute.
. (Join-Path $PSScriptRoot 'lib.ps1')
Start-Stage '20-plugin'
$pluginId = Get-Lock 'PLUGIN_ID'; $sha = Get-Lock 'PLUGIN_SHA'
if (-not (Get-HermesExe)) { Fail 'hermes command not found. Run 10-hermes first.' }
if (-not (Get-GitExe)) { Fail 'git.exe not found (the Hermes installer normally provides it). Run 10-hermes first.' }
if (-not (Get-PluginPatchHashes)) { Fail 'patches\plugin\apply-v0235-directsdk.sh does not match its checksum in VERSIONS.lock (PLUGIN_SCRIPT_SHA256). The kit copy is damaged or changed; do not use it.' }
Ok "Plugin script is the reviewed revision (sha256 $((Get-Lock 'PLUGIN_SCRIPT_SHA256').Substring(0,12)))"

$pin = Get-Lock 'HERMES_COMMIT'
if ((Invoke-Git @('-C', $HermesCheckout, 'rev-parse', 'HEAD')).Trim() -ne $pin) { Fail "Hermes is not at the pinned commit $($pin.Substring(0,12))." }
if (-not (Test-CoreStreaming $HermesCheckout)) { Fail 'The Hermes code is missing its DirectSDK streaming support (providers\base.py, agent\turn_api_call.py). Ask the person who shared this kit with you.' }
Ok 'Hermes code has the DirectSDK streaming support (built in at this version)'

$pa = Get-ProfileArgs ''
foreach ($kv in @(@('model.provider', $pluginId), @('model.base_url', "process://$pluginId"), @('model.api_mode', 'chat_completions'))) {
    $null = Invoke-Hermes ($pa + @('config','set',$kv[0],$kv[1]))
    if ($LastHermesExit -ne 0) { Fail "config set $($kv[0]) failed" }
}
if ((Get-HermesConfig '' 'model.provider') -ne $pluginId) { Fail "model.provider did not save as $pluginId" }
Ok 'Work profile points at the Claude subscription plugin'

$hh = Get-HermesHome ''
if (-not $hh) { Fail 'Could not find the Hermes home folder.' }
$facts = Get-PluginFacts $hh
if ($facts.Present -and -not (Test-Path $facts.Meta)) {
    Fail "A Claude plugin folder exists without Hermes' install record ($($facts.Dir)). Not replacing it. Ask the person who shared this kit with you."
}
# A "custom (unreviewed) source" notice in the install log is expected for a commit-pinned official plugin.
Install-KitPlugin ''
Set-Flag 'PLUGIN' "$(Get-Lock 'PLUGIN_VERSION') @ $($sha.Substring(0,12)) + liveness + caller identity"
Complete-Stage
