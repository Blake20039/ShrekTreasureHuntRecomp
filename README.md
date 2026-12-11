# Shrek Treasure Hunt — Recompiled

A native PC build of *Shrek Treasure Hunt* (PlayStation, USA, 2002,
SLUS-01463; The Code Monkeys / TDK Mediactive). The game's MIPS executables
are statically recompiled to C by
[psxrecomp](https://github.com/RetroPortingToolKit/psxrecomp) and linked
against a runtime that stands in for the console hardware. It is an ordinary
Windows program, not an emulator.

**This repository contains no game data.** No disc images, no extracted
executables, no BIOS, no recompiled code. You build everything from your own
copy of the game.

## Status

| Area | State |
| --- | --- |
| Boot, TDK / DreamWorks / Code Monkeys movies, title, main menu | works |
| New Game, loading screen, first area (swamp) | works |
| Minigame executables (`ARMOUR`, `BRIDGE`, `CANDY`, `CHAINS`, `FISHING`, `GBREAD`, `MICE`, `PUMPKIN`, `RAT`, `SWAMP`, `TUG`, `STUB`) | compiled ahead of time from your disc |
| Sound (XA music, movie audio, effects) | plays |
| All 10 minigames (`FISHING`, `BRIDGE`, `MICE`, `CANDY`, `TUG`, `RAT`, `GBREAD`, `PUMPKIN`, `CHAINS`, `ARMOUR`) | load and play; finishing one returns to the swamp |
| Finale / full playthrough | not yet tested |
| Memory card saves | save from the pause menu and load from the main menu both work |
| Long unattended soak | 100,000 frames (~28 min of play) in the first area: no crash, hang or unknown code; sound throughout |
| Fullscreen | Alt+Enter / Ctrl+F (see Controls) |
| Platforms | Windows 10/11 x64 only so far |

The disc holds the front end (`SLUS_014.63`) plus one executable per
minigame, all loaded at the same address; the game swaps between them with
the BIOS `LoadExec`, through a small loader (`STUB.EXE`). All 13 are extracted
from your disc, verified, and compiled to native code when you build. Movies,
XA music and level data stream from the disc image at run time.

## Requirements (Windows 10/11 x64)

- Your own dump of *Shrek Treasure Hunt (USA)* as `.cue` + `.bin`.
  SHA-1 of the data track: `9f5bd4f7353bdbbe645b76e104f7a1a8daaf1898`.
- Git for Windows: `winget install Git.Git`
- The RetroPorting toolchain (clang, CMake, Ninja, Python, SDL3): download
  `cmake-clang-v1-windows-x64.zip` from
  [RetroPorting-Toolchains releases](https://github.com/RetroPortingToolKit/RetroPorting-Toolchains/releases)
  and unzip it to `%USERPROFILE%\retcomm-toolchain` (or set
  `PSXRECOMP_TOOLCHAIN_DIR`).
- About 5 GB of free disk and 16 GB+ RAM (the minigame executables make a
  large build: roughly 650 MB of generated C).

No BIOS dump is needed: the build uses the bundled open-source OpenBIOS.

## Build

```powershell
git clone --recurse-submodules <this repository>
cd ShrekTreasureHuntRecomp
powershell -ExecutionPolicy Bypass -File scripts\install-hooks.ps1
powershell -ExecutionPolicy Bypass -File scripts\setup.ps1 "D:\Games\Shrek Treasure Hunt (USA).cue"
```

`setup.ps1` builds the recompiler, checks your disc against the known
release, extracts every executable into `disc\` and checks each SHA-1,
recompiles them into `generated\` (the front end plus the AOT profile in
`aot\overlays.json` for the minigame executables), builds the game into
`build-release\`, and records where your disc is so the game can stream from
it. All of those folders are gitignored.

| Variable | Effect |
| --- | --- |
| `JOBS` | build parallelism, also used for the minigame compiles. Default: one job per 4 GB of RAM. Too many jobs runs out of memory, and the compiler then dies without a message. |
| `SHREK_SKIP_VERIFY=1` | skip the SHA-1 checks (other revisions; untested) |
| `PSXRECOMP_FRAMEWORK` | build against another psxrecomp checkout |
| `PSXRECOMP_TOOLCHAIN_DIR` | toolchain location |
| `BUILD_DIR` | build folder (default `build-release`) |

## Play

```powershell
.\ShrekTreasureHunt.ps1
```

The launcher window opens first (settings, controls, BIOS/disc check). Press
Play. Pass `--no-launcher` to go straight into the game.

| Variable | Effect |
| --- | --- |
| `SHREK_DISC` | disc image (default: the one `setup.ps1` recorded) |
| `SHREK_MEMCARD_DIR` | memory card folder (default `%APPDATA%\shrek-treasure-hunt-recomp`) |

## Controls

Keyboard (rebind in the launcher's Controls page or `build-release\keybinds.ini`):

| PlayStation | Key |
| --- | --- |
| D-pad | Arrow keys |
| Cross / Circle / Square / Triangle | X / S / Z / A |
| L1 / R1 / L2 / R2 | Q / W / E / R |
| Start / Select | Enter / Right Shift |

Gamepads are picked up through SDL's game-controller database (Xbox,
DualShock/DualSense, Switch Pro and others) and map by position.

Host hotkeys (runtime defaults, rebindable in the launcher's Hotkeys page):

| Key | Effect |
| --- | --- |
| Alt+Enter / Ctrl+F | toggle fullscreen |
| Ctrl+L / F10 | open the launcher (settings, quit) |
| Esc | back / close the launcher |
| F5 / Shift+F5 | quick save / quick load state |
| F7 | save-state menu |
| Tab (hold) / F9 | fast forward / toggle fast forward |
| Keypad + / - | volume |

## Saves

Memory cards are standard 128 KB raw images (`.mcd`), readable by emulators,
stored in `%APPDATA%\shrek-treasure-hunt-recomp` unless `SHREK_MEMCARD_DIR`
says otherwise. They are created on first use.

## Options

Runtime command-line options (pass through `ShrekTreasureHunt.ps1`):

| Option | Effect |
| --- | --- |
| `--no-launcher` | skip the launcher |
| `--disc <cue>` | disc image |
| `--memcard-dir <dir>` | memory card folder |
| `--renderer software\|opengl\|vulkan` | renderer |
| `--capture-out <dir> --capture-every N --exit-at-frame N` | unattended run in a hidden window: write frames as PNG and exit |
| `--capture-wav <file>` | record the audio output |
| `--input-script <file>` | scripted input: lines of `<frame> BUTTON+BUTTON`, `-` releases |

`scripts\playthrough.ps1 -Out work\run1 -Frames 6000 [-InputScript <file>] [-Wav] [-DebugServer]`
wraps the capture options for debugging runs. `-DebugServer` opens the
runtime's TCP debug server on port 4395. The framework's environment
variables for tracing are listed in `psxrecomp\docs`.

Volume (including mute), internal resolution, filtering, fullscreen and
similar settings live in the launcher and persist in `settings.toml` beside
the executable. The run report `psx_last_run_report.json` (written beside the
executable on exit) records frame counts, interpreter use and CD reads.

## Linux and Steam Deck

Not set up yet: the build scripts are PowerShell and have only been run on
Windows. The plan for the Deck is the usual one for psxrecomp ports: build
inside a distrobox container on SteamOS, and add a non-Steam shortcut to
`distrobox enter <box> -- <launcher>` for Game Mode.

## Contributing

- Never commit game data. The pre-commit hook (`scripts\install-hooks.ps1`)
  refuses disc images, executables, saves, dumps, game files (`.XA`, `.STR`,
  `.RAW`, ...), anything under `generated\`/`disc\`/`build*\`/`work\`, and
  any file over 2 MB.
- Never edit `generated\`. Fix the seed list (`seeds\ghidra_funcs.txt`),
  `game.toml`, `aot\overlays.json`, or the framework, then regenerate.
- Framework fixes go to the psxrecomp submodule on branch
  `feature/shrek-treasure-hunt-support`; commit and push them there first,
  then commit the new submodule pointer here.

## Legal

Not affiliated with or endorsed by DreamWorks, TDK Mediactive, The Code
Monkeys or Sony Interactive Entertainment. You must supply your own legally
obtained copy of the game. psxrecomp is licensed under PolyForm Noncommercial
1.0.0 (see `psxrecomp\LICENSE` and `psxrecomp\PERMISSIONS.md`); this project is
noncommercial.
