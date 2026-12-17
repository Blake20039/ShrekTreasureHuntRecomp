# One-command setup: build the recompiler, extract and verify the game's
# executable from YOUR disc image, recompile it, and build the game.
#
#   powershell -ExecutionPolicy Bypass -File scripts\setup.ps1 "C:\path\Shrek Treasure Hunt (USA).cue"
#
# A .chd works too: it is unpacked into disc\ for the build and removed again
# afterwards; the game reads the .chd itself.
#
# Environment:
#   PSXRECOMP_TOOLCHAIN_DIR  RetroPorting cmake-clang toolchain (default %USERPROFILE%\retcomm-toolchain)
#   PSXRECOMP_FRAMEWORK      use another psxrecomp tree instead of the psxrecomp/ submodule
#   JOBS                     build parallelism (default: one job per 4 GB of RAM, capped at cores)
#   SHREK_SKIP_VERIFY=1      skip SHA-1 checks (other disc revisions; untested)
#   BUILD_DIR                build directory (default build-release; gitignored)
[CmdletBinding()]
param([Parameter(Mandatory = $true)][string]$Cue)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root
# CMake writes long build commands to UTF-8 .bat files, and cmd reads those in the
# console's code page: without this the build fails in folders with accented letters.
try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false } catch { }

# Known release: Shrek Treasure Hunt (USA), SLUS-01463. One data track.
# SLUS_014.63 (the front end) boots; it chains with LoadExec to one executable
# per minigame (ARMOUR, BRIDGE, CANDY, CHAINS, FISHING, GBREAD, MICE, PUMPKIN,
# RAT, SWAMP, TUG), all loaded at 0x80010000, through the small loader
# STUB.EXE (0x801C1800). Every one is extracted and verified; SLUS_014.63 is
# recompiled by generate and the others ahead of time from aot/overlays.json.
$KnownTrackSha1 = "9f5bd4f7353bdbbe645b76e104f7a1a8daaf1898"
$KnownExeSha1 = @{
    "ARMOUR.EXE"  = "f748d3663654511d20724b6e8298db647affbf14"
    "BRIDGE.EXE"  = "b6f96e449c392ffdcd6183890c580acbe5277a80"
    "CANDY.EXE"   = "1bc6a4ae02c26752b581bc13c77902638adf8256"
    "CHAINS.EXE"  = "ee24facd845eb6833b803017a2b93f9b6896bc0f"
    "FISHING.EXE" = "f38a7dd4ad5456a0a2321ef6909fe33953498b46"
    "GBREAD.EXE"  = "932401119fd772ffae131824bbd9a9999e711ec0"
    "MICE.EXE"    = "2e5cbca2ad4650c4f83bd02623c516fbac40e320"
    "PUMPKIN.EXE" = "cc2151560bd2e619fb0ccbae00fba9c731f46810"
    "RAT.EXE"     = "b213cff7c978a3a901f23c739de9a43b190e039c"
    "SLUS_014.63" = "029f970a80f7c559e2ea3dd08c07bad06cf19b94"
    "STUB.EXE"    = "b392e86315e04018afcfbefd4c02c78c640096b0"
    "SWAMP.EXE"   = "0207c492b9a02023a86d86dbd16501d2d62f1494"
    "TUG.EXE"     = "64a2b0092c5d68a7660b2bd9e0131088b3b27e06"
}
$CueName = "Shrek Treasure Hunt (USA).cue"

function Step([string]$m) { Write-Host "== $m ==" -ForegroundColor Cyan }
function Fail([string]$m) { Write-Host "setup: $m" -ForegroundColor Red; exit 1 }
# Exit 3: the disc image is missing, damaged or not the known release
# (scripts\install.ps1 asks for another one).
$FromChd = Join-Path $Root "disc\from-chd"   # a .chd, unpacked for the build only
function FailDisc([string]$m) {
    if (Test-Path $FromChd) { Remove-Item -Recurse -Force $FromChd }
    Write-Host "setup: $m" -ForegroundColor Red
    exit 3
}
function Run([string]$exe, [string[]]$argv) {
    & $exe @argv
    if ($LASTEXITCODE -ne 0) { Fail "$exe $($argv -join ' ') exited $LASTEXITCODE" }
}

