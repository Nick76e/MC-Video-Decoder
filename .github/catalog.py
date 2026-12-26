"""Build a MineTV menu from complete, standalone MTV6 folders on main."""
from pathlib import Path
import re

# Same sixteen inks as the player's library view.
INKS = [bytes.fromhex(s) for s in (
    "eff4fc ffa56c f67680 79a8ff ffda77 98d775 c793e9 47546b "
    "9baabe 5bd9c1 268988 26334a 895640 356144 1a2130 0c111b"
).split()]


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


def item(folder):
    index = folder / "index.txt"
    if not regular(index) or index.stat().st_size > 128:
        return
    fields = index.read_text("ascii").split()
    if len(fields) != 8 or fields[0] != "MTV6" or not re.fullmatch("[0-9a-f]{8}", fields[1]):
        return
    ident = fields[1]
    w,h,fps,total,per,audio = map(int, fields[2:])
    if (w,h) not in ((64,24), (80,30), (144,40), (160,60)) or fps not in (5,10,15,20):
        return
    if audio not in (0,1) or per/fps not in (2,4,8,12) or not 1 <= total <= 99999*per:
        return
    stride = 48 + 2*w*h
    preview = ""
    for i in range(1, 1+(total+per-1)//per):
        p = folder / f"{i:05d}.mtv"
        count = min(per, total-(i-1)*per)
        size = 16 + count*(stride+audio*6000//fps)
        if size > 1800000 or not regular(p) or p.stat().st_size != size:
            return
        with p.open("rb") as f:
            if f.read(16) != ("MTV6"+ident).encode("ascii") + i.to_bytes(4, "big"):
                return
            if i == 1:
                f.seek(16 + stride*min(count-1, fps))
                preview = cover(f.read(stride), w, h)
    title = "Park Walk" if folder.name == "park" else folder.name
    path = folder / "title.txt"
    if regular(path) and path.stat().st_size <= 1024:
        title = path.read_text("utf-8", errors="replace").splitlines()[0].strip() if path.stat().st_size else title
    title = re.sub(r"[^ -~]|\|", " ", title).strip()[:48] or folder.name
    return "|".join(map(str, (folder.name, title, w, h, fps, total, audio, preview)))


def build():
    items = []
    for folder in Path(".").iterdir():
        if folder.is_symlink() or not folder.is_dir() or not re.fullmatch("[a-zA-Z0-9_-][a-zA-Z0-9_.-]{0,63}", folder.name):
            continue
        if not regular(folder / "index.txt"):
            continue
        try:
            line = item(folder)
        except (OSError, ValueError, IndexError):
            line = None
        if line:
            items.append(line)
        else:
            print("Skipping incomplete or unsupported folder", folder.name)
    if len(items) > 200:
        raise ValueError("The MineTV menu supports up to 200 titles.")
    target = Path("catalog.txt")
    if target.is_symlink():
        raise ValueError("Invalid catalog target")
    items.sort(key=lambda s: (s.split("|")[1].lower(), s))
    target.write_text("MTC1\n"+"".join(s+"\n" for s in items), encoding="ascii")
    print(f"Indexed {len(items)} complete movie folders.")


if __name__ == "__main__":
    build()
