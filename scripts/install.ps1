# Player-facing build for the release kit ("Build Shrek Treasure Hunt.bat").
#
# The kit holds no game code. This script gets the RetroPorting toolchain
# (once), asks for YOUR Shrek Treasure Hunt disc image, then runs scripts\setup.ps1,
# which recompiles the game from that disc and builds it on this PC.
#
#   powershell -ExecutionPolicy Bypass -File scripts\install.ps1 [-Cue "C:\path\Shrek Treasure Hunt (USA).cue"]   (or a .chd)
#     -NoPause   do not wait for Enter at the end (unattended runs)
#     -Prepare   RecompLauncher's setup step (recomplauncher.json): no window,
#                no questions, "progress <0-1> <text>" lines, no shortcuts.
#                Exits at once with "progress 1 Already built" when this kit
#                was already built from the same disc image.
#
# Exit codes: 0 built, 1 failed, 3 the disc image is not the one this needs.
#
# Environment:
#   PSXRECOMP_TOOLCHAIN_DIR  use this toolchain instead of finding or downloading one
#   JOBS                     build parallelism (setup.ps1 picks one per 4 GB of RAM)
[CmdletBinding()]
param([string]$Cue, [switch]$NoPause, [switch]$Prepare)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"   # Invoke-WebRequest is very slow with the progress bar
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root
if ($Prepare) { $NoPause = $true }
$Play = Join-Path $Root "ShrekTreasureHunt"
# Written last by a finished build, removed before a build starts, so a build
# that was cut short never looks finished.
$Stamp = Join-Path $Play "build-stamp.txt"

# Pinned toolchain: RetroPorting cmake-clang-v1, the version this release was
# built and tested with.
$TcVersion = "1.0.14"
$TcUrl = "https://github.com/RetroPortingToolKit/RetroPorting-Toolchains/releases/download/v$TcVersion/cmake-clang-v1-windows-x64.zip"
$TcSha256 = "28da9742385e7ff875b3d9311e8ed89dbdc84f27b6ecba2bc0d0acc11f6d2b4d"
$TcSize = 209497009

function Step([string]$m, [double]$at = -1) {
    if ($Prepare -and $at -ge 0) { [Console]::Out.WriteLine(("progress {0} {1}" -f $at.ToString([Globalization.CultureInfo]::InvariantCulture), $m)) }
    Write-Host "== $m ==" -ForegroundColor Cyan
}
function Fail([string]$m, [int]$code = 1) {
    Write-Host "install: $m" -ForegroundColor Red
    if (-not $NoPause) { Read-Host "Press Enter to close" | Out-Null }
    exit $code
}

Write-Host ""
Write-Host "Shrek Treasure Hunt Recompiled - build from your own disc" -ForegroundColor Yellow
Write-Host "This kit contains no game code or data. It needs your own Shrek Treasure Hunt (USA)"
Write-Host "disc image (.cue + .bin, or .chd) and builds the game on this PC (a few minutes)."
Write-Host ""

# --- file dates -----------------------------------------------------------
# A zip made in another time zone can unpack with dates in the future; CMake
# and Ninja then re-run configure forever ("Re-running CMake..."). Bring any
# such file back to now. Skips the downloaded toolchain and the build output.
Step "Checking the kit" 0.01
$now = Get-Date
$future = @(Get-ChildItem -LiteralPath $Root -Recurse -File -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -gt $now -and $_.FullName.Substring($Root.Length) -notmatch '^\\(toolchain|build-release|build-recompiler|ShrekTreasureHunt)\\' })
foreach ($f in $future) { try { $f.LastWriteTime = $now } catch { } }
Write-Host "  $($future.Count) file(s) had future dates"

