#!/usr/bin/env python3
"""Convert legacy bundled PNG illustrations to high-quality WebP.

The app ships high-quality WebP (default quality 92) for raster illustrations so
large PNG sources do not grow the APK. Small icons and platform-specific images
are intentionally outside these directories and are left untouched.
"""
from __future__ import annotations

import argparse
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_DIRECTORIES = ("assets/images", "assets/login")


def convert(path: Path, quality: int) -> tuple[int, int, bool]:
    original_size = path.stat().st_size
    with Image.open(path) as source:
        source.load()
        icc_profile = source.info.get("icc_profile")
        has_alpha = "A" in source.getbands() or "transparency" in source.info
        image = source.convert("RGBA" if has_alpha else "RGB")
    options: dict[str, object] = {
        "format": "WEBP",
        "quality": quality,
        "method": 6,
        "exact": True,
    }
    if icc_profile:
        options["icc_profile"] = icc_profile
    target = path.with_suffix(".webp")
    if target.exists():
        raise SystemExit(f"Refusing to overwrite existing {target}")
    image.save(target, **options)
    converted_size = target.stat().st_size
    if converted_size >= original_size:
        target.unlink()
        return original_size, converted_size, False
    path.unlink()
    return original_size, converted_size, True


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--quality", type=int, default=92)
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("directories", nargs="*", default=list(DEFAULT_DIRECTORIES))
    args = parser.parse_args()

    total_before = 0
    total_after = 0
    converted = 0
    for directory in args.directories:
        base = ROOT / directory
        if not base.is_dir():
            continue
        for path in sorted(base.glob("*.png")):
            if args.dry_run:
                print(f"would convert {path.relative_to(ROOT)}")
                continue
            before, after, done = convert(path, args.quality)
            if not done:
                print(
                    f"kept {path.relative_to(ROOT)} (webp would be larger: "
                    f"{after / 1_000_000:.2f} MB)"
                )
                continue
            converted += 1
            total_before += before
            total_after += after
            print(
                f"{path.relative_to(ROOT)} -> {path.with_suffix('.webp').relative_to(ROOT)} "
                f"({before / 1_000_000:.2f} -> {after / 1_000_000:.2f} MB)"
            )
    if not args.dry_run:
        print(
            f"converted={converted} images; "
            f"{total_before / 1_000_000:.2f} MB -> {total_after / 1_000_000:.2f} MB "
            f"(saved {(total_before - total_after) / 1_000_000:.2f} MB)"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
