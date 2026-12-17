**Windows 10/11 x64 build kit.** It contains no game code or data: it builds Shrek Treasure Hunt from your own disc image.

1. Download `ShrekTreasureHunt-@VERSION@-Windows-x64-kit.zip` and unzip it to a short path (for example `C:\Games\ShrekTreasureHunt`).
2. Double-click **Build Shrek Treasure Hunt.bat** and choose your Shrek Treasure Hunt (USA, SLUS-01463) `.cue` or `.chd`. The first build downloads the build tools (about 200 MB) and takes a few minutes.
3. Start the game with the **Shrek Treasure Hunt** shortcut (kit folder, or desktop if you said yes). It opens `ShrekTreasureHunt\ShrekTreasureHunt.exe`: a tidy folder with just the game and your settings. Memory cards go to `%APPDATA%\shrek-treasure-hunt-recomp`.

Git and other installs are not needed. Updating: see `START_HERE.txt` to keep your settings.

**New in 0.1.2**

- The build works in folders with accented or non-English letters (for example `C:\Users\José`).

**New in 0.1.1**

- `.chd` disc images work as well as `.cue` + `.bin`.
- The build no longer needs Git or bash on your PC.
- RecompLauncher: Play goes straight into the game, full screen in Big Picture mode, with display and sound settings on the game's page. Settings, controls and mod choices are backed up with your saves.
- Updating in place always rebuilds from the new files.
