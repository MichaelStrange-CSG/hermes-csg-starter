# Two profiles: the built-in default profile shown as "Work", and a "home" profile cloned from it
# (same plugin, patches and model; its own empty memory). Hermes always keeps the default profile, so
# renaming it is how we end up with exactly two. The home profile's plugin is checked the same way as
# Work's (stage 20) and finished if the clone didn't carry everything. About 1 minute.
. (Join-Path $PSScriptRoot 'lib.ps1')
Start-Stage '30-profiles'
$pluginId = Get-Lock 'PLUGIN_ID'; $effort = Get-Lock 'REASONING_EFFORT'
if (-not (Get-PluginPatchHashes)) { Fail 'patches\plugin\apply-v0235-directsdk.sh does not match its checksum in VERSIONS.lock (PLUGIN_SCRIPT_SHA256). The kit copy is damaged or changed; do not use it.' }

$out = Invoke-Hermes @('-p','default','profile','rename','default','Work')
if ($LastHermesExit -ne 0) { Say (Protect-Text $out); Fail "Could not set the default profile's display name to Work." }
Ok "Default profile now shows as 'Work' (its internal id stays 'default')"

$null = Invoke-Hermes @('-p','default','profile','show','home')
if ($LastHermesExit -eq 0) {
    Ok "Profile 'home' already exists"
} else {
    $out = Invoke-Hermes @('-p','default','profile','create','home','--clone-from','default','--no-alias','--description','Personal use. Kept separate from work.')
    Set-Content -Path (Join-Path $LogDir '30-profile-create.log') -Value (Protect-Text $out) -Encoding UTF8
    if ($LastHermesExit -ne 0) { Say (Protect-Text $out); Fail 'Could not create the home profile.' }
    Ok "Created profile 'home' (cloned settings and plugin from Work)"
}
$hh = Get-HermesHome 'home'
if (-not $hh) { Fail 'Could not find the home profile folder.' }
if ((Split-Path -Leaf $hh) -ne 'home' -or (Split-Path -Leaf (Split-Path -Parent $hh)) -ne 'profiles') { Fail "The home profile is at an unexpected place ($(Protect-Text $hh))." }

# Provider settings first, the same as Work.
foreach ($k in @('model.provider','model.base_url','model.api_mode','model.default')) {
    $w = Get-HermesConfig '' $k
    if ((Get-HermesConfig 'home' $k) -ne $w) {
        $null = Invoke-Hermes @('-p','home','config','set',$k,$w)
        if ($LastHermesExit -ne 0) { Fail "config set $k on the home profile failed" }
        Info "home profile $k set to match Work"
    }
    if ((Get-HermesConfig 'home' $k) -ne $w) { Fail "home profile $k differs from Work." }
}

Install-KitPlugin 'home'
$null = Invoke-Hermes @('-p','home','config','set','updates.check','false')
$null = Invoke-Hermes @('-p','home','config','set','agent.reasoning_effort',$effort,'--force')
if ((Get-HermesConfig 'home' 'agent.reasoning_effort') -ne $effort) { Fail "home profile reasoning effort is not $effort." }
Ok "home profile: same model as Work ($(Get-HermesConfig 'home' 'model.default')), reasoning effort $effort"

# Clone copies these from Work; at install time they're empty, but never carry work notes into home.
foreach ($f in @('memories\MEMORY.md','memories\USER.md')) {
    $p = Join-Path $hh $f
    if ((Test-Path $p) -and ((Get-Item $p).Length -gt 0)) { Warn "home profile $f is not empty after cloning; review it." }
}

$list = Protect-Text (Invoke-Hermes @('-p','default','profile','list'))
Set-Content -Path (Join-Path $LogDir '30-profile-list.txt') -Value $list -Encoding UTF8
Say $list
if ($list -notmatch 'Work') { Fail 'Profile list does not show Work (logs\30-profile-list.txt).' }
Complete-Stage
