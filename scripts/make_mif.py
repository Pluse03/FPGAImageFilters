"""
make_mif.py - turn any picture into image.mif for the FPGA (and image.hex for simulation)

Python version of the instructor's MATLAB script, with one fix: every color is
written as 2 hex digits (%02x). The original %x%x%x drops the leading 0 of any
color below 16, which shifts the colors of dark pixels.

Memory layout matches the instructor's design: address = x*120 + y
(MATLAB walks the image column by column, so y changes fastest).

Usage (from the project folder):
    python scripts/make_mif.py IMAGES/rick2_rick120_160.jpg
Needs Pillow:  pip install pillow
"""
import sys
from PIL import Image

WIDTH, HEIGHT = 160, 120


def main():
    if len(sys.argv) < 2:
        print("usage: python scripts/make_mif.py <picture>")
        sys.exit(1)

    img = Image.open(sys.argv[1]).convert("RGB")
    if img.size != (WIDTH, HEIGHT):
        print(f"resizing {img.size} to {(WIDTH, HEIGHT)}")
        img = img.resize((WIDTH, HEIGHT))
    px = img.load()

    words = []
    for x in range(WIDTH):          # column by column ...
        for y in range(HEIGHT):     # ... y changes fastest
            r, g, b = px[x, y]
            words.append(f"{r:02x}{g:02x}{b:02x}")

    with open("image.mif", "w") as f:
        f.write(f"DEPTH={WIDTH * HEIGHT};\n")
        f.write("WIDTH=24;\n")
        f.write("ADDRESS_RADIX = UNS;\n")
        f.write("DATA_RADIX = HEX;\n")
        f.write("CONTENT\tBEGIN\n")
        for i, w in enumerate(words):
            f.write(f"\t{i}\t:\t{w};\n")
        f.write("END;\n")

    with open("sim/image.hex", "w") as f:   # same data, for $readmemh in the testbench
        f.write("\n".join(words) + "\n")

    print(f"wrote image.mif and sim/image.hex ({len(words)} pixels)")


if __name__ == "__main__":
    main()
