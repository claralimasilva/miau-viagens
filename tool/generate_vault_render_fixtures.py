#!/usr/bin/env python3
"""Create synthetic PDFs and EXIF JPEGs for on-device vault QA.

Optional development-only dependencies: Pillow, pypdf[crypto].
No app dependency, network use, user documents, or real credentials.
"""
import argparse
import json
from pathlib import Path

from PIL import Image, ImageOps
from pypdf import PdfReader, PdfWriter

TEST_PASSWORD = "miau-test-only"


def check_pdf(path, password=None):
    reader = PdfReader(path)
    if password is not None:
        assert reader.is_encrypted
        assert reader.decrypt("wrong-test-password") == 0
        assert reader.decrypt(password) != 0
    assert len(reader.pages) == 2


def generate(out):
    out.mkdir(parents=True, exist_ok=True)
    for protected in (False, True):
        name = "vault-protected.pdf" if protected else "vault-clear.pdf"
        writer = PdfWriter()
        writer.add_blank_page(width=300, height=500)
        writer.add_blank_page(width=500, height=300)
        if protected:
            writer.encrypt(TEST_PASSWORD, algorithm="AES-256")
        path = out / name
        with path.open("wb") as f:
            writer.write(f)
        check_pdf(path, TEST_PASSWORD if protected else None)

    # An asymmetric four-quadrant chart allows verification of flipped
    # orientations, not just portrait/landscape dimensions.
    base = Image.new("RGB", (320, 200))
    base.paste((255, 0, 0), (0, 0, 160, 100))
    base.paste((0, 255, 0), (160, 0, 320, 100))
    base.paste((0, 0, 255), (0, 100, 160, 200))
    base.paste((255, 255, 0), (160, 100, 320, 200))
    manifest = {
        "password": TEST_PASSWORD,
        "pages": [[300, 500], [500, 300]],
        "jpeg_previews": {},
        "png_previews": {},
    }
    for orientation in range(1, 9):
        name = f"vault-exif-{orientation}.jpg"
        exif = Image.Exif()
        exif[274] = orientation
        base.save(out / name, format="JPEG", quality=95, exif=exif)
        with Image.open(out / name) as encoded:
            assert encoded.getexif()[274] == orientation
            normalized = ImageOps.exif_transpose(encoded)
        w, h = normalized.size
        manifest["jpeg_previews"][name] = {
            "width": w,
            "height": h,
            "corners_rgb": [
                normalized.getpixel(xy)
                for xy in ((16, 16), (w - 17, 16), (16, h - 17), (w - 17, h - 17))
            ],
        }
    for orientation in range(1, 9):
        name = f"vault-exif-{orientation}.png"
        exif = Image.Exif()
        exif[274] = orientation
        base.save(out / name, format="PNG", exif=exif)
        with Image.open(out / name) as encoded:
            assert encoded.getexif()[274] == orientation
            normalized = ImageOps.exif_transpose(encoded)
        w, h = normalized.size
        manifest["png_previews"][name] = {"width": w, "height": h, "corners_rgb": [normalized.getpixel(xy) for xy in ((16,16),(w-17,16),(16,h-17),(w-17,h-17))]}
    (out / "expected.json").write_text(json.dumps(manifest, indent=2) + "\n")
    assert len(manifest["jpeg_previews"]) == 8
    assert len(manifest["png_previews"]) == 8


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output_dir", type=Path)
    generate(parser.parse_args().output_dir)