# --- disc (asked for first, so a finished build needs no download) -------
Step "Disc" 0.02
if (-not $Cue) {
    if ($Prepare) { Fail "no disc image given (-Cue)" }
    $remembered = Join-Path $Root "disc.cfg"
    Add-Type -AssemblyName System.Windows.Forms
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Title = "Choose your Shrek Treasure Hunt (USA) disc image (.cue or .chd)"
    $dlg.Filter = "Disc image (*.cue;*.chd)|*.cue;*.chd"
    if (Test-Path $remembered) {
        $prev = (Get-Content $remembered -TotalCount 1).Trim()
        if ($prev -and (Test-Path -LiteralPath $prev)) { $dlg.InitialDirectory = Split-Path -Parent $prev; $dlg.FileName = Split-Path -Leaf $prev }
    }
    if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { Fail "no disc image chosen" }
    $Cue = $dlg.FileName
}
if (-not (Test-Path -LiteralPath $Cue -PathType Leaf)) {
    if ($Prepare) { [Console]::Out.WriteLine("wrong-input game That file is not there any more. Choose your .cue or .chd again.") }
    Fail "disc image not found: $Cue" 3
}
$Cue = (Resolve-Path -LiteralPath $Cue).Path
Write-Host "  $Cue"

# What this build is: the kit's "build-id" (kit-version.txt: a hash of the files
# the build reads, so a release that changes only documentation does not build
# again) and the disc image it was made from. Same stamp and the game is there =
# already built.
$kitVersion = Join-Path $Root "kit-version.txt"
$buildId = $null
$want = $null
if (Test-Path $kitVersion) {
    $m = Select-String -LiteralPath $kitVersion -Pattern '^build-id (\S+)' | Select-Object -First 1
    if ($m) {
        $buildId = $m.Matches[0].Groups[1].Value
        $want = "build-id $buildId`ndisc $Cue"
    }
}
if ($want -and (Test-Path $Stamp) -and (Test-Path (Join-Path $Play "ShrekTreasureHunt.exe")) -and
    (((Get-Content -LiteralPath $Stamp) -join "`n") -eq $want)) {
    if ($Prepare) { [Console]::Out.WriteLine("progress 1 Already built") }
    Write-Host "Shrek Treasure Hunt is already built from this disc image with this kit." -ForegroundColor Green
    exit 0
}
if (Test-Path $Stamp) { Remove-Item -LiteralPath $Stamp -Force }

# Build folders made by another release start over: every file in the kit zip
# has the same old date, so Ninja cannot tell that an updated source changed.
# The marker is written before the build, so a build that was cut short goes on
# where it stopped. Kits only: a git checkout has no kit-version.txt.
if ($buildId) {
    $marker = Join-Path $Root "build-id.txt"
    $had = if (Test-Path $marker) { (Get-Content -LiteralPath $marker -TotalCount 1) } else { "" }
    if ($had -ne $buildId) {
        foreach ($d in "build-recompiler", "build-release", "generated", ".cache\aot-static") {
            $p = Join-Path $Root $d
            if (Test-Path $p) { Write-Host "  removing the last release's $d"; Remove-Item -LiteralPath $p -Recurse -Force }
        }
        [IO.File]::WriteAllText($marker, $buildId)
    }
}

# --- toolchain ------------------------------------------------------------
Step "Build tools" 0.05
function Test-Toolchain([string]$d) { $d -and (Test-Path "$d\bin\cmake.exe") -and (Test-Path "$d\python\python.exe") }
$tc = $null
foreach ($cand in @($env:PSXRECOMP_TOOLCHAIN_DIR, (Join-Path $Root "toolchain"), "$env:USERPROFILE\retcomm-toolchain")) {
    if (Test-Toolchain $cand) { $tc = $cand; break }
}
if ($tc) {
    Write-Host "  using $tc"
} else {
    $tc = Join-Path $Root "toolchain"
    $zip = Join-Path $Root "toolchain-download.zip"
    Write-Host "  downloading cmake-clang-v1 $TcVersion ($([math]::Round($TcSize / 1MB)) MB)..."
    Write-Host "  from $TcUrl"
    try {
        # curl.exe ships with Windows 10 1803+ and shows progress; fall back to Invoke-WebRequest.
        if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
            & curl.exe -L --fail --retry 3 -o $zip $TcUrl
            if ($LASTEXITCODE -ne 0) { throw "curl exited $LASTEXITCODE" }
        } else {
            Invoke-WebRequest -Uri $TcUrl -OutFile $zip -UseBasicParsing
        }
    } catch { Fail "toolchain download failed: $_" }
    Write-Host "  checking SHA-256..."
    $h = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLower()
    if ($h -ne $TcSha256) { Remove-Item $zip -Force; Fail "toolchain download is corrupt (SHA-256 $h). Run again." }
    Write-Host "  unpacking..."
    $tmp = Join-Path $Root "toolchain-unpack"
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    Expand-Archive -LiteralPath $zip -DestinationPath $tmp
    # The zip holds either the toolchain itself or one top-level folder.
    $inner = $tmp
    $kids = @(Get-ChildItem $tmp)
    if ($kids.Count -eq 1 -and $kids[0].PSIsContainer) { $inner = $kids[0].FullName }
    if (Test-Path $tc) { Remove-Item -Recurse -Force $tc }
    Move-Item $inner $tc
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    Remove-Item $zip -Force
    if (-not (Test-Toolchain $tc)) { Fail "toolchain unpacked to $tc but cmake.exe / python.exe are missing" }
    Write-Host "  installed to $tc"
}
$env:PSXRECOMP_TOOLCHAIN_DIR = $tc