# --- toolchain ------------------------------------------------------------
$tc = if ($env:PSXRECOMP_TOOLCHAIN_DIR) { $env:PSXRECOMP_TOOLCHAIN_DIR } else { "$env:USERPROFILE\retcomm-toolchain" }
if (-not (Test-Path "$tc\bin\cmake.exe")) {
    Fail "toolchain not found at $tc. Download cmake-clang-v1-windows-x64.zip from https://github.com/RetroPortingToolKit/RetroPorting-Toolchains/releases and unzip it there (or set PSXRECOMP_TOOLCHAIN_DIR)."
}
$env:PSXRECOMP_TOOLCHAIN_DIR = $tc; $env:RETCOMM_TOOLCHAIN_DIR = $tc
$gitBin = @("C:\Program Files\Git\cmd", "C:\Program Files\Git\bin") -join ";"
# Toolchain bin first: a foreign libstdc++ earlier on PATH breaks the tools
# (psxrecomp/docs/WINDOWS_TOOLCHAIN_TRAPS.md).
$env:Path = "$tc\bin;$tc\python;$gitBin;$env:Path"
$env:CC = "$tc\bin\clang.exe"; $env:CXX = "$tc\bin\clang++.exe"
$env:AR = "$tc\bin\llvm-ar.exe"; $env:RANLIB = "$tc\bin\llvm-ranlib.exe"
$env:RETCOMM_PYTHON = "$tc\python\python.exe"
$env:PYTHONHOME = $null; $env:PYTHONPATH = $null; $env:PYTHONNOUSERSITE = "1"
$env:ZLIB_ROOT = "$tc\deps"; $env:SDL3_DIR = "$tc\deps\lib\cmake\SDL3"
$Python = "$tc\python\python.exe"

