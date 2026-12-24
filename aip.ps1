<#
  aip - AI Profile switcher
  Keep several accounts of your AI tools signed in and switch between them
  without ever logging out.

  Usage:
    aip switch <name>            switch the Claude desktop app to that account
                                 (new name = new account, sign in once; "main" = your first one)
    aip open <name>              run a saved account in its own window, alongside the main one
    aip close <name>             close that account's window
    aip setup-login              one time: let sign-in links go to any open account
    aip sync-mcp                 give every account every MCP server (also done on switch/open)
    aip current                  show which account the Claude app is using
    aip shortcut [name]          Start-menu shortcut for that account (no name: the account picker)
    aip pick                     the clickable account picker ("Claude accounts" in the Start menu)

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

$Root = if ($env:AIP_HOME) { $env:AIP_HOME } else { Join-Path $env:USERPROFILE '.aip' }   # AIP_HOME: for tests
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
  # Directory.Move is all-or-nothing. Move-Item is not: on a locked folder it moves
  # files one by one, which splits an account in two and loses its login key.
  if (Test-Path -LiteralPath $to) { throw "'$to' already exists." }
  for ($i = 0; $i -lt 40; $i++) {
    try { [IO.Directory]::Move($from, $to); return }
    catch { Start-Sleep -Milliseconds 500 }
  }
  throw "Could not move '$from' (still in use)."
}
function Get-AppProcs($folder) {
  # Claude app processes. $folder = $null -> the main window; otherwise the background
  # window running from that folder. Other background accounts are left alone.
  Get-CimInstance Win32_Process -Filter "Name='claude.exe'" | Where-Object {
    ($_.ExecutablePath -like '*WindowsApps*Claude*' -or $_.ExecutablePath -like '*AnthropicClaude*') -and
    $(if ($folder) { $_.CommandLine -like "*--user-data-dir=*$folder*" } else { $_.CommandLine -notlike '*--user-data-dir=*' })
  }
}
function Stop-ClaudeApp($folder) {
  if ($env:AIP_NO_APP) { return }
  Get-AppProcs $folder | ForEach-Object { $pr = Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue; if ($pr) { [void]$pr.CloseMainWindow() } }
  for ($i = 0; $i -lt 20 -and (Get-AppProcs $folder); $i++) { Start-Sleep -Milliseconds 500 }
  Get-AppProcs $folder | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  Start-Sleep 2
}
function Stop-AllClaude($data) {
  # Every window has to close: background accounts run programs out of the active folder.
  if ($env:AIP_NO_APP) { return }
  $base = Split-Path $data
  $all = @(Get-CimInstance Win32_Process)
  $ids = @{}; $all | Where-Object { $_.Name -eq 'claude.exe' -and ($_.ExecutablePath -like '*WindowsApps*Claude*' -or $_.ExecutablePath -like '*AnthropicClaude*' -or $_.ExecutablePath -like "$base\*") } | ForEach-Object { $ids[$_.ProcessId] = $_.CreationDate }
  do {
    $n = $ids.Count
    $all | Where-Object { -not $ids.ContainsKey($_.ProcessId) -and $ids.ContainsKey($_.ParentProcessId) -and $_.CreationDate -ge $ids[$_.ParentProcessId] } | ForEach-Object { $ids[$_.ProcessId] = $_.CreationDate }
  } while ($ids.Count -gt $n)
  # Only Claude and its helpers. A browser or editor opened from Claude is left alone.
  $helpers = 'claude.exe','cmd.exe','powershell.exe','pwsh.exe','bash.exe','sh.exe','node.exe','python.exe','uv.exe','uvx.exe','conhost.exe','git.exe','rg.exe'
  $kill = @($all | Where-Object { $_.ProcessId -ne $PID -and $ids.ContainsKey($_.ProcessId) -and ($helpers -contains $_.Name -or $_.ExecutablePath -like "$base\*") })
  $live = { $kill | Where-Object { $q = Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue; $q -and [math]::Abs(($q.StartTime - $_.CreationDate).TotalSeconds) -lt 2 } }
  & $live | Where-Object Name -eq 'claude.exe' | ForEach-Object { $q = Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue; if ($q) { [void]$q.CloseMainWindow() } }
  for ($i = 0; $i -lt 20 -and (& $live); $i++) { Start-Sleep -Milliseconds 500 }
  & $live | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  Start-Sleep 2
}
function Start-ClaudeApp {
  if ($env:AIP_NO_APP) { return }
  $app = Get-StartApps | Where-Object { $_.Name -eq 'Claude' } | Select-Object -First 1
  if ($app) { Start-Process "shell:AppsFolder\$($app.AppID)"; return }
  $exe = "$env:LOCALAPPDATA\AnthropicClaude\claude.exe"
  if (Test-Path $exe) { Start-Process $exe }
}
function Remove-SharedCopy($path) {
  # A background account links to the shared downloads (junction) or has its own copy.
  if (-not (Test-Path $path)) { return }
  if ((Get-Item $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { cmd /c rmdir "$path" | Out-Null }   # removes only the link
  else { Remove-Item -Recurse -Force $path }                                                               # duplicate download
}
function Get-AccountFolders($data) {
  @($data) + @(Get-ChildItem (Split-Path $data) -Directory -Filter 'aip-*' | Where-Object Name -ne 'aip-shared' | ForEach-Object FullName)
}
function Sync-Mcp($data) {
  # Every account gets every MCP server any account has (the active account wins on conflicts).
  $all = [ordered]@{}
  foreach ($f in (Get-AccountFolders $data | Sort-Object { $_ -eq $data })) {   # active last, so it wins
    $cfg = Join-Path $f 'claude_desktop_config.json'
    if (-not (Test-Path $cfg)) { continue }
    try { $j = Get-Content $cfg -Raw | ConvertFrom-Json } catch { continue }
    if ($j.mcpServers) { $j.mcpServers.PSObject.Properties | ForEach-Object { $all[$_.Name] = $_.Value } }
  }
  if ($all.Count -eq 0) { return }
  foreach ($f in Get-AccountFolders $data) {
    $cfg = Join-Path $f 'claude_desktop_config.json'
    $j = if (Test-Path $cfg) { try { Get-Content $cfg -Raw | ConvertFrom-Json } catch { $null } } else { [pscustomobject]@{} }
    if ($null -eq $j) { continue }   # unreadable: leave it alone
    if (-not $j.mcpServers) { $j | Add-Member -NotePropertyName mcpServers -NotePropertyValue ([pscustomobject]@{}) -Force }
    $changed = $false
    foreach ($k in $all.Keys) {
      if (-not $j.mcpServers.PSObject.Properties[$k]) { $j.mcpServers | Add-Member -NotePropertyName $k -NotePropertyValue $all[$k]; $changed = $true }
    }
    if ($changed) {
      if (Test-Path $cfg) { Copy-Item $cfg "$cfg.aip-bak" -Force }
      [IO.File]::WriteAllText($cfg, ($j | ConvertTo-Json -Depth 100), (New-Object Text.UTF8Encoding $false))
      Write-Log "mcp sync: added servers to $f"
    }
  }
}
function Invoke-Switch($target) {
  # Runs outside the app, because closing the app ends everything started inside it.
  $lock = New-Object Threading.Mutex($false, 'Local\aip-switch')
  try { $mine = $lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $mine = $true }
  if (-not $mine) { Write-Log "ignored switch to $target (one is already running)"; return }
  $failed = $null; $reopen = @()
  try {
    $data = Get-AppData
    $cur = Get-Current $data
    Write-Log "switch $cur -> $target"
    if ($cur -eq $target) { Start-ClaudeApp; return }
    $stash = Get-Stash $data $cur
    $dst = Get-Stash $data $target
    $tmp = Join-Path (Split-Path $data) 'aip-shared'
    if (Test-Path $stash) { throw "A second '$cur' folder is in the way: $stash" }
    if (-not $env:AIP_NO_APP) { $reopen = @(Get-AccountFolders $data | Where-Object { $_ -ne $data -and $_ -ne $dst -and (Get-AppProcs $_) } | ForEach-Object { (Split-Path $_ -Leaf).Substring(4) }) }
    Stop-AllClaude $data
    try {
      Sync-Mcp $data
      # 1. take the shared downloads out so they stay with the active account
      New-Item -ItemType Directory -Force $tmp | Out-Null
      foreach ($s in $Shared) {
        $src = Join-Path $data $s; $to = Join-Path $tmp $s
        if (-not (Test-Path $src)) { continue }
        Remove-SharedCopy $to
        Move-Retry $src $to
      }
      # 2. current account aside, target account in (or a fresh folder for a new account)
      Set-Content (Join-Path $data $Marker) $cur -Encoding utf8
      Move-Retry $data $stash
      if (Test-Path $dst) { Move-Retry $dst $data } else { New-Item -ItemType Directory $data | Out-Null }
      Set-Content (Join-Path $data $Marker) $target -Encoding utf8
      Write-Log "ok, now $target"
    } catch {
      $failed = "$_"
      if (-not (Test-Path $data) -and (Test-Path $stash)) { Move-Retry $stash $data }
    }
    # 3. shared downloads back in, whichever account ended up active
    foreach ($s in $Shared) {
      $src = Join-Path $tmp $s; $to = Join-Path $data $s
      if (-not (Test-Path $src)) { continue }
      Remove-SharedCopy $to
      Move-Retry $src $to
    }
    if (-not (Get-ChildItem $tmp -Force -ErrorAction SilentlyContinue)) { Remove-Item $tmp -ErrorAction SilentlyContinue }
    Start-ClaudeApp
    foreach ($n in $reopen) { & $PSCommandPath open $n | Out-Null }
  } catch { $failed = "$failed $_".Trim() }
  finally { $lock.ReleaseMutex() }
  if ($failed) {
    Write-Log "FAILED: $failed"
    if ($env:AIP_INLINE) { "FAILED: $failed" }
    else { [void](New-Object -ComObject WScript.Shell).Popup("Could not switch to '$target'. Your accounts were not changed.`n`n$failed", 0, 'aip', 48) }
  }
}

$AddNew = '+ Add account'
function Select-Account($names, $title, $question) {
  # One button per account.
  if ($env:AIP_PICK) { return $env:AIP_PICK }
  Add-Type -AssemblyName System.Windows.Forms, System.Drawing
  $f = New-Object Windows.Forms.Form -Property @{ Text = $title; TopMost = $true; StartPosition = 'CenterScreen'; FormBorderStyle = 'FixedDialog'; MaximizeBox = $false; MinimizeBox = $false; AutoSize = $true; AutoSizeMode = 'GrowAndShrink'; Font = (New-Object Drawing.Font 'Segoe UI', 11) }
  $panel = New-Object Windows.Forms.FlowLayoutPanel -Property @{ FlowDirection = 'TopDown'; AutoSize = $true; WrapContents = $false; Padding = 16 }
  $panel.Controls.Add((New-Object Windows.Forms.Label -Property @{ Text = $question; AutoSize = $true; Margin = 6 }))
  foreach ($n in $names) {
    $b = New-Object Windows.Forms.Button -Property @{ Text = $n; Width = 280; Height = 40; Margin = 6; UseMnemonic = $false }
    $b.Add_Click({ $f.Tag = $this.Text; $f.Close() })
    $panel.Controls.Add($b)
  }
  $f.Controls.Add($panel)
  $f.Add_Shown({ $f.Activate() })
  [void]$f.ShowDialog()
  $f.Tag   # empty when the window was just closed
}
function Send-Link($link, $folder) {
  # $folder = $null -> the main window
  if ($env:AIP_NO_APP) { "SENT to " + $(if ($folder) { Split-Path $folder -Leaf } else { 'main window' }); return }
  $pkg = Get-AppxPackage -Name 'Claude*' | Select-Object -First 1
  $exe = if ($pkg) { Join-Path $pkg.InstallLocation 'app\Claude.exe' } else { "$env:LOCALAPPDATA\AnthropicClaude\claude.exe" }
  if ($folder) { Start-Process $exe "--user-data-dir=`"$folder`" -- `"$link`""; return }
  if (-not $pkg) { Start-Process $exe "-- `"$link`""; return }
  # name the Claude package, or Windows would hand the link straight back to aip
  [void][Windows.System.Launcher, Windows.System, ContentType = WindowsRuntime]
  $o = New-Object Windows.System.LauncherOptions
  $o.TargetApplicationPackageFamilyName = $pkg.PackageFamilyName
  [void][Windows.System.Launcher]::LaunchUriAsync([Uri]$link, $o)
  Start-Sleep 3   # the launch is asynchronous; do not exit under it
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
  'open' {
    # Run a saved, signed-in account in its own window next to the main one.
    if (-not $Name) { throw 'Usage: aip open <name>' }
    $data = Get-AppData
    if ((Get-Current $data) -eq $Name) { Start-ClaudeApp; 'That account is the main window; brought it up.'; break }
    $dir = Get-Stash $data $Name
    if (-not (Test-Path $dir)) { throw "No saved account '$Name'. Create it first with: aip switch $Name" }
    Sync-Mcp $data
    # (if it is already running, launching it again just brings its window forward)
    # link the big shared downloads instead of downloading them again
    foreach ($s in $Shared) {
      $link = Join-Path $dir $s; $real = Join-Path $data $s
      if ((Test-Path $real) -and -not (Test-Path $link)) { cmd /c mklink /J "$link" "$real" | Out-Null }
    }
    if ($env:AIP_NO_APP) { break }
    $exe = Get-AppxPackage -Name 'Claude*' | Select-Object -First 1 | ForEach-Object { Join-Path $_.InstallLocation 'app\Claude.exe' }
    if (-not $exe -or -not (Test-Path $exe)) { $exe = "$env:LOCALAPPDATA\AnthropicClaude\claude.exe" }
    Start-Process $exe "--user-data-dir=`"$dir`""
    Write-Host "Opened '$Name' in its own window." -ForegroundColor Green
  }
  'route' {
    # Windows calls this with every claude:// link. Any web page can open one, so be strict:
    # a quote or space could smuggle extra options into the app's command line.
    if ($Rest -or $Name -notmatch '^claude://[^\s"]+$') { throw 'Not a valid claude:// link.' }
    $data = Get-AppData; $cur = Get-Current $data
    $open = @(Get-AccountFolders $data | Where-Object { $_ -ne $data -and ($env:AIP_NO_APP -or (Get-AppProcs $_)) } | ForEach-Object { (Split-Path $_ -Leaf).Substring(4) })
    if ($Name -notlike 'claude://login*' -or -not $open) { Send-Link $Name $null; break }
    # guessing could sign the wrong account in, so ask
    $to = Select-Account (@($open) + $cur) 'Claude sign-in' 'Which account are you signing in to?'
    if (-not $to) { break }
    if ($to -eq $cur) { Send-Link $Name $null } else { Send-Link $Name (Get-Stash $data $to) }
  }
  'setup-login' {
    # The Store version of Claude keeps registry changes made inside it private, so Windows
    # Settings would never see them. Do the work from a process started outside the app.
    $script = Join-Path $Root 'bin\aip.ps1'; if (-not (Test-Path $script)) { $script = $PSCommandPath }
    Invoke-CimMethod Win32_Process -MethodName Create -Arguments @{ CommandLine = "powershell.exe -NoProfile -WindowStyle Hidden -File `"$script`" do-setup-login" } | Out-Null
    'Windows Settings will open. Click CLAUDE, choose aip, then Set default. To undo, choose Claude there.'
  }
  'do-setup-login' {
    # Offer aip as an app that can open claude:// links. Only the user can choose it, in Settings.
    $script = Join-Path $Root 'bin\aip.ps1'; if (-not (Test-Path $script)) { $script = $PSCommandPath }
    $c = 'HKCU:\Software\Classes\aip.claude'; $k = 'HKCU:\Software\aip\Capabilities'
    # Windows Settings does not list script hosts such as powershell.exe, so build a tiny program.
    # shortcut: needs Windows PowerShell 5.1 (PowerShell 7 cannot build one), ship an exe if that matters.
    $exe = Join-Path (Split-Path $script) 'aip-link.exe'
    if (Test-Path $exe) { Remove-Item $exe }
    & {
      Add-Type -OutputType WindowsApplication -OutputAssembly $exe -TypeDefinition @"
using System; using System.Diagnostics; using System.IO; using System.Reflection; using System.Text.RegularExpressions;
[assembly: AssemblyTitle("aip")] [assembly: AssemblyProduct("aip")]
class AipLink {
  static void Main(string[] a) {
    string run;
    if (a.Length == 0) run = "pick";
    else if (a.Length == 2 && a[0] == "open" && Regex.IsMatch(a[1], "^[A-Za-z0-9_-]+\\z")) run = "open " + a[1];
    else if (a.Length == 1 && Regex.IsMatch(a[0], "^claude://[^\\s\"]+\\z")) run = "route \"" + a[0] + "\"";
    else return;
    string s = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "aip.ps1");
    Process.Start(new ProcessStartInfo("powershell.exe", "-NoProfile -File \"" + s + "\" " + run) { UseShellExecute = false, CreateNoWindow = true });
  }
}
"@
    }
    New-Item -Force "$c\shell\open\command", "$k\URLAssociations" | Out-Null
    Set-Item $c 'aip (Claude account picker)'
    New-ItemProperty $c 'URL Protocol' -Value '' -Force | Out-Null
    Set-Item "$c\shell\open\command" "`"$exe`" `"%1`""
    New-ItemProperty $k ApplicationName -Value 'aip' -Force | Out-Null
    New-ItemProperty $k ApplicationDescription -Value 'Sends Claude sign-in links to the right account' -Force | Out-Null
    New-ItemProperty "$k\URLAssociations" claude -Value 'aip.claude' -Force | Out-Null
    New-ItemProperty 'HKCU:\Software\RegisteredApplications' aip -Value 'Software\aip\Capabilities' -Force | Out-Null
    # tell Windows the list of link apps changed
    Add-Type -Namespace Aip -Name Shell -MemberDefinition '[DllImport("shell32.dll")] public static extern void SHChangeNotify(int e, uint f, IntPtr a, IntPtr b);'
    [Aip.Shell]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)
    if (-not $env:AIP_NO_APP) { Start-Process 'ms-settings:defaultapps?registeredAppUser=aip' }
    & $PSCommandPath shortcut | Out-Null
  }
  'pick' {
    # The clickable switcher: no terminal is visible, so problems go to a message box.
    try {
      $data = Get-AppData; $cur = Get-Current $data
      $names = @($cur) + @(Get-AccountFolders $data | Where-Object { $_ -ne $data } | ForEach-Object { (Split-Path $_ -Leaf).Substring(4) }) + $AddNew
      $to = Select-Account $names 'Claude accounts' 'Open which account?'
      if (-not $to) { break }
      if ($to -eq $AddNew) {
        Add-Type -AssemblyName Microsoft.VisualBasic
        $to = [Microsoft.VisualBasic.Interaction]::InputBox('Name for the new account (letters, numbers, - or _):', 'Claude accounts').Trim()
        if (-not $to) { break }
        if ($to -notmatch '^[A-Za-z0-9_-]+$' -or $to -eq 'shared') { throw 'Use letters, numbers, - or _ only.' }
        if ($names -contains $to) { throw "An account named '$to' already exists." }
        New-Item -ItemType Directory (Get-Stash $data $to) | Out-Null
      }
      & $PSCommandPath open $to | Out-Null
    } catch { if ($env:AIP_NO_APP) { throw }; [void](New-Object -ComObject WScript.Shell).Popup("$_", 0, 'Claude accounts', 48) }
  }
  'close' {
    if (-not $Name) { throw 'Usage: aip close <name>' }
    $dir = Get-Stash (Get-AppData) $Name
    Stop-ClaudeApp $dir; "Closed '$Name'."
  }
  'sync-mcp' { Sync-Mcp (Get-AppData); 'MCP servers synced across all accounts. Restart open windows to load new ones.' }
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
    # no name: the 'Claude accounts' switcher itself
    $where = Join-Path ([Environment]::GetFolderPath('Programs')) 'AI Profiles'
    New-Item -ItemType Directory -Force $where | Out-Null
    $script = Join-Path $Root 'bin\aip.ps1'; if (-not (Test-Path $script)) { $script = $PSCommandPath }
    $icon = Get-AppxPackage -Name 'Claude*' | Select-Object -First 1 | ForEach-Object { Join-Path $_.InstallLocation 'app\Claude.exe' }
    $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $where $(if ($Name) { "Claude - $Name.lnk" } else { 'Claude accounts.lnk' })))
    $exe = Join-Path (Split-Path $script) 'aip-link.exe'
    if (-not (Test-Path $exe)) { throw 'Run this first: aip setup-login' }
    $lnk.TargetPath = $exe
    $lnk.Arguments = if ($Name) { "open $Name" } else { '' }
    $lnk.WorkingDirectory = $Root
    if ($icon -and (Test-Path $icon)) { $lnk.IconLocation = "$icon,0" }
    $lnk.Description = if ($Name) { "Open Claude as '$Name'" } else { 'Open any of your Claude accounts' }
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
      $dir = Get-Stash $data $Name
      Stop-ClaudeApp $dir
      foreach ($s in $Shared) {   # unlink shared downloads first so they are never deleted
        $l = Join-Path $dir $s
        if ((Test-Path $l) -and ((Get-Item $l -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { cmd /c rmdir "$l" | Out-Null }
      }
      Remove-Item -Recurse -Force $dir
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
