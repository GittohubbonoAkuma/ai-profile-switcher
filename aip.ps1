<#
  aip - AI Profile switcher
  Keep several accounts of your AI tools signed in and switch between them
  without ever logging out.

  Usage:
    aip switch <name>            switch the Claude desktop app to that account
                                 (new name = new account, sign in once; "main" = your first one)
    aip current                  show which account the Claude app is using
    aip shortcut <name>          Start-menu shortcut that switches to that account

    aip add <name> [tool]        CLI profile (tool: claude|codex|gemini|web|any)
    aip run <name> [args...]     launch that CLI with its own login
    aip shell <name>             PowerShell with that CLI profile active
    aip web <name> [url]         separate browser profile (claude.ai, chatgpt...)
    aip list                     show everything
    aip rename <old> <new>       rename an app account or profile (stays signed in)
    aip remove <name>            delete a profile and its saved login

  How the desktop switch works: the Claude app keeps its login in one data
  folder. aip closes the app, renames that folder aside under the current
  account's name, renames the chosen account's folder into place, and reopens
  the app. Renaming is instant, nothing is copied and nothing is logged out.
  Big shared downloads (vm_bundles, claude-code) move with whoever is active.
#>
param([Parameter(Position=0)][string]$Cmd = 'list',
      [Parameter(Position=1)][string]$Name,
      [Parameter(Position=2, ValueFromRemainingArguments=$true)][string[]]$Rest)

$Root = Join-Path $env:USERPROFILE '.aip'
$Db   = Join-Path $Root 'profiles.json'
$Log  = Join-Path $Root 'switch.log'
New-Item -ItemType Directory -Force $Root | Out-Null

# ---------- CLI profiles ----------
$Tools = @{
  claude = @{ exe = 'claude'; vars = @('CLAUDE_CONFIG_DIR') }
  codex  = @{ exe = 'codex';  vars = @('CODEX_HOME') }
  gemini = @{ exe = 'gemini'; vars = @('GEMINI_CLI_HOME') }
  any    = @{ exe = $null;    vars = @('HOME','USERPROFILE') }   # generic: private home folder
}
function Get-Profiles {
  if (Test-Path $Db) { $h = @{}; (Get-Content $Db -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $h[$_.Name] = $_.Value }; $h } else { @{} }
}
function Save-Profiles($p) { $p | ConvertTo-Json | Set-Content $Db -Encoding utf8 }
function Need($p) {
  if (-not $Name) { throw 'Profile name required.' }
  if (-not $p.ContainsKey($Name)) { throw "No profile '$Name'. Run: aip list" }
  $p[$Name]
}
function Set-ProfileEnv($prof) {
  $dir = Join-Path $Root $Name
  foreach ($v in $Tools[$prof.tool].vars) { Set-Item "env:$v" $dir }
  $env:AIP_PROFILE = $Name
}

# ---------- Claude desktop app ----------
$Shared = @('vm_bundles', 'claude-code')   # large downloads, same for every account
$Marker = '.aip-account'

