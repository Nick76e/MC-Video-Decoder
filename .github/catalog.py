"""Register complete MTV6/MTV7 and six-monitor MTW1/MTW2/MTW3 movies in separate MineTV menus."""
import argparse
import json
from pathlib import Path
import re
import struct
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


def check_wall_packet(stream, prefix, second, count, audio_bytes, size, name, bundled=False):
    # Read the one-second header and frame directory, at most 56 bytes.
    compressed = prefix.startswith(b"MWD")
    head_size = 16 + (2*count if compressed else 0)
    head = stream.read(head_size)
    rans = bundled and head.startswith(b"MWR")
    if rans:
        prefix = b"MWR" + prefix[3:]
    if len(head) != head_size or head[:16] != prefix + second.to_bytes(4, "big"):
        raise ValueError(f"Invalid header or sequence in {name} at second {second}")
    raw_bytes = 48 + 2*164*162
    payload = size - head_size - count * audio_bytes
    if not compressed:
        if payload != count * raw_bytes:
            raise ValueError(f"Wrong size for {name}")
        return
    # A repeat (zero bytes) needs a previous frame in this second.
    lengths = struct.unpack_from(f">{count}H", head, 16)
    if rans:
        # Only palettes, tags and the first frame's codebook precede the shared map stream.
        if lengths[0] != 4146 or any(n not in (0, 50) for n in lengths[1:]):
            raise ValueError(f"Invalid MWR frame directory in {name} at second {second}")
        headers = sum(lengths)
        if payload < headers + 4:
            raise ValueError(f"Missing rANS data in {name} at second {second}")
        stream.seek(headers, 1)
        state = stream.read(4)
        if len(state) != 4 or state[0] > 1 or int.from_bytes(state[1:], "big") < 65536:
            raise ValueError(f"Invalid rANS header in {name} at second {second}")
        return
    if lengths[0] == 0 or any(v and not 50 <= v <= raw_bytes for v in lengths):
        raise ValueError(f"Invalid frame length in {name} at second {second}")
    if payload != sum(lengths):
        raise ValueError(f"Wrong packet size in {name} at second {second}")


def check_bundle(path, prefix, first, seconds, fps, total, audio_bytes):
    name = f"{path.parent.name}/{path.name}"
    if not regular(path):
        raise ValueError(f"Missing or invalid {name}")
    size = path.stat().st_size
    with path.open("rb", buffering=0) as stream:
        head_size = 16 + 4*seconds
        head = stream.read(head_size)
        header = b"MWB" + prefix[3:] + first.to_bytes(4, "big")
        if len(head) != head_size or head[:16] != header:
            raise ValueError(f"Invalid bundle header or sequence in {name}")
        lengths = struct.unpack_from(f">{seconds}I", head, 16)
        if head_size + sum(lengths) != size:
            raise ValueError(f"Wrong bundle size for {name}")
        # Each entry is independently seekable. Skip the video and audio payload.
        offset = head_size
        for second, length in enumerate(lengths, first):
            count = min(fps, total - (second-1)*fps)
            # GitHub Fit allows one 4096-byte codebook per column per second.
            if not 16 + 2*count + 50 + count*audio_bytes <= length <= 4112 + count*(3373 + audio_bytes):
                raise ValueError(f"Invalid Fit packet size in {name} at second {second}")
            stream.seek(offset)
            check_wall_packet(stream, prefix, second, count, audio_bytes, length, name, bundled=True)
            offset += length
    return size


