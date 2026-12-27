"""Build Clips/catalog.txt from complete, metadata-registered MTV6 clips."""
import argparse
import json
from pathlib import Path
import re
import subprocess

# Same sixteen inks as the player's library view.
INKS = [bytes.fromhex(s) for s in (
    "eff4fc ffa56c f67680 79a8ff ffda77 98d775 c793e9 47546b "
    "9baabe 5bd9c1 268988 26334a 895640 356144 1a2130 0c111b"
).split()]


# CC text dimensions map uniquely to the number of monitors and quality.
PROFILES = {
    (64, 24): (1, "low"), (80, 30): (1, "mid"), (160, 60): (1, "high"),
    (72, 20): (2, "low"), (144, 40): (2, "mid"), (288, 80): (2, "high"),
}


def regular(p):
    return not p.is_symlink() and p.is_file()


def cover(frame, w, h):
    # Reduce one sixel frame to a 16 by 6 character poster.
    colors = [frame[i:i+3] for i in range(0, 48, 3)]
    def average(x, y):
        sums = [0, 0, 0]
        n = 0
        for v in range(y*3*h//18, (y+1)*3*h//18):
            row = 48 + v//3*2*w
            for u in range(x*2*w//32, (x+1)*2*w//32):
                j = row + u//2
                bits = frame[j] & 31
                pair = frame[j+w]
                ink = pair >> 4 if bits & (1 << (v%3*2+u%2)) else pair & 15
                for c in range(3):
                    sums[c] += colors[ink][c]
                n += 1
        return [s // n for s in sums]

    poster = bytearray()
    for row in range(6):
        for col in range(16):
            rgb = [average(2*col+i%2, 3*row+i//2) for i in range(6)]
            d = [[sum((a-b)**2 for a, b in zip(p, c)) for c in INKS] for p in rgb]
            # A CC character can show two colors, with the last dot in the background ink.
            lo = min(range(16), key=lambda j: d[5][j])
            hi = min(range(16), key=lambda j: sum(min(cost[lo],cost[j]) for cost in d))
            mask = sum(1 << i for i in range(5) if d[i][hi] < d[i][lo])
            poster.extend((128+mask, 16*hi+lo))
    return poster.hex()


def small_text(path, limit):
    if not regular(path) or path.stat().st_size > limit:
        raise ValueError(f"Missing or oversized {path.name}")
    return path.read_bytes().decode("utf-8")


def label(meta, field, required=False):
    value = meta.get(field, "")
    if not isinstance(value, str) or not re.fullmatch(r"[ -~]{0,48}", value) or "|" in value:
        raise ValueError(f"Invalid {field}. Use up to 48 printable ASCII characters without a pipe")
    if required and not value.strip():
        raise ValueError("Missing title")
    return value.strip()


def item(folder, playback_key):
    meta = json.loads(small_text(folder / "metadata.json", 4096))
    if not isinstance(meta, dict) or type(meta.get("schema")) is not int or meta["schema"] != 1:
        raise ValueError("Expected metadata schema 1")
    title = label(meta, "title", True)
    subtitle = label(meta, "subtitle")

    # Mirror the Lua manifest parser. A partial upload must not appear playable.
    index = small_text(folder / "index.txt", 128).replace("\r\n", "\n")
    parsed = re.fullmatch(r"MTV6\n([0-9a-f]{8}) (\d+) (\d+) (\d+) (\d+) (\d+) ([01])\n", index, re.ASCII)
    if not parsed:
        raise ValueError("Invalid MTV6 index")
    ident = parsed[1]
    w, h, fps, total, per, audio = map(int, parsed.groups()[1:])
    if (w, h) not in PROFILES or fps not in (5, 10, 15, 20):
        raise ValueError("Unsupported frame size or rate")
    if per not in (fps, fps*2, fps*4, fps*8, fps*12) or not 1 <= total <= 99999*per:
        raise ValueError("Invalid frame count or chunk interval")
    chunks = (total + per - 1) // per
    expected = dict(id=ident, width=2*w, height=3*h, fps=fps, frames=total,
                    audio=bool(audio), chunks=chunks)
    # Studio 0.7 exports omitted these two fields. Read them as before.
    if "screens" in meta or "quality" in meta:
        expected["screens"], expected["quality"] = PROFILES[w, h]
    for key, value in expected.items():
        if type(meta.get(key)) is not type(value) or meta[key] != value:
            raise ValueError(f"Metadata disagrees with index.txt for {key}")
    duration = meta.get("duration_seconds")
    if type(duration) not in (int, float) or not abs(duration - total/fps) <= 0.001:
        raise ValueError("Incorrect duration_seconds")

    stride = 48 + 2*w*h
    for i in range(1, chunks + 1):
        packet = folder / f"{i:05d}.mtv"
        count = min(per, total - (i-1)*per)
        size = 16 + count * (stride + audio*6000//fps)
        if size > 1800000 or not regular(packet) or packet.stat().st_size != size:
            raise ValueError(f"Missing or wrong size for {packet.name}")
        with packet.open("rb") as stream:
            if stream.read(16) != ("MTV6"+ident).encode("ascii") + i.to_bytes(4, "big"):
                raise ValueError(f"Wrong movie or sequence number in {packet.name}")
            if i == 1:
                stream.seek(16 + stride*min(count-1, fps))
                preview = cover(stream.read(stride), w, h)
    return "|".join(map(str, (playback_key, title, w, h, fps, total, audio, preview, subtitle)))


def build(normalize_spaces=False):
    root = Path("Clips")
    if root.is_symlink():
        raise ValueError("Invalid Clips directory")
    root.mkdir(exist_ok=True)
    items = []
    for folder in sorted(root.iterdir()):
        if folder.is_symlink() or not folder.is_dir():
            continue
        # The v0.7 Lua reader accepts plain path components. Keep the title from metadata.
        key = re.sub(" +", "-", folder.name) if normalize_spaces else folder.name
        if not re.fullmatch("[a-zA-Z0-9_-][a-zA-Z0-9_.-]{0,63}", key):
            print("::warning::Unsupported clip folder name. Use letters, digits, hyphens, underscores or dots.")
            continue
        if not regular(folder / "metadata.json"):
            print(f"::warning::Skipped {folder.name} because metadata.json is missing.")
            continue
        try:
            line = item(folder, key)
        except (OSError, ValueError, OverflowError, RecursionError) as error:
            print(f"::warning::Skipped {folder.name}. {error}")
            continue
        if key != folder.name:
            # Do not move incomplete uploads, merge folders, or replace another clip.
            target = root / key
            if target.exists() or target.is_symlink():
                print(f"::warning::Skipped {folder.name}. {key} already exists. Give the new folder a unique name.")
                continue
            subprocess.run(["git", "mv", "--", str(folder), str(target)], check=True)
            print(f"::notice::Renamed {folder.name} to {key} for MineTV playback.")
        items.append(line)
    if len(items) > 200:
        raise ValueError("The MineTV menu supports up to 200 titles.")
    target = root / "catalog.txt"
    if target.is_symlink():
        raise ValueError("Invalid catalog target")
    items.sort(key=lambda s: (s.split("|")[1].lower(), s.split("|")[-1].lower(), s))
    target.write_text("MTC1\n"+"".join(s+"\n" for s in items), encoding="ascii")
    print(f"Indexed {len(items)} complete movie folders.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--normalize-spaces", action="store_true",
                        help="Stage Git renames for complete clips whose folder names contain spaces")
    build(parser.parse_args().normalize_spaces)