function Get-AppData {
  # The app's data folder. AIP_APP_DATA overrides it (used for testing).
  if ($env:AIP_APP_DATA) { return $env:AIP_APP_DATA }
  $base = Join-Path $env:LOCALAPPDATA 'Claude-Data'
  $d = Get-ChildItem $base -Directory -Filter 'claude_*' -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($d) { return $d.FullName }
  $d = Join-Path $env:APPDATA 'Claude'
  if (Test-Path $d) { return $d }
  throw 'Could not find the Claude app data folder.'
}
function Get-Stash($data, $acct) { Join-Path (Split-Path $data) ("aip-" + $acct) }
function Get-Current($data) {
  $m = Join-Path $data $Marker
  if (Test-Path $m) { (Get-Content $m -Raw).Trim() } else { 'main' }
}
function Write-Log($msg) { "$(Get-Date -Format s)  $msg" | Add-Content $Log -Encoding utf8 }
function Move-Retry($from, $to) {
  for ($i = 0; $i -lt 40; $i++) {
    try { Move-Item -LiteralPath $from -Destination $to -ErrorAction Stop; return }
    catch { Start-Sleep -Milliseconds 500 }
  }
  throw "Could not move '$from' (still in use)."
}
function Stop-ClaudeApp {
  if ($env:AIP_NO_APP) { return }
  $procs = Get-Process claude -ErrorAction SilentlyContinue | Where-Object { $_.Path -like '*WindowsApps*Claude*' -or $_.Path -like '*AnthropicClaude*' }
  $procs | ForEach-Object { [void]$_.CloseMainWindow() }
  for ($i = 0; $i -lt 20 -and (Get-Process claude -ErrorAction SilentlyContinue | Where-Object { $_.Path -like '*WindowsApps*Claude*' -or $_.Path -like '*AnthropicClaude*' }); $i++) { Start-Sleep -Milliseconds 500 }
  Get-Process claude -ErrorAction SilentlyContinue | Where-Object { $_.Path -like '*WindowsApps*Claude*' -or $_.Path -like '*AnthropicClaude*' } | Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep 2
}
function Start-ClaudeApp {
  if ($env:AIP_NO_APP) { return }
  $app = Get-StartApps | Where-Object { $_.Name -eq 'Claude' } | Select-Object -First 1
  if ($app) { Start-Process "shell:AppsFolder\$($app.AppID)"; return }
  $exe = "$env:LOCALAPPDATA\AnthropicClaude\claude.exe"
  if (Test-Path $exe) { Start-Process $exe }
}
function Invoke-Switch($target) {
  # Runs outside the app, because closing the app ends everything started inside it.
  $data = Get-AppData
  $cur = Get-Current $data
  Write-Log "switch $cur -> $target"
  if ($cur -eq $target) { Start-ClaudeApp; return }
  $dst = Get-Stash $data $target
  Stop-ClaudeApp
  try {
    # 1. take the shared downloads out so they stay with the active account
    $tmp = Join-Path (Split-Path $data) 'aip-shared'
    New-Item -ItemType Directory -Force $tmp | Out-Null
    foreach ($s in $Shared) { $src = Join-Path $data $s; if (Test-Path $src) { Move-Retry $src (Join-Path $tmp $s) } }
    # 2. current account aside, target account in (or a fresh folder for a new account)
    Set-Content (Join-Path $data $Marker) $cur -Encoding utf8
    Move-Retry $data (Get-Stash $data $cur)
    if (Test-Path $dst) { Move-Retry $dst $data } else { New-Item -ItemType Directory $data | Out-Null }
    Set-Content (Join-Path $data $Marker) $target -Encoding utf8
    # 3. shared downloads back in
    foreach ($s in $Shared) { $src = Join-Path $tmp $s; if (Test-Path $src) { Move-Retry $src (Join-Path $data $s) } }
    Remove-Item $tmp -ErrorAction SilentlyContinue
    Write-Log "ok, now $target"
  } catch {
    Write-Log "FAILED: $_"
    # put things back if the active folder went missing
    if (-not (Test-Path $data) -and (Test-Path (Get-Stash $data $cur))) { Move-Item (Get-Stash $data $cur) $data }
    foreach ($s in $Shared) { $src = Join-Path $tmp $s; if ((Test-Path $src) -and -not (Test-Path (Join-Path $data $s))) { Move-Item $src (Join-Path $data $s) } }
  }
  Start-ClaudeApp
}

