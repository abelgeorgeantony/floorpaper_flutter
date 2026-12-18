#!/usr/bin/env python3
import json
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
TILE_DIR = ROOT / "assets" / "tiles"
OUTPUT = ROOT / "assets" / "tiles.json"
VALID_EXTENSIONS = {".webp", ".png", ".jpg", ".jpeg", ".gif"}


def main() -> None:
    TILE_DIR.mkdir(parents=True, exist_ok=True)
    tiles = []

    for filepath in sorted(TILE_DIR.iterdir()):
        if not filepath.is_file() or filepath.suffix.lower() not in VALID_EXTENSIONS:
            continue
        with Image.open(filepath) as img:
            width, height = img.size
            frame_count = getattr(img, "n_frames", 1)

        tile_id = filepath.stem
        entry = {
            "id": tile_id,
            "name": tile_id.replace("_", " ").title(),
            "asset": f"assets/tiles/{filepath.name}",
            "width": width,
            "height": height,
        }
        if frame_count > 1:
            entry["animated"] = True
            entry["frameCount"] = frame_count
        tiles.append(entry)

    OUTPUT.write_text(json.dumps(tiles, indent=2) + "\n")
    print(f"Successfully generated {OUTPUT} with {len(tiles)} tiles.")


if __name__ == "__main__":
    main()