$jobs = $env:JOBS
if (-not $jobs) {
    $gb = [math]::Floor((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
    $jobs = [math]::Max(1, [math]::Min([math]::Floor($gb / 4), [Environment]::ProcessorCount))
}
$env:CMAKE_BUILD_PARALLEL_LEVEL = "$jobs"
# The AOT overlay stage runs its own compilers; cap it the same way.
$env:PSXRECOMP_AOT_WORKERS = "$jobs"
$BuildDir = if ($env:BUILD_DIR) { $env:BUILD_DIR } else { "build-release" }
$skip = $env:SHREK_SKIP_VERIFY -eq "1"

# --- framework ------------------------------------------------------------
Step "Framework"
if ($env:PSXRECOMP_FRAMEWORK) {
    $Fw = (Resolve-Path $env:PSXRECOMP_FRAMEWORK).Path
    Write-Host "  using PSXRECOMP_FRAMEWORK=$Fw"
} else {
    $Fw = Join-Path $Root "psxrecomp"
    if (-not (Test-Path "$Fw\runtime\runtime.cmake") -or -not (Test-Path "$Root\recomp-ui\src")) {
        if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Fail "git not found (install Git for Windows) and psxrecomp/ or recomp-ui/ is missing" }
        Write-Host "  fetching submodules"
        Run git @("-C", $Root, "submodule", "update", "--init", "--recursive")
    }
}
# The recompiler itself, as the framework's tools/ci/build_emitters.sh builds
# it, but without bash: players may not have Git, the toolchain's busybox bash
# cannot run that script, and Git's bash hands CMake /e/... paths when a folder
# name starts with "~".
$tcFwd = $tc.Replace("\", "/")
Run "$tc\bin\cmake.exe" @("-S", "$Fw\recompiler".Replace("\", "/"), "-B", "build-recompiler", "-G", "Ninja",
    "-DCMAKE_BUILD_TYPE=Release", "-DPSXRECOMP_STATIC_CLI=ON",
    "-DCMAKE_C_COMPILER=$tcFwd/bin/clang.exe", "-DCMAKE_CXX_COMPILER=$tcFwd/bin/clang++.exe")
Run "$tc\bin\cmake.exe" @("--build", "build-recompiler", "--target", "psxrecomp-game", "psxrecomp-bios", "-j$jobs")

# --- disc -----------------------------------------------------------------
Step "Disc"
if (-not (Test-Path -LiteralPath $Cue)) { FailDisc "cue not found: $Cue" }
$CueAbs = (Resolve-Path -LiteralPath $Cue).Path
$DiscDir = Join-Path $Root "disc"
$SourceAbs = $CueAbs      # what the player has and the game will read
if (Test-Path $FromChd) { Remove-Item -Recurse -Force $FromChd }   # left by a build that was cut short
$isChd = [IO.Path]::GetExtension($CueAbs) -eq ".chd"
if ($isChd) {
    Write-Host "  unpacking the CHD..."
    Run "$tc\bin\cmake.exe" @("--build", "build-recompiler", "--target", "chdr", "-j", "$jobs")
    $lib = Get-ChildItem -Path "build-recompiler" -Filter "*chdr.dll" -File | Select-Object -First 1
    if (-not $lib) { Fail "the CHD reader (libchdr) was not built" }
    & $Python -I "$Fw\tools\psx_chd.py" $CueAbs --lib $lib.FullName --no-hash --extract $FromChd --layout single --cue-name $CueName
    if ($LASTEXITCODE -ne 0) { FailDisc "could not read $CueAbs" }
    $CueAbs = Join-Path $FromChd $CueName
}
$trackLine = Select-String -LiteralPath $CueAbs -Pattern 'FILE\s+"(.+)"' | Select-Object -First 1
if (-not $trackLine) { FailDisc "no FILE line in $CueAbs" }
$bin = Join-Path (Split-Path -Parent $CueAbs) $trackLine.Matches[0].Groups[1].Value
if (-not (Test-Path -LiteralPath $bin)) { FailDisc "data track missing: $bin" }
if (-not $skip) {
    Write-Host "  hashing data track (SHA-1)..."
    $h = (Get-FileHash -LiteralPath $bin -Algorithm SHA1).Hash.ToLower()
    if ($h -ne $KnownTrackSha1) { FailDisc "data track SHA-1 $h is not the known USA release ($KnownTrackSha1). Set SHREK_SKIP_VERIFY=1 to try anyway." }
    Write-Host "  data track OK"
}
$seen = 0
$lines = & $Python -I (Join-Path $PSScriptRoot "extract_disc.py") $CueAbs --out $DiscDir
if ($LASTEXITCODE -ne 0) { FailDisc "extract_disc.py failed" }
foreach ($l in $lines) {
    Write-Host "  $l"
    $parts = $l -split ' '
    if ($parts[0] -eq "boot" -or $skip) { continue }
    $want = $KnownExeSha1[$parts[0]]
    if (-not $want) { FailDisc "unexpected executable $($parts[0]); set SHREK_SKIP_VERIFY=1 to continue" }
    if ($parts[1] -ne $want) { FailDisc "$($parts[0]) SHA-1 $($parts[1]) != $want" }
    $seen++
}
if (-not $skip -and $seen -ne $KnownExeSha1.Count) { FailDisc "found $seen of $($KnownExeSha1.Count) known executables on the disc" }

# --- recompile ------------------------------------------------------------
Step "Recompile (generate)"
Run $Python @("$Fw\psxrecomp_cli.py", "generate", "--config", "game.toml", "--project-root", ".", "--disc", $CueAbs)

# --- build ----------------------------------------------------------------
Step "Build ($jobs jobs) -> $BuildDir"
$rebuild = @("$Fw\psxrecomp_cli.py", "rebuild", "--config", "game.toml", "--project-root", ".", "--build-dir", $BuildDir, "--no-pgo")
if ($env:PSXRECOMP_FRAMEWORK) { $rebuild += @("--cmake-extra", "-DPSXRECOMP_ROOT=$Fw") }
Run $Python $rebuild

# --- remember the disc so the game streams data / XA / movies from it -----
$exe = Get-ChildItem -Path $BuildDir -Filter "ShrekTreasureHunt*.exe" -File | Select-Object -First 1
if (-not $exe) { Fail "built executable not found in $BuildDir" }
$cfgText = $SourceAbs + "`n"
[IO.File]::WriteAllText((Join-Path $exe.DirectoryName "disc.cfg"), $cfgText)
[IO.File]::WriteAllText((Join-Path $Root "disc.cfg"), $cfgText)

# game.toml names disc/<Redump name>.cue relative to itself (portable, committed).
# Write it as a small local cue sheet whose FILE lines point at your images.
$srcDir = Split-Path -Parent $CueAbs
$text = (Get-Content -LiteralPath $CueAbs) | ForEach-Object {
    if ($_ -match '^\s*FILE\s+"(.+)"\s+(\S+)\s*$') {
        $p = $Matches[1]
        if (-not [IO.Path]::IsPathRooted($p)) { $p = Join-Path $srcDir $p }
        "FILE `"$p`" $($Matches[2])"
    } else { $_ }
}
foreach ($dir in @($Root, $exe.DirectoryName)) {
    $d = Join-Path $dir "disc"
    if ($isChd) {   # no loose track files to point at: disc.cfg names the .chd
        Remove-Item -LiteralPath (Join-Path $d $CueName) -Force -ErrorAction SilentlyContinue
        continue
    }
    New-Item -ItemType Directory -Force $d | Out-Null
    [IO.File]::WriteAllText((Join-Path $d $CueName), (($text -join "`n") + "`n"))
}

if (Test-Path $FromChd) { Remove-Item -Recurse -Force $FromChd }

$left = Get-Process -Name cc1, cc1plus, clang, "clang++", ninja, cmake -ErrorAction SilentlyContinue
if ($left) { Write-Warning "compiler processes still running: $(($left | ForEach-Object { "$($_.Name)#$($_.Id)" }) -join ', ')" }

Step "Done"
Write-Host "  game: $($exe.FullName)"
Write-Host "  play: .\ShrekTreasureHunt.ps1"