$p = Get-Profiles
switch ($Cmd) {
  'switch' {
    if (-not $Name) { throw 'Usage: aip switch <name>' }
    if ($Name -notmatch '^[A-Za-z0-9_-]+$') { throw 'Use letters, numbers, - or _ only.' }
    $script = Join-Path $Root 'bin\aip.ps1'; if (-not (Test-Path $script)) { $script = $PSCommandPath }
    if ($env:AIP_INLINE) { Invoke-Switch $Name; break }
    # Start the worker outside the Claude app's process tree so it survives the app closing.
    $cmdline = "powershell.exe -NoProfile -WindowStyle Hidden -File `"$script`" do-switch $Name"
    Invoke-CimMethod Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmdline } | Out-Null
    Write-Host "Switching Claude to '$Name'... the app will close and reopen." -ForegroundColor Green
  }
  'do-switch' { Invoke-Switch $Name }
  'current' {
    $data = Get-AppData
    "Claude app account: " + (Get-Current $data)
    $others = Get-ChildItem (Split-Path $data) -Directory -Filter 'aip-*' | Where-Object Name -ne 'aip-shared' | ForEach-Object { $_.Name.Substring(4) }
    if ($others) { "Also signed in (switch to any): " + ($others -join ', ') }
  }
  'rename' {
    $new = if ($Rest) { $Rest[0] } else { $null }
    if (-not $Name -or -not $new) { throw 'Usage: aip rename <old> <new>' }
    if ($new -notmatch '^[A-Za-z0-9_-]+$') { throw 'Use letters, numbers, - or _ only.' }
    $done = $false
    # Claude app account
    $data = Get-AppData
    if ((Get-Current $data) -eq $Name) {
      if (Test-Path (Get-Stash $data $new)) { throw "An account named '$new' already exists." }
      Set-Content (Join-Path $data $Marker) $new -Encoding utf8; $done = $true
    } elseif (Test-Path (Get-Stash $data $Name)) {
      if ((Get-Current $data) -eq $new -or (Test-Path (Get-Stash $data $new))) { throw "An account named '$new' already exists." }
      Rename-Item (Get-Stash $data $Name) ("aip-" + $new); $done = $true
    }
    if ($done) {
      $dir = Join-Path ([Environment]::GetFolderPath('Programs')) 'AI Profiles'
      $old = Join-Path $dir "Claude - $Name.lnk"
      if (Test-Path $old) { Remove-Item $old; & $PSCommandPath shortcut $new | Out-Null }
      Write-Host "Claude app account '$Name' is now '$new'." -ForegroundColor Green
    }
    # CLI / web profile
    if ($p.ContainsKey($Name)) {
      if ($p.ContainsKey($new)) { throw "A profile named '$new' already exists." }
      $src = Join-Path $Root $Name
      if (Test-Path $src) { Rename-Item $src $new }
      $p[$new] = $p[$Name]; $p.Remove($Name); Save-Profiles $p
      Write-Host "Profile '$Name' is now '$new'." -ForegroundColor Green; $done = $true
    }
    if (-not $done) { throw "No account or profile named '$Name'. Run: aip list" }
  }
  'add' {
    if (-not $Name) { throw 'Usage: aip add <name> [claude|codex|gemini|web|any]' }
    $tool = if ($Rest) { $Rest[0] } else { 'claude' }
    if ($tool -ne 'web' -and -not $Tools.ContainsKey($tool)) { throw "Unknown tool '$tool'" }
    New-Item -ItemType Directory -Force (Join-Path $Root $Name) | Out-Null
    $p[$Name] = @{ tool = $tool; created = (Get-Date).ToString('s') }
    Save-Profiles $p
    Write-Host "Added '$Name' ($tool). First launch: log in once, it is remembered." -ForegroundColor Green
  }
  'list' {
    try { & $PSCommandPath current } catch {}
    if ($p.Count -eq 0) { break }
    'CLI / web profiles:'
    $p.GetEnumerator() | Sort-Object Name | ForEach-Object {
      $mark = if ($env:AIP_PROFILE -eq $_.Name) { '*' } else { ' ' }
      '{0} {1,-16} {2}' -f $mark, $_.Name, $_.Value.tool
    }
  }
  'run' {
    $prof = Need $p
    if ($prof.tool -eq 'web') { throw "'$Name' is a web profile. Use: aip web $Name" }
    $exe = $Tools[$prof.tool].exe
    $args2 = @($Rest)
    if (-not $exe) { $exe = $args2[0]; $args2 = $args2 | Select-Object -Skip 1 }
    if (-not $exe) { throw 'For "any" profiles: aip run <name> <command> [args]' }
    Set-ProfileEnv $prof
    & $exe @args2
  }
  'shell' {
    $prof = Need $p
    if ($prof.tool -eq 'web') { throw 'Web profiles have no shell.' }
    Set-ProfileEnv $prof
    Write-Host "Profile '$Name' active. Type 'exit' to leave." -ForegroundColor Cyan
    powershell -NoExit -Command "function prompt { '[$Name] ' + (Get-Location) + '> ' }"
  }
  'web' {
    $prof = Need $p
    $url = if ($Rest) { $Rest[0] } else { 'https://claude.ai' }
    $dir = Join-Path $Root "$Name\browser"
    $browser = @(
      "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
      "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
      "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe",
      "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
      "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $browser) { throw 'Chrome or Edge not found.' }
    Start-Process $browser "--user-data-dir=`"$dir`" --no-first-run --new-window $url"
  }
  'shortcut' {
    if (-not $Name) { throw 'Usage: aip shortcut <name>' }
    $where = Join-Path ([Environment]::GetFolderPath('Programs')) 'AI Profiles'
    New-Item -ItemType Directory -Force $where | Out-Null
    $script = Join-Path $Root 'bin\aip.ps1'; if (-not (Test-Path $script)) { $script = $PSCommandPath }
    $icon = Get-AppxPackage -Name 'Claude*' | Select-Object -First 1 | ForEach-Object { Join-Path $_.InstallLocation 'app\Claude.exe' }
    $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $where "Claude - $Name.lnk"))
    $lnk.TargetPath = (Get-Command powershell.exe).Source
    $lnk.Arguments = "-NoProfile -WindowStyle Hidden -File `"$script`" do-switch $Name"
    $lnk.WorkingDirectory = $Root
    if ($icon -and (Test-Path $icon)) { $lnk.IconLocation = "$icon,0" }
    $lnk.Description = "Switch Claude to '$Name'"
    $lnk.Save()
    Write-Host "Shortcut created: $($lnk.FullName)" -ForegroundColor Green
  }
  'remove' {
    if (-not $Name) { throw 'Usage: aip remove <name>' }
    $data = Get-AppData
    $isApp = Test-Path (Get-Stash $data $Name)
    if ((Get-Current $data) -eq $Name) { throw "'$Name' is the account open in the Claude app. Switch to another account first: aip switch <other>" }
    if (-not $isApp -and -not $p.ContainsKey($Name)) { throw "No account or profile named '$Name'. Run: aip list" }
    $ok = if ($env:AIP_YES) { 'y' } else { Read-Host "Permanently delete '$Name' and its saved login, chats and settings on this PC? This cannot be undone. (y/N)" }
    if ($ok -ne 'y') { 'Cancelled.'; break }
    if ($isApp) {
      Remove-Item -Recurse -Force (Get-Stash $data $Name)
      Remove-Item (Join-Path ([Environment]::GetFolderPath('Programs')) "AI Profiles\Claude - $Name.lnk") -ErrorAction SilentlyContinue
      Write-Host "Claude app account '$Name' removed from this PC." -ForegroundColor Green
    }
    if ($p.ContainsKey($Name)) {
      Remove-Item -Recurse -Force (Join-Path $Root $Name) -ErrorAction SilentlyContinue
      $p.Remove($Name); Save-Profiles $p
      Write-Host "Profile '$Name' removed." -ForegroundColor Green
    }
  }
  default { Get-Help $PSCommandPath }
}
