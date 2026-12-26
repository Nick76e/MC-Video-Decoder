# MineTV clips

Use MineTV Studio 0.7 to set a public title and optional subtitle, then export and unzip the movie. For a two-panel wall, choose **288 × 120 Cinema**. Other presets play on one monitor.

1. [Upload the extracted movie folder](https://github.com/Nick76e/MC-Video-Decoder/upload/main/Clips) to this directory on `main`. Keep its name and all files together. A correct path looks like `Clips/movie-2e90fe16/metadata.json`. Keep the ZIP, `tv.lua` and `Start here.txt` on your computer.
2. Check [Update MineTV catalog](https://github.com/Nick76e/MC-Video-Decoder/actions/workflows/catalog.yml). The workflow scans immediate subfolders, checks each `metadata.json` against `index.txt` and the numbered `.mtv` files, and builds [the menu](catalog.txt). Check the run warnings if a clip is missing. An incomplete upload stays off the menu until the remaining files arrive.
3. Install the 0.7 player once. Run `tv` on one screen or `tv wall` and touch left then right for two screens. While the library is open, it checks every five seconds. Press **R** to refresh or **A** to toggle automatic checks. GitHub caching can delay changes.

The simplest option is to keep the folder name from Studio. After validating a complete upload, the workflow changes spaces in the folder name to hyphens so the v0.7 player can open it. For example, `Valheim Demo` becomes `Valheim-Demo`. If that path already exists, the workflow leaves both folders alone and reports a warning.

To change the title on the monitor, edit `title` or `subtitle` in its `metadata.json`. Each can have up to 48 printable ASCII characters excluding the vertical bar. Keep the technical fields as exported. Delete the clip folder to remove its entry on the next catalog build.

This repository is public. Only upload media you can share. The two original demo folders and catalog at the repository root serve older players.
