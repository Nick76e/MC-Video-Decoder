# Updating a MineTV wall

Use one controller and two rendering computers on the same dedicated wired modem network. All three need HTTPS access to `raw.githubusercontent.com`. Keep the computers loaded until the update finishes.

## Automatic audio sync in 1.3I

From 1.3F through 1.3H, return to **Home > Update > Update all 3** and wait for both renderers to reconnect. Play an existing movie to try it. The update keeps your layouts, speaker settings and pairings. No new export is needed.

Every 10 seconds of playback, the computer playing the audio compares each speaker's estimated timing with the movie clock. It accounts for queued audio and leaves small timing variations alone. When the estimated extra drift reaches 60 ms, the player adjusts upcoming audio by up to 8 ms per quarter-second block. It blends the samples without stopping the speaker, opening the mixer or changing the video clock. A 100 ms delay typically takes about 3.5 seconds to clear after the check.

This works on one, two and six screens with PCM8 and older DFPWM clips. Pausing, seeking, muting or rebuffering resets the timing estimate. The player cannot measure the sound at a listener's PC. A server freeze that empties the buffer can still cause a gap.

## First install from an older player

1. Stop MineTV on all three computers. At each shell, run `cd /` and drag [update.lua](https://raw.githubusercontent.com/Nick76e/MC-Video-Decoder/main/update.lua) into the computer. Leave the old player in place.
2. Run `update receive` on each of the **two renderers**. They wait for up to three minutes.
3. Run `update` on the **controller**. Wait for all three to report success.
4. Run `tv` on the controller. Once Home appears, run `tv` on both renderers. Follow the one-time pairing steps below before choosing six screens.

You can also install the same helper at each computer's root prompt with this command.

```sh
wget https://raw.githubusercontent.com/Nick76e/MC-Video-Decoder/main/update.lua update.lua
```

## Launch all three from the main computer

After the update, wait for Home and both **Renderer ready** messages. Skip pairing if your renderers are already paired.

1. If the renderers are unpaired, press **P** once on each renderer while the controller is at Home. Each should show **Auto-start paired with #** and the main computer ID. A renderer at the shell can instead run `tv pair` while the controller is at Home.
2. Enable peripheral sharing on each renderer's wired modem. Right-click the modem if needed to attach the computer to the network. Use a dedicated cable you trust. Other computers on this cable can control the power of shared computers.
3. Tap **Exit** on Home. Both renderers should turn off. Run `tv` on the main computer alone. With the wall loaded, the controller powers on its two remembered renderers. Each runs its local player and joins the wall.

Pairing adds `/startup/minetv.lua` on the renderers and remembers up to two IDs in `/.minetv-wake` on the controller. The startup file runs the installed player locally. Paired renderers wait for their controller at boot and never take over Home.

## Automatic shutdown in 1.3H

- **Exit on Home** ends the session. Both active renderers release their displays and power off. The main computer stays on.
- **A crash or lost connection** triggers shutdown after about four seconds without a heartbeat from the current controller. Detaching the renderer's local modem ends the session immediately. A fast restart of the same controller can reconnect before the timeout expires.
- **Back, pause and the movie list** keep the renderers online while the controller is running. A successful update that changes a player relaunches the wall.
- **Q on an idle renderer** leaves MineTV at its shell for maintenance. Run `tv` on that computer to rejoin. The controller never forces a reboot of an already running computer.

Manual renderers also power off on controller loss. Automatic power-on requires saved pairing, visible shared wired modems and loaded computers. Otherwise turn on the renderer yourself. If it is unpaired, run `tv pair` with Home open on the controller. If your own startup program runs first, it must finish for MineTV to start. Check `shell.allow_startup` if startup never runs.

To remove pairing, stop playback, return to Home and press **Q** on each idle renderer. Run `tv unpair` on each one. Then exit the controller and run `tv unpair` there to forget both power-on IDs. Do this before restoring a version older than 1.3G or changing controllers. If more than one controller is active, use `tv pair ID` with the number printed on the main computer.

## Later updates

With MineTV 1.3F or newer running on all three computers, stop playback and return to the controller's Home screen. Tap **Update** at the lower right, then **Update all 3**. When a copy changes, the players relaunch automatically, controller first. If all three already match, they keep running.

The controller downloads the full player once and sends it to the renderers in 8 KiB pieces on wired channel 47161. Each computer independently fetches the small `tv.version` file from this repository on `main`. Each checks the build, size, SHA-256, and Lua compilation before installation. The controller waits for both renderers to confirm verification. The network never supplies an installation path or a download URL.

The update installs the repository's catalog player at `/tv.lua`. This replaces any custom player edits or single-movie preset. It leaves layouts, speaker settings, and movies alone. Keep about 180 KiB of free space on each computer for this release.

## Recovery

- If a copy or release check fails, wait a few minutes for GitHub's caches to refresh and try again. Check the wired connections and free space.
- On each changed computer, the previous player becomes `/tv.bak`. Stop MineTV and run `update restore` there to recover a backup that compiles. Keep all three players on the same version.
- If power or a cable is lost during installation, check all three computers. With all updaters stopped, move any leftover `/.minetv-update.part` aside. Run `update solo` on a computer to reinstall just that copy over HTTPS. Start the controller first.
- Keep the helper for recovery. Updating the player does not replace the helper.

## Publishing a new player

Increase the version on line one and the numeric build on line two of the catalog player. From the repository root, use Git Bash to generate the matching release file from the exact staged bytes.

```bash
git add -- tv.lua
version=$(git show :tv.lua | awk 'NR==1 {print $3}')
build=$(git show :tv.lua | awk 'NR==2 {print $4}')
size=$(git cat-file -s :tv.lua)
hash=$(git show :tv.lua | sha256sum | cut -d' ' -f1)
printf 'MTVU1 %s %s %s %s\n' "$build" "$version" "$size" "$hash" > tv.version
git add -- tv.version
```

Commit and push both files together to `main`. Movie uploads need no player changes.