def audio_rate(meta, pcm, audio, total, fps):
    if pcm:
        if not audio:
            raise ValueError("PCM8 requires an audio track")
        check_metadata(meta, dict(audio_codec="PCM8", audio_rate=48000, audio_channels=1,
                                  audio_bytes=total*48000//fps, frames=total, fps=fps))
        return 48000
    if meta.get("audio_codec") == "PCM8":
        raise ValueError("Missing PCM8 marker in index.txt")
    return 6000 if audio else 0


def check_wall(folder, meta, index, pcm=False):
    bundled = index.startswith("MTW3\n")
    parsed = re.fullmatch(r"MTW[123]\n([0-9a-f]{8}) 492 162 (10|15|20) (\d+) (\d+) ([01]) ([01])"
                          r"(?: (5|10|12|20|30))?\n",
                          index, re.ASCII)
    if not parsed or bundled != bool(parsed[7]):
        raise ValueError("Invalid 984x486 MTW1/MTW2/MTW3 index")
    ident = parsed[1]
    fps, total, per, audio, bezel = map(int, parsed.groups()[1:6])
    if per != fps or not 1 <= total <= 99999*per:
        raise ValueError("Wall mode expects one-second chunks and 1 to 99999 chunks")
    chunks = (total + per - 1) // per
    expected = dict(id=ident, width=984, height=486, fps=fps, frames=total,
                    audio=bool(audio), chunks=chunks, screens=6, quality="high", bezel=bool(bezel))
    if bundled:
        interval = int(parsed[7])
        expected.update(codec="MTW3", compression="fit", bundle_seconds=interval,
                        bundles_per_column=(chunks + interval - 1) // interval)
    check_metadata(meta, expected)
    rate = audio_rate(meta, pcm, audio, total, fps)
    # Each computer streams one 164x162-cell column. Only the left carries audio.
    compressed = not index.startswith("MTW1\n")
    magic = "MWD" if compressed else "MWC"
    media_bytes = 0
    for column in (1, 2, 3):
        source = folder / str(column)
        if source.is_symlink() or not source.is_dir():
            raise ValueError(f"Missing or invalid column {column}")
        prefix = f"{magic}{column}{ident}".encode("ascii")
        audio_bytes = rate//fps if column == 1 else 0
        if bundled:
            for number, first in enumerate(range(1, chunks + 1, interval), 1):
                seconds = min(interval, chunks - first + 1)
                media_bytes += check_bundle(source / f"{number:05d}.mtb", prefix, first, seconds,
                                            fps, total, audio_bytes)
            continue
        for i in range(1, chunks + 1):
            count = min(per, total - (i-1)*per)
            parent = source
            if compressed and chunks > 3000:
                parent = source / f"{(i-1)//1000:03d}"
                if (i-1) % 1000 == 0 and (parent.is_symlink() or not parent.is_dir()):
                    raise ValueError(f"Missing or invalid group in column {column}")
            packet = parent / f"{i:05d}.mtv"
            if not regular(packet):
                raise ValueError(f"Missing or invalid {column}/{packet.name}")
            with packet.open("rb", buffering=0) as stream:
                check_wall_packet(stream, prefix, i, count, audio_bytes, packet.stat().st_size,
                                  f"{column}/{packet.name}")
    if bundled and (type(meta.get("media_bytes")) is not int or meta["media_bytes"] != media_bytes):
        raise ValueError("Metadata media_bytes disagrees with the bundled files")
    return fps, total, audio, bezel


def check_metadata(meta, expected):
    for key, value in expected.items():
        if type(meta.get(key)) is not type(value) or meta[key] != value:
            raise ValueError(f"Metadata disagrees with index.txt for {key}")
    duration = meta.get("duration_seconds")
    seconds = expected["frames"] / expected["fps"]
    if type(duration) not in (int, float) or not abs(duration - seconds) <= 0.001:
        raise ValueError("Incorrect duration_seconds")


def item(folder, playback_key):
    meta = json.loads(small_text(folder / "metadata.json", 4096))
    if not isinstance(meta, dict) or type(meta.get("schema")) is not int or meta["schema"] != 1:
        raise ValueError("Expected metadata schema 1")
    title = label(meta, "title", True)
    subtitle = label(meta, "subtitle")

    # Mirror the Lua manifest parser. A partial upload must not appear playable.
    index = small_text(folder / "index.txt", 128).replace("\r\n", "\n")
    pcm = index.endswith(" PCM8\n")
    if pcm:
        index = index[:-6] + "\n"
        if index.startswith("MTV7\n"):
            raise ValueError("MTV7 is reserved for regrouped DFPWM audio")
    if index.startswith(("MTW1\n", "MTW2\n", "MTW3\n")):
        info = check_wall(folder, meta, index, pcm)
        return True, "|".join(map(str, (playback_key, title, *info, subtitle)))
    regrouped = index.startswith("MTV7\n")
    parsed = re.fullmatch(r"MTV[67]\n([0-9a-f]{8}) (\d+) (\d+) (\d+) (\d+) (\d+) ([01])"
                          r"(?: ([1248]))?\n", index, re.ASCII)
    if not parsed or regrouped != bool(parsed[8]):
        raise ValueError("Invalid MTV6/MTV7 index")
    ident = parsed[1]
    w, h, fps, total, per, audio = map(int, parsed.groups()[1:7])
    if (w, h) not in PROFILES or fps not in (5, 10, 15, 20):
        raise ValueError("Unsupported frame size or rate")
    if per not in (fps, fps*2, fps*4, fps*8, fps*12) or not 1 <= total <= 99999*per:
        raise ValueError("Invalid frame count or chunk interval")
    chunks = (total + per - 1) // per
    expected = dict(id=ident, width=2*w, height=3*h, fps=fps, frames=total,
                    audio=bool(audio), chunks=chunks)
    if regrouped:
        # MTV7 preserves the original DFPWM reset points inside larger MTV6 files.
        reset = int(parsed[8])
        if not audio or per <= fps*reset or per % (fps*reset):
            raise ValueError("Invalid audio reset interval for MTV7")
        expected["audio_reset_seconds"] = reset
    # Studio 0.7 exports omitted these two fields. Read them as before.
    if "screens" in meta or "quality" in meta:
        expected["screens"], expected["quality"] = PROFILES[w, h]
    check_metadata(meta, expected)

    rate = audio_rate(meta, pcm, audio, total, fps)
    stride = 48 + 2*w*h
    for i in range(1, chunks + 1):
        packet = folder / f"{i:05d}.mtv"
        count = min(per, total - (i-1)*per)
        size = 16 + count * (stride + rate//fps)
        if size > 1800000 or not regular(packet) or packet.stat().st_size != size:
            raise ValueError(f"Missing or wrong size for {packet.name}")
        with packet.open("rb") as stream:
            if stream.read(16) != ("MTV6"+ident).encode("ascii") + i.to_bytes(4, "big"):
                raise ValueError(f"Wrong movie or sequence number in {packet.name}")
            if i == 1:
                stream.seek(16 + stride*min(count-1, fps))
                preview = cover(stream.read(stride), w, h)
    return False, "|".join(map(str, (playback_key, title, w, h, fps, total, audio, preview, subtitle)))


def write_catalog(target, header, items):
    if len(items) > 200:
        raise ValueError(f"The MineTV menu supports up to 200 titles in {target.name}.")
    if target.is_symlink():
        raise ValueError("Invalid catalog target")
    items.sort(key=lambda s: (s.split("|")[1].lower(), s.split("|")[-1].lower(), s))
    target.write_text(header+"\n"+"".join(s+"\n" for s in items), encoding="ascii")
    print(f"Indexed {len(items)} complete movie folders in {target.name}.")


def build(normalize_spaces=False):
    root = Path("Clips")
    if root.is_symlink():
        raise ValueError("Invalid Clips directory")
    root.mkdir(exist_ok=True)
    items = []
    wall_items = []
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
            is_wall, line = item(folder, key)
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
        (wall_items if is_wall else items).append(line)
    write_catalog(root / "catalog.txt", "MTC1", items)
    write_catalog(root / "catalog6.txt", "MTW1", wall_items)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--normalize-spaces", action="store_true",
                        help="Stage Git renames for complete clips whose folder names contain spaces")
    build(parser.parse_args().normalize_spaces)
