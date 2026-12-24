# Self-check for 'aip switch' on throwaway folders. Never touches the real app or accounts.
$ErrorActionPreference = 'Stop'
$s = Join-Path $PSScriptRoot 'aip.ps1'
$t = Join-Path $env:TEMP ("aiptest-" + [guid]::NewGuid().ToString('N'))
$d = "$t\Claude-Data\claude_x"; $w = "$t\Claude-Data\aip-work"; $m = "$t\Claude-Data\aip-main"
$env:AIP_HOME = "$t\home"; $env:AIP_APP_DATA = $d; $env:AIP_NO_APP = '1'; $env:AIP_INLINE = '1'
function Check($what, $ok) { if (-not $ok) { throw "FAIL: $what" }; "ok: $what" }
function Names($dir) { (Get-ChildItem $dir -Recurse -Force | ForEach-Object { $_.FullName.Substring($dir.Length) } | Where-Object { $_ -ne '\.aip-account' } | Sort-Object) -join ';' }
try {
  New-Item -ItemType Directory -Force "$d\Network", "$d\vm_bundles", $w | Out-Null
  'MAIN' | Set-Content "$d\Local State"; 'c' | Set-Content "$d\Network\Cookies"; 'BIG' | Set-Content "$d\vm_bundles\b"
  'WORK' | Set-Content "$w\Local State"; 'work' | Set-Content "$w\.aip-account"
  & $s open work | Out-Null   # links the shared downloads

  # a folder in use must leave every account exactly as it was
  $before = Names $d; $beforeW = Names $w
  $h = [IO.File]::Open("$d\Network\Cookies", 'Open', 'Read', 'None')
  try { $out = & $s switch work } finally { $h.Close() }
  Check 'locked folder: reports failure' ("$out" -like '*FAILED*')
  Check 'locked folder: main untouched' ((Names $d) -eq $before)
  Check 'locked folder: work untouched' ((Names $w) -eq $beforeW)
  Check 'locked folder: no stray copy' (-not (Test-Path $m))

  & $s switch work
  Check 'switch: work active' ((Get-Content "$d\Local State") -eq 'WORK')
  Check 'switch: main kept whole' ((Get-Content "$m\Local State") -eq 'MAIN' -and (Test-Path "$m\Network\Cookies"))
  Check 'switch: shared downloads moved' ((Get-Content "$d\vm_bundles\b") -eq 'BIG')
  & $s switch main
  Check 'switch back: main active' ((Get-Content "$d\Local State") -eq 'MAIN' -and (Get-Content "$d\vm_bundles\b") -eq 'BIG')

  $env:AIP_PICK = 'work'
  Check 'login link: goes to the picked account' ((& $s route 'claude://login/google-auth?x=1') -eq 'SENT to aip-work')
  $env:AIP_PICK = 'main'
  Check 'login link: main goes to the main window' ((& $s route 'claude://login/google-auth?x=1') -eq 'SENT to main window')
  $env:AIP_PICK = 'work'
  Check 'other links: always the main window' ((& $s route 'claude://claude.ai/new') -eq 'SENT to main window')
  foreach ($bad in 'claude://login" --gpu-launcher=x', 'https://example.com', 'claude://a b') {
    $r = try { & $s route $bad } catch { 'refused' }
    Check "bad link refused: $bad" ($r -eq 'refused')
  }

  $env:AIP_PICK = 'work'
  & $s pick
  Check 'picker: opening an account switches nothing' ((Get-Content "$d\Local State") -eq 'MAIN' -and (Get-Content "$w\Local State") -eq 'WORK')

  New-Item -ItemType Directory $m | Out-Null
  $out = & $s switch work
  Check 'stray folder: refuses' ("$out" -like '*in the way*' -and (Get-Content "$d\Local State") -eq 'MAIN')
  'ALL PASSED'
} finally { Remove-Item -Recurse -Force $t -ErrorAction SilentlyContinue }
