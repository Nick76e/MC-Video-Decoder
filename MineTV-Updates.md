# Updating a MineTV wall

Use one controller and two rendering computers on the same dedicated wired modem network. All three need HTTPS access to `raw.githubusercontent.com`. Keep the computers loaded until the update finishes.

## First install from an older player

1. Stop MineTV on all three computers. At each shell, run `cd /` and drag [update.lua](https://raw.githubusercontent.com/Nick76e/MC-Video-Decoder/main/update.lua) into the computer. Leave the old player in place.
2. Run `update receive` on each of the **two renderers**. They wait for up to three minutes.
3. Run `update` on the **controller**. Wait for all three to report success.
4. Run `tv` on the controller. Once Home appears, run `tv` on both renderers and choose six screens.

You can also install the same helper at each computer's root prompt with this command.

```sh
wget https://raw.githubusercontent.com/Nick76e/MC-Video-Decoder/main/update.lua update.lua
```

## Later updates

With MineTV 1.3F or newer running on all three computers, stop playback and return to the controller's Home screen. Tap **Update** at the lower right, then **Update all 3**. When a copy changes, the players relaunch automatically, controller first. If all three already match, they keep running.

The controller downloads the full player once and sends it to the renderers in 8 KiB pieces on wired channel 47161. Each computer independently fetches the small `tv.version` file from this repository on `main`. Each checks the build, size, SHA-256, and Lua compilation before installation. The controller waits for both renderers to confirm verification. The network never supplies an installation path or a download URL.

The update installs the repository's catalog player at `/tv.lua`. This replaces any custom player edits or single-movie preset. It leaves layouts, speaker settings, and movies alone. Keep about 170 KiB of free space on each computer for this release.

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
