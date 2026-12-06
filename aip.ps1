<#
  aip - AI Profile switcher
  Keeps each account's login in its own isolated folder, so you switch
  accounts instantly without ever logging out.

  Usage:
    aip add <name> [tool]        create a profile (tool: claude|codex|gemini|web|any)
    aip list                     show profiles
    aip run <name> [args...]     launch the profile's CLI with its own login
    aip web <name> [url]         open a separate browser profile (claude.ai, chatgpt...)
    aip desktop <name>           open the Claude desktop app as that account
                                 (created on first use; "main" = your normal account)
    aip shortcut <name> [desktop] Start-menu shortcut for that account (or on the Desktop)
    aip shell <name>             open a PowerShell with the profile active
    aip remove <name>            delete a profile (and its saved login)

  How it works: each CLI reads its login/config from a folder chosen by an
  environment variable. aip points that variable at a per-profile folder.
#>
param([Parameter(Position=0)][string]$Cmd = 'list',
      [Parameter(Position=1)][string]$Name,
      [Parameter(Position=2, ValueFromRemainingArguments=$true)][string[]]$Rest)

$Root = Join-Path $env:USERPROFILE '.aip'
$Db   = Join-Path $Root 'profiles.json'
New-Item -ItemType Directory -Force $Root | Out-Null

# tool -> how to isolate it
$Tools = @{
  claude = @{ exe = 'claude'; vars = @('CLAUDE_CONFIG_DIR') }
  codex  = @{ exe = 'codex';  vars = @('CODEX_HOME') }
  gemini = @{ exe = 'gemini'; vars = @('GEMINI_CLI_HOME') }
  # 'any' = generic: fake the home folder (works for most CLIs that store auth in ~)
  any    = @{ exe = $null;    vars = @('HOME','USERPROFILE') }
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

$PendingFile = Join-Path $Root 'login-pending'
function Get-ClaudeExe {
  $e = Get-AppxPackage -Name 'Claude*' | Select-Object -First 1 | ForEach-Object { Join-Path $_.InstallLocation 'app\Claude.exe' }
  if (-not $e -or -not (Test-Path $e)) { $e = Get-CimInstance Win32_Process -Filter "Name='claude.exe'" | Select-Object -First 1 -ExpandProperty ExecutablePath }
  if (-not $e) { throw 'Claude desktop app not found.' }
  $e
}

$p = Get-Profiles
switch ($Cmd) {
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
    if ($p.Count -eq 0) { Write-Host 'No profiles yet. Try: aip add work claude'; break }
    $p.GetEnumerator() | Sort-Object Name | ForEach-Object {
      $mark = if ($env:AIP_PROFILE -eq $_.Name) { '*' } else { ' ' }
      '{0} {1,-16} {2}' -f $mark, $_.Name, $_.Value.tool
    }
  }
  'run' {
    $prof = Need $p
    if ($prof.tool -eq 'web') { throw "'$Name' is a web profile. Use: aip web $Name" }
    if ($prof.tool -eq 'desktop') { throw "'$Name' is a desktop profile. Use: aip desktop $Name" }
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
  'desktop' {
    # Opens the Claude desktop app as this profile: its own window, its own login.
    if (-not $Name) { throw 'Usage: aip desktop <name>   (or "aip desktop main" for your normal account)' }
    $exe = Get-CimInstance Win32_Process -Filter "Name='claude.exe'" | Select-Object -First 1 -ExpandProperty ExecutablePath
    if (-not $exe) {
      $pkg = Get-AppxPackage -Name 'Claude*' | Select-Object -First 1
      if ($pkg) { $exe = Join-Path $pkg.InstallLocation 'app\Claude.exe' }
    }
    if (-not $exe) { $exe = "$env:LOCALAPPDATA\AnthropicClaude\claude.exe" }
    if (-not (Test-Path $exe)) { throw 'Claude desktop app not found.' }
    if ($Name -eq 'main') { Start-Process $exe; break }
    if (-not $p.ContainsKey($Name)) {
      $p[$Name] = @{ tool = 'desktop'; created = (Get-Date).ToString('s') }; Save-Profiles $p
      Write-Host "Created desktop profile '$Name'. Log in once in the new window." -ForegroundColor Green
    }
    $dir = Join-Path $Root "$Name\desktop"
    New-Item -ItemType Directory -Force $dir | Out-Null
    Start-Process $exe "--user-data-dir=`"$dir`""
  }
  'login' {
    # Windows sends the browser's "Open Claude" link to the main app. While a login
    # is pending, aip takes over claude:// links and passes the next one to <name>.
    # Needs the browser set to open claude:// links with aip-link.exe (one-time).
    if (-not $Name) { throw 'Usage: aip login <name>' }
    Set-Content $PendingFile $Name -Encoding utf8
    Write-Host "Ready. Now click 'Open Claude' in the browser; it will go to '$Name'." -ForegroundColor Green
    Write-Host "(Only that one link is redirected; after it, links go to your normal account again.)"
  }
  'route' {
    # Called by Windows with a claude:// link while a login is pending.
    $link = $Name
    if ($link -notmatch '^claude://') { break }
    $target = if (Test-Path $PendingFile) { (Get-Content $PendingFile -Raw).Trim() } else { $null }
    Remove-Item $PendingFile -ErrorAction SilentlyContinue
    $exe = Get-ClaudeExe
    if ($target) { Start-Process $exe "--user-data-dir=`"$(Join-Path $Root "$target\desktop")`" -- `"$link`"" }
    else { Start-Process $exe "-- `"$link`"" }
  }
  'unlogin' { Remove-Item $PendingFile -ErrorAction SilentlyContinue; 'Pending login cancelled.' }
  'shortcut' {
    # Start-menu shortcut that opens the Claude app as this account (local to this PC).
    if (-not $Name) { throw 'Usage: aip shortcut <name>   (or "main")' }
    $where = if ($Rest -and $Rest[0] -eq 'desktop') { [Environment]::GetFolderPath('Desktop') }
             else { Join-Path ([Environment]::GetFolderPath('Programs')) 'AI Profiles' }
    New-Item -ItemType Directory -Force $where | Out-Null
    $script = Join-Path $Root 'bin\aip.ps1'
    if (-not (Test-Path $script)) { $script = $PSCommandPath }
    $icon = Get-AppxPackage -Name 'Claude*' | Select-Object -First 1 | ForEach-Object { Join-Path $_.InstallLocation 'app\Claude.exe' }
    $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $where "Claude - $Name.lnk"))
    $lnk.TargetPath = (Get-Command powershell.exe).Source
    $lnk.Arguments = "-NoProfile -WindowStyle Hidden -File `"$script`" desktop $Name"
    $lnk.WorkingDirectory = $Root
    if ($icon -and (Test-Path $icon)) { $lnk.IconLocation = "$icon,0" }
    $lnk.Description = "Open Claude as '$Name'"
    $lnk.Save()
    Write-Host "Shortcut created: $($lnk.FullName)" -ForegroundColor Green
  }
  'remove' {
    Need $p | Out-Null
    $ok = Read-Host "Delete '$Name' and its saved login? (y/N)"
    if ($ok -eq 'y') {
      Remove-Item -Recurse -Force (Join-Path $Root $Name) -ErrorAction SilentlyContinue
      $p.Remove($Name); Save-Profiles $p; Write-Host 'Removed.'
    }
  }
  default { Get-Help $PSCommandPath }
}