# --- recompile and build ------------------------------------------------
Step "Recompiling and building the game from your disc" 0.15
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "setup.ps1") $Cue
if ($LASTEXITCODE -eq 3) {
    $why = "That disc image isn't Shrek Treasure Hunt (USA, SLUS-01463), or a file it needs is missing."
    if ($Prepare) { [Console]::Out.WriteLine("wrong-input game $why") }
    Fail $why 3
}
if ($LASTEXITCODE -ne 0) { Fail "the build stopped (see the messages above)" }

# --- tidy play folder -----------------------------------------------------
# Only what the game needs, away from build-release's clutter. Rerunning keeps
# the player's settings there.
Step "Copying the game into its folder" 0.95
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "make_play_folder.ps1") -Dest $Play
if ($LASTEXITCODE -ne 0) { Fail "could not make the ShrekTreasureHunt play folder" }

if ($want) { [IO.File]::WriteAllText($Stamp, $want) }
if ($Prepare) {
    # RecompLauncher starts the game itself (recomplauncher.json "start").
    [Console]::Out.WriteLine("progress 1 Built")
    exit 0
}

# --- shortcuts to the game ------------------------------------------------
# The exe finds its disc (disc.cfg) and game.toml beside itself. The shortcut
# adds where memory cards live: %APPDATA%\shrek-treasure-hunt-recomp (standard
# 128 KB .mcd images that emulators can read), the same as ShrekTreasureHunt.ps1.
Step "Shortcuts"
$exe = Get-ChildItem -Path (Join-Path $Root "ShrekTreasureHunt") -Filter "ShrekTreasureHunt*.exe" -File | Select-Object -First 1
if (-not $exe) { Fail "ShrekTreasureHunt.exe not found in the ShrekTreasureHunt play folder" }
$cards = Join-Path $env:APPDATA "shrek-treasure-hunt-recomp"
New-Item -ItemType Directory -Force $cards | Out-Null
function New-GameShortcut([string]$lnkPath) {
    # Shell.Application, not WScript.Shell: that one fails on letters outside the
    # PC's own code page. It fills in an existing (here empty) .lnk file.
    [IO.File]::WriteAllBytes($lnkPath, [byte[]]@())
    $dir = (New-Object -ComObject Shell.Application).NameSpace([string](Split-Path -Parent $lnkPath))
    $l = $dir.ParseName([string](Split-Path -Leaf $lnkPath)).GetLink
    $l.Path = $exe.FullName
    $l.Arguments = "--memcard-dir `"$cards`""
    $l.WorkingDirectory = $exe.DirectoryName
    $l.SetIconLocation($exe.FullName, 0)
    $l.Description = "Shrek Treasure Hunt Recompiled"
    $l.Save($lnkPath)
    Write-Host "  $lnkPath"
}
New-GameShortcut (Join-Path $Root "Shrek Treasure Hunt.lnk")
if (-not $NoPause) {
    $ans = Read-Host "  Add a Shrek Treasure Hunt shortcut to your desktop too? [Y/n]"
    if ($ans -notmatch '^\s*[nN]') {
        New-GameShortcut (Join-Path ([Environment]::GetFolderPath("Desktop")) "Shrek Treasure Hunt.lnk")
    }
}

Write-Host ""
Write-Host "Shrek Treasure Hunt is built. Start it with the 'Shrek Treasure Hunt' shortcut" -ForegroundColor Green
Write-Host "Your memory cards are in $cards." -ForegroundColor Green
if (-not $NoPause) { Read-Host "Press Enter to close" | Out-Null }
