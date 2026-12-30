param(
  [string]$ServerUrl = 'https://remote.makuri.tech',
  [string]$DshProfile = 'desktop',
  [string]$Launcher = $env:DSH_LAUNCHER
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$PackageSha256 = 'aaa1e14b8fa7efc01e065eaeb917b86819a5c240909c783d1f3b2edc21c27a4a'

function Find-DshLauncher {
  $candidates = New-Object System.Collections.Generic.List[string]
  if (-not [string]::IsNullOrWhiteSpace($Launcher)) { $candidates.Add($Launcher) }
  foreach ($name in @('dsh.cmd', 'dsh.exe')) {
    $command = Get-Command $name -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -ne $command -and $command.Source) { $candidates.Add($command.Source) }
  }

  $installDirs = New-Object System.Collections.Generic.List[string]
  $roots = @()
  if ($env:LOCALAPPDATA) {
    $roots += (Join-Path $env:LOCALAPPDATA 'Programs\DeepSeek Harness')
    $roots += (Join-Path $env:LOCALAPPDATA 'Programs\deepseek-harness-desktop')
    $roots += (Join-Path $env:LOCALAPPDATA 'Programs\DeepSeekHarness')
    $roots += (Join-Path $env:LOCALAPPDATA 'DeepSeek Harness')
    $roots += (Join-Path $env:LOCALAPPDATA 'DeepSeekHarness')
  }
  if ($env:ProgramFiles) {
    $roots += (Join-Path $env:ProgramFiles 'DeepSeek Harness')
    $roots += (Join-Path $env:ProgramFiles 'deepseek-harness-desktop')
    $roots += (Join-Path $env:ProgramFiles 'DeepSeekHarness')
  }
  if (${env:ProgramFiles(x86)}) {
    $roots += (Join-Path ${env:ProgramFiles(x86)} 'DeepSeek Harness')
  }
  $roots += 'C:\deepseek-harness-desktop'
  $roots += 'D:\deepseek-harness-desktop'
  foreach ($dir in $roots) { $installDirs.Add($dir) }

  try {
    $processes = Get-CimInstance Win32_Process -Filter "Name = 'DeepSeek Harness.exe'" -ErrorAction SilentlyContinue
    foreach ($process in $processes) {
      if ($process.ExecutablePath) { $installDirs.Add((Split-Path -Parent $process.ExecutablePath)) }
    }
  } catch {}

  try {
    $shell = New-Object -ComObject WScript.Shell
    $shortcutRoots = @(
      (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'),
      (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'),
      [Environment]::GetFolderPath('Desktop'),
      [Environment]::GetFolderPath('CommonDesktopDirectory')
    )
    foreach ($root in $shortcutRoots) {
      if (-not $root -or -not (Test-Path -LiteralPath $root)) { continue }
      $shortcuts = Get-ChildItem -LiteralPath $root -Filter '*.lnk' -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'DeepSeek.*Harness|DSH' }
      foreach ($shortcut in $shortcuts) {
        try {
          $target = $shell.CreateShortcut($shortcut.FullName).TargetPath
          if ($target -and (Test-Path -LiteralPath $target)) {
            $exeName = [IO.Path]::GetFileName($target)
            if ($exeName -match '^DeepSeek.*Harness.*\.exe$') { $installDirs.Add((Split-Path -Parent $target)) }
          }
        } catch {}
      }
    }
  } catch {}

  try {
    $uninstallRoots = @(
      'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
      'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
      'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($key in Get-ItemProperty -Path $uninstallRoots -ErrorAction SilentlyContinue) {
      if ($key.DisplayName -match 'DeepSeek.*Harness') {
        if ($key.InstallLocation) { $installDirs.Add($key.InstallLocation) }
        if ($key.DisplayIcon) {
          $iconPath = ($key.DisplayIcon -replace ',\s*-?\d+$', '').Trim('"')
          if (Test-Path -LiteralPath $iconPath -PathType Leaf) { $installDirs.Add((Split-Path -Parent $iconPath)) }
        }
      }
    }
  } catch {}

  foreach ($dir in $installDirs) {
    if (-not $dir) { continue }
    $candidates.Add((Join-Path $dir 'resources\runtime\cli\bin\dsh.cmd'))
  }
  foreach ($candidate in $candidates) {
    if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
      return (Resolve-Path -LiteralPath $candidate).Path
    }
  }
  return $null
}

