# Exercises the capture boundary without a phone or any personal UI data.
$ErrorActionPreference = 'Stop'
$source = Join-Path $PSScriptRoot 'collect-android-phone-proof.ps1'
$tokens = $null
$errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($source, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw 'Collector syntax is invalid.' }
$guard = $ast.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Assert-AppForeground' }, $true)
if (-not $guard) { throw 'Capture guard is missing.' }
. ([scriptblock]::Create($guard.Extent.Text))
$PackageName = 'app.crossamp.player'
$script:guardWindow = ''
function Read-Adb([string[]]$Arguments) {
    if (($Arguments -join ' ') -ne 'shell dumpsys window') {
        throw 'Capture guard attempted to inspect more than window focus and lock state.'
    }
    return $script:guardWindow
}
$own = 'mCurrentFocus=Window{123 u0 app.crossamp.player/.MainActivity}'
$cases = @(
    @{name='own unlocked app';window="$own`nmShowingLockscreen=false";allowed=$true},
    @{name='other app';window='mCurrentFocus=Window{123 u0 example.other/.MainActivity}';allowed=$false},
    @{name='system picker';window='mCurrentFocus=Window{123 u0 com.android.documentsui/.picker.PickActivity}';allowed=$false},
    @{name='system dialog';window='mCurrentFocus=Window{123 u0 android/.PermissionDialog}';allowed=$false},
    @{name='missing focus';window='mShowingLockscreen=false';allowed=$false},
    @{name='ambiguous focus';window="$own`n$own";allowed=$false}
)
foreach ($flag in @('mShowingLockscreen','isStatusBarKeyguard','mDreamingLockscreen','mKeyguardShowing','mKeyguardOccluded')) {
    $cases += @{name=$flag;window="$own`n$flag=true";allowed=$false}
}
foreach ($case in $cases) {
    $script:guardWindow = $case.window
    $allowed = $true
    try { Assert-AppForeground } catch {
        if ($_.Exception.Message -notlike 'Capture refused:*') { throw }
        $allowed = $false
    }
    if ($allowed -ne $case.allowed) { throw "Unexpected capture decision: $($case.name)" }
}
Write-Output "$($cases.Count) capture-boundary cases passed; no activity hierarchy or phone access."
