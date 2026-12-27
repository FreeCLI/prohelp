#!/usr/bin/env pwsh
<#
.SYNOPSIS
  Live terminal tour comparing Legacy Boxed, ProHelp 0.8.0, and Redesigned ProHelp.
.EXAMPLE
  pwsh -File scripts/tour.ps1
#>
param(
  [string]$Exe = "",
  [string]$BeforeDir = ""
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
if (-not $Exe) {
  $Exe = Join-Path $RepoRoot "prohelp.exe"
}
if (-not $BeforeDir) {
  $cand = Join-Path $env:LOCALAPPDATA "AgentWorkspace\temp\scratch\2026-12-26\prohelp-redesign\before"
  if (Test-Path $cand) { $BeforeDir = $cand }
}

$ESC = [char]27
function Header([string]$Title, [string]$Sub = "") {
  Write-Host ""
  Write-Host "$ESC[1;36m$Title$ESC[0m"
  if ($Sub) { Write-Host "$ESC[2m$Sub$ESC[0m" }
  Write-Host "$ESC[2m------------------------------------------------------------$ESC[0m"
}

$env:TERM = "xterm-256color"
$env:FORCE_COLOR = "1"
$env:PROHELP_FORCE_TTY = "1"
$env:PROHELP_UNICODE = "1"
$env:COLUMNS = "88"
$env:LINES = "48"
Remove-Item Env:NO_COLOR -ErrorAction SilentlyContinue
Remove-Item Env:PROHELP_QUIET -ErrorAction SilentlyContinue

Header "ProHelp Design Tour" "Live ANSI output in your active terminal theme"

if ($BeforeDir -and (Test-Path (Join-Path $BeforeDir "legacy-boxed.ansi"))) {
  Header "1. Legacy Boxed Help (historical reference)" "Heavy frame walls and fixed borders"
  [Console]::Out.Write([System.IO.File]::ReadAllText((Join-Path $BeforeDir "legacy-boxed.ansi"), [System.Text.Encoding]::UTF8))
}

if ($BeforeDir -and (Test-Path (Join-Path $BeforeDir "prohelp-bare.ansi"))) {
  Header "2. Previous 0.8.0 Bare Run" "Included Quick start usage dump & mixed cyan/green palette"
  [Console]::Out.Write([System.IO.File]::ReadAllText((Join-Path $BeforeDir "prohelp-bare.ansi"), [System.Text.Encoding]::UTF8))
}

Header "3. Redesigned Blank Run (global help app INSTALLED)" "Intro + Links + -h + global help <cmd> <topic>, no usage dump"
$env:PROHELP_SIMULATE_HELP_APP = "1"
& $Exe

Header "4. Redesigned Blank Run (global help app NOT installed)" "Still shows help <cmd> <topic>, plus colorized install line underneath"
$env:PROHELP_SIMULATE_HELP_APP = "0"
& $Exe

Header "5. Redesigned Tar Preview (help NOT installed)" "Showing how another CLI renders with the same schema rules"
& $Exe examples/tar.kdl

$env:PROHELP_SIMULATE_HELP_APP = "1"
Header "6. Redesigned Usage (-h)" "Minimalist unboxed columns, Cyan commands/flags, Bold neutral headings"
& $Exe -h

Header "7. Redesigned Topics Directory" "prohelp help topics"
& $Exe help topics

Header "8. Redesigned Info Page" "prohelp help info"
& $Exe help info

Header "9. Color Meaning System & App-Reserved Hues" "Neutral structure + Cyan actions leaves Yellow/Blue/Magenta & Green/Red prose free for apps"
Write-Host ("  $ESC[1mTitle / Section:$ESC[0m   $ESC[1;36mCommand$ESC[0m   $ESC[36m--flag$ESC[0m   <arg>   Prose   $ESC[2mSecondary$ESC[0m   $ESC[4;36mhttps://link$ESC[0m   $ESC[32m✓$ESC[0m $ESC[31m✗$ESC[0m")
Write-Host ("  Free for apps:  $ESC[32mGreen$ESC[0m (prose/ok)  $ESC[33mYellow$ESC[0m (warn)  $ESC[31mRed$ESC[0m (prose/err)  $ESC[34mBlue$ESC[0m (info)  $ESC[35mMagenta$ESC[0m (highlight)")
Write-Host ""
Remove-Item Env:PROHELP_SIMULATE_HELP_APP -ErrorAction SilentlyContinue
Remove-Item Env:PROHELP_FORCE_TTY -ErrorAction SilentlyContinue
