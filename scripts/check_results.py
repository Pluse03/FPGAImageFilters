"""
check_results.py - checks the simulation output against a Python version of the same filters

Run from the sim folder after the simulation:
    python ../scripts/check_results.py
Reads image.hex (the input) and out_mode*.hex (what the hardware wrote), computes the
expected pixels with the same integer math as blur_engine.v, and reports any differences.
It also saves before/after PNG pictures so you can see the result without the board.
"""
import sys

W, H = 160, 120


def load_hex(name):
    vals = []
    for line in open(name):
        line = line.strip()
        if not line or line.startswith("//"):
            continue
        vals.append(line)
    return vals


def unpack(word):
    v = int(word, 16)
    return (v >> 16) & 255, (v >> 8) & 255, v & 255


def addr(x, y):
    return x * H + y  # same layout as the memory: column by column


BLUR = [[1, 2, 1], [2, 4, 2], [1, 2, 1]]     # then divide by 16
SHARPEN = [[0, -1, 0], [-1, 5, -1], [0, -1, 0]]  # then clamp to 0..255


SOBEL_X = [[-1, 0, 1], [-2, 0, 2], [-1, 0, 1]]
SOBEL_Y = [[-1, -2, -1], [0, 0, 0], [1, 2, 1]]


def gray(p):
    r, g, b = p
    return (r + 2 * g + b) >> 2


def expected(src, mode, split=False, side=False):
    full = expected_full(src, mode)
    if side:  # two half size copies: original left, filtered right, black above and below
        out = [(0, 0, 0)] * (W * H)
        for x in range(W):
            for y in range(30, 90):
                sx, sy = 2 * (x % 80), 2 * (y - 30)   # source pixel for this half size pixel
                out[addr(x, y)] = src[addr(sx, sy)] if x < 80 else full[addr(sx, sy)]
        return out
    out = full
    if split:  # left half (x < 80) shows the original
        for x in range(W // 2):
            for y in range(H):
                out[addr(x, y)] = src[addr(x, y)]
    return out


def expected_full(src, mode):
    out = [None] * (W * H)
    for x in range(W):
        for y in range(H):
            border = x in (0, W - 1) or y in (0, H - 1)
            if mode == 3:  # grayscale, every pixel
                v = gray(src[addr(x, y)])
                out[addr(x, y)] = (v, v, v)
                continue
            if mode == 4:  # edge detection on gray values, black border
                if border:
                    out[addr(x, y)] = (0, 0, 0)
                    continue
                gx = gy = 0
                for dy in (-1, 0, 1):
                    for dx in (-1, 0, 1):
                        v = gray(src[addr(x + dx, y + dy)])
                        gx += SOBEL_X[dy + 1][dx + 1] * v
                        gy += SOBEL_Y[dy + 1][dx + 1] * v
                e = min(255, abs(gx) + abs(gy))
                out[addr(x, y)] = (e, e, e)
                continue
            if mode not in (1, 2) or border:
                out[addr(x, y)] = src[addr(x, y)]
                continue
            pix = []
            for c in range(3):
                s = 0
                for dy in (-1, 0, 1):
                    for dx in (-1, 0, 1):
                        kernel = BLUR if mode == 1 else SHARPEN
                        s += kernel[dy + 1][dx + 1] * src[addr(x + dx, y + dy)][c]
                if mode == 1:
                    s = s >> 4
                else:
                    s = max(0, min(255, s))
                pix.append(s)
            out[addr(x, y)] = tuple(pix)
    return out


def save_png(pixels, name):
    try:
        from PIL import Image
    except ImportError:
        return
    img = Image.new("RGB", (W, H))
    for x in range(W):
        for y in range(H):
            img.putpixel((x, y), pixels[addr(x, y)])
    img.resize((W * 4, H * 4), Image.NEAREST).save(name)


def main():
    src = [unpack(w) for w in load_hex("image.hex")]
    all_ok = True
    for mode, split, side, name in [
            (0, 0, 0, "out_mode0.hex"), (1, 0, 0, "out_mode1.hex"),
            (2, 0, 0, "out_mode2.hex"), (3, 0, 0, "out_mode3.hex"),
            (4, 0, 0, "out_mode4.hex"), (4, 1, 0, "out_mode4_split.hex"),
            (1, 1, 0, "out_mode1_split.hex"), (3, 1, 0, "out_mode3_split.hex"),
            (3, 0, 0, "out_mode3_nosplit.hex"), (3, 0, 1, "out_mode3_side.hex"),
            (4, 0, 1, "out_mode4_side.hex"), (1, 0, 1, "out_mode1_side.hex"),
            (2, 1, 1, "out_mode2_side_split.hex"), (0, 0, 1, "out_mode0_side.hex"),
            (0, 0, 0, "out_mode0_again.hex")]:
        hw_words = load_hex(name)[:W * H]
        if any("x" in w.lower() for w in hw_words):
            missing = sum(1 for w in hw_words if "x" in w.lower())
            print(f"{name}: FAIL - {missing} pixels were never written")
            all_ok = False
            continue
        hw = [unpack(w) for w in hw_words]
        exp = expected(src, mode, split, side)
        bad = [i for i in range(W * H) if hw[i] != exp[i]]
        if bad:
            i = bad[0]
            print(f"{name}: FAIL - {len(bad)} pixels differ, first at x={i // H} y={i % H}: "
                  f"hardware {hw[i]} expected {exp[i]}")
            all_ok = False
        else:
            print(f"{name}: PASS - all {W * H} pixels match")
        save_png(hw, name.replace(".hex", ".png"))

    # full design test (tb_top.v): what came out of the VGA pins
    import os
    for mode, split, side, name in [
            (0, 0, 0, "screen_mode0.hex"), (1, 0, 0, "screen_mode1.hex"),
            (2, 0, 0, "screen_mode2.hex"), (3, 0, 0, "screen_mode3.hex"),
            (4, 0, 0, "screen_mode4.hex"), (4, 1, 0, "screen_mode4_split.hex"),
            (2, 1, 0, "screen_mode2_split.hex"), (2, 0, 0, "screen_mode2_nosplit.hex"),
            (4, 0, 1, "screen_mode4_side.hex"), (1, 0, 1, "screen_mode1_side.hex"),
            (1, 0, 0, "screen_mode1_noside.hex"), (0, 0, 0, "screen_mode0_again.hex")]:
        if not os.path.exists(name):
            continue
        words = load_hex(name)[:W * H]
        exp = expected(src, mode, split, side)
        # the instructor's frame driver skips the very last screen row/column, so allow a few
        # pixels on the bottom edge that are never drawn
        bad = [i for i in range(W * H)
               if ("x" in words[i].lower() and i % H != H - 1)
               or ("x" not in words[i].lower() and unpack(words[i]) != exp[i])]
        if bad:
            i = bad[0]
            print(f"{name}: FAIL - {len(bad)} pixels on the VGA pins differ, first at x={i // H} y={i % H}")
            all_ok = False
        else:
            print(f"{name}: PASS - VGA pins show the expected image")
    sys.exit(0 if all_ok else 1)


if __name__ == "__main__":
    main()
