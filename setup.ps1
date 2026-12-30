# Sets up the Fire TVs on your network, from any PowerShell window on a Windows PC:
#
#   irm https://raw.githubusercontent.com/don007shfx/dontv/main/setup.ps1 | iex
#
# It finds the TVs, lists their names and addresses, and asks which ones to set up.
# To give an address or flags:
#
#   & ([scriptblock]::Create((irm https://raw.githubusercontent.com/don007shfx/dontv/main/setup.ps1))) <tv-ip>
#
# It downloads dontv to %USERPROFILE%\dontv (or updates it) and runs scripts/setup.sh there.
# From a clone: .\setup.ps1, or .\setup.ps1 <tv-ip>. Add --dry-run to see the plan, -y to skip the questions,
# or a script name to run just that on the TV: <tv-ip> repair, <tv-ip> updates allow.
# Needs Git for Windows and Android platform-tools; it offers the winget line for a missing one.
$missing = @()
if (-not (Get-Command git.exe -ErrorAction SilentlyContinue)) { $missing += "Git.Git" }
if (-not $env:ADB -and -not (Get-Command adb.exe -ErrorAction SilentlyContinue)) { $missing += "Google.PlatformTools" }
if ($missing) {
  Write-Host "Install what is missing, open a new PowerShell window and run this again:"
  $missing | ForEach-Object { Write-Host "  winget install --id $_ -e" }
  return
}
$root = $PSScriptRoot
if (-not $root -or -not (Test-Path (Join-Path $root "scripts\setup.sh"))) {
  $root = Join-Path $env:USERPROFILE "dontv"
  if (Test-Path (Join-Path $root ".git")) { git -C $root pull --ff-only --quiet }
  else { git clone --quiet https://github.com/don007shfx/dontv.git $root }
  if (-not (Test-Path (Join-Path $root "scripts\setup.sh"))) { Write-Host "error: could not download dontv to $root"; return }
}
powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root "windows\dumbtv.ps1") setup @args
