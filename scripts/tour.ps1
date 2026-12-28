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
$env:COLORTERM = "truecolor"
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

Header "9. Color Meaning System & App-Reserved Hues" "5-tier neutral ladder + low-sat Sage / Teal / Slate-Teal + optional branded output surface"
Write-Host ("  $ESC[38;2;112;174;178m֎$ESC[0m line-1 start marker   $ESC[38;2;112;174;178m◊$ESC[0m $ESC[1;38;2;242;245;248mApp Icon + L1 Title$ESC[0m   $ESC[48;2;10;13;18m output surface bg $ESC[0m  (off with PROHELP_COLOR_MODE=16)")
Write-Host ("  $ESC[1;38;2;242;245;248mL1 Title$ESC[0m  $ESC[1;38;2;214;221;229mL2 Heading:$ESC[0m  $ESC[38;2;207;214;222mL2 Prose$ESC[0m  $ESC[38;2;174;184;197mL3 <arg>$ESC[0m  $ESC[38;2;140;151;167mL4 Description$ESC[0m  $ESC[38;2;109;121;138mL5 Metadata$ESC[0m")
Write-Host ("  Actions:  $ESC[1;38;2;130;191;158mCommand (Sage)$ESC[0m   $ESC[38;2;112;174;178m--flag (Teal)$ESC[0m   $ESC[4;38;2;118;166;189mhttps://link (Slate-Teal)$ESC[0m   $ESC[38;2;126;184;142m✓$ESC[0m $ESC[38;2;196;126;124m✗$ESC[0m")
Write-Host ("  Free for apps:  $ESC[33mYellow/Amber$ESC[0m  $ESC[38;2;217;140;74mOrange$ESC[0m  $ESC[31mRed prose$ESC[0m  $ESC[35mPurple/Magenta$ESC[0m  $ESC[34mVivid Blue$ESC[0m  $ESC[32mVivid Green prose$ESC[0m")
Write-Host ""
Remove-Item Env:PROHELP_SIMULATE_HELP_APP -ErrorAction SilentlyContinue
Remove-Item Env:PROHELP_FORCE_TTY -ErrorAction SilentlyContinue