function Save-RemoteFile {
  param([string]$Uri, [string]$Destination)
  for ($attempt = 1; $attempt -le 3; $attempt++) {
    try {
      Invoke-WebRequest -Uri $Uri -OutFile $Destination -UseBasicParsing -TimeoutSec 90
      return
    } catch {
      if ($attempt -eq 3) { throw }
      Start-Sleep -Seconds 2
    }
  }
}

if ($env:OS -ne 'Windows_NT') { throw 'This installer currently supports Windows only.' }

$launcherPath = Find-DshLauncher
if (-not $launcherPath) {
  throw 'DeepSeek Harness Desktop was not found. Install it and open it once, or follow the manual installation steps in README.md.'
}
Write-Host "[ds-harness-remote] Using DSH launcher: $launcherPath"

$dshHome = if ($env:DSH_HOME) { $env:DSH_HOME } else { Join-Path $HOME '.dsh' }
if ($DshProfile -eq 'desktop') {
  $desktopProfileDir = Join-Path $dshHome 'profiles\desktop'
  if (-not (Test-Path -LiteralPath $desktopProfileDir -PathType Container)) {
    throw 'DeepSeek Harness Desktop has not been initialized yet. Open it once, fully quit it (including the tray icon), then run the installer again.'
  }
  $desktopProcesses = Get-CimInstance Win32_Process -Filter "Name = 'DeepSeek Harness.exe'" -ErrorAction SilentlyContinue
  if ($desktopProcesses) {
    throw 'DeepSeek Harness Desktop is still running. Fully quit it (including the tray icon), then run the installer again.'
  }
}

$installDir = Join-Path $env:LOCALAPPDATA 'ds-harness-remote-makuri'
New-Item -ItemType Directory -Path $installDir -Force | Out-Null
$packagePath = Join-Path $installDir 'ds-harness-remote-makuri.tgz'
$packageUrl = $ServerUrl.TrimEnd('/') + '/ds-harness-remote-makuri.tgz'

Write-Host "[ds-harness-remote] Downloading package from $packageUrl"
Save-RemoteFile -Uri $packageUrl -Destination $packagePath
$actualHash = (Get-FileHash -LiteralPath $packagePath -Algorithm SHA256).Hash.ToLowerInvariant()
if ($actualHash -ne $PackageSha256.ToLowerInvariant()) {
  Remove-Item -LiteralPath $packagePath -Force -ErrorAction SilentlyContinue
  throw "Package checksum mismatch. Expected $PackageSha256 but got $actualHash."
}
Write-Host '[ds-harness-remote] Package checksum verified.'

Write-Host "[ds-harness-remote] Installing into DSH profile '$DshProfile'..."
& $launcherPath plugin --profile $DshProfile add -w $packagePath
if ($LASTEXITCODE -ne 0) {
  throw "DSH plugin installation failed with exit code $LASTEXITCODE."
}

$installedManifest = Join-Path $dshHome ("profiles\$DshProfile\node_modules\ds-harness-remote\package.json")
if (-not (Test-Path -LiteralPath $installedManifest -PathType Leaf)) {
  Write-Warning "The DSH command finished, but $installedManifest was not found. Check the profile output above."
}

Write-Host ''
Write-Host '[ds-harness-remote] Installation complete.'
Write-Host "Server URL: $ServerUrl"
Write-Host 'Next: fully quit DeepSeek Harness (including the tray icon), reopen it, open Remote, and sign in with your account.'
