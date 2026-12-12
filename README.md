# Image Filters in Hardware on an FPGA

This project runs image filters on a picture stored inside an FPGA and shows the result on a VGA monitor. It runs on a Terasic **DE1-SoC** board and is written in Verilog.

Everything happens in the hardware, there is no processor and no software. When you flip a switch the circuit recalculates all 19,200 pixels of the image in under 15 milliseconds which is faster than the screen refreshes.

![Filters running in simulation](docs/images/filters.png)

See the [project wiki](../../wiki) for the full report and demo video.

## What it does

Use switches SW2, SW1 and SW0 to pick a filter:

| SW2 SW1 SW0 | Filter | What it does |
|---|---|---|
| 0 0 0 | Original | Shows the picture as is |
| 0 0 1 | Gaussian blur | Softens the image by averaging each pixel with its neighbors |
| 0 1 0 | Sharpen | Makes edges crisper by exaggerating differences between neighbors |
| 0 1 1 | Grayscale | Turns the image black and white |
| 1 0 0 | Edge detection | Shows only the outlines of shapes (white edges on black) |

Other controls:

| Control | What it does |
|---|---|
| SW9 | Split screen: left half original, right half filtered |
| SW8 | Side by side: two smaller copies, original and filtered |
| KEY0 | Reset |
| HEX0 | Shows which filter is on |
| LEDR0 | Lights up when the filtered image is finished |

## How it works

```mermaid
flowchart LR
    SW[Switches] --> SYNC[Synchronizer] --> DB[Debounce] --> ENG
    SRC[(Original image)] --> ENG[Filter engine]
    ENG --> FB[(Frame buffer)] --> FD[VGA display] --> VGA[Monitor]
```

The picture is 160 x 120 pixels and is stored in the FPGA's built in memory. The VGA display draws each pixel as a 4 x 4 block to fill a 640 x 480 screen.

The **filter engine** (`blur_engine.v`) is a state machine that goes through the image one pixel at a time:

1. Read the pixel and its 8 neighbors (a 3 x 3 square) from the original image.
2. Multiply each one by a weight and add them up. The weights decide which filter you get. For example the blur uses:
   ```
   1 2 1
   2 4 2   then divide by 16
   1 2 1
   ```
3. Write the result into the frame buffer which is what the screen shows.

Some design choices:

- **No multipliers.** Every weight is a power of 2, so multiplying and dividing are done by shifting bits (x2, x4, divide by 16). This keeps the circuit small.
- **The original is never changed.** The engine always reads from a separate copy of the original image, so every filter starts fresh and you can switch between them as often as you like.
- **Filters are calculated when you need them.** Only one filtered image is stored at a time. It's recalculated whenever you flip a switch, which is fast enough to look instant.

## Testing

- **Pixel by pixel check:** a testbench runs every filter and display mode and compares every pixel the hardware produces with a Python program that does the same math. All 15 settings match exactly.
- **Whole system check:** a second testbench simulates the entire design, flips the switches like a real user, and checks the picture coming out of the VGA pins. All 12 settings match.
- **Testing the test:** breaking the design on purpose (removing the memory wait step) makes thousands of pixels fail which shows the test really catches mistakes.

To run the main test (needs [Icarus Verilog](https://steveicarus.github.io/iverilog/) and Python):

```bash
cd sim
iverilog -o tb_blur tb_blur_engine.v ../blur_engine.v vga_frame_sim.v
vvp tb_blur
python ../scripts/check_results.py
```

## Bugs found on the real board

1. **Switches stopped working after the first flip.** The switches aren't timed to the FPGA's clock. If one changed at exactly the wrong moment the debounce circuit could get stuck in an invalid state until reset. The fix was to pass each switch through two flip flops first (a synchronizer) and to make invalid states recover on their own.
2. **Switches could turn on but never off.** A wrong state transition in the debounce circuit. Fixed with a one word change.
3. **Wrong colors in dark areas.** The script that converted the picture to a memory file dropped a digit for some dark colors. The new script `scripts/make_mif.py` fixes it.

## How to build it

You need Intel Quartus Prime (Lite) and a DE1-SoC board.

1. Open `gaussian_blur_vga.qpf` in Quartus and compile.
2. Open the Programmer, click **Auto Detect**, and program `output_files/gaussian_blur_vga.sof` onto the **5CSEMA5** chip.
3. Plug in a VGA monitor, set all switches down, and press KEY0.

**To use your own picture:** run `python scripts/make_mif.py your_picture.jpg`, then compile again.

## Files

| File | What it is |
|---|---|
| `blur_engine.v` | The filter engine |
| `gaussian_blur_vga.v` | Top level: connects everything together |
| `debounce.v` | Cleans up the switch signals (starter code, with fixes) |
| `vga_driver.v`, `vga_frame_driver.v`, `vga_frame.*` | VGA display and memory (starter code) |
| `image.mif` | The picture loaded into memory |
| `sim/` | Testbenches for simulation |
| `scripts/` | Picture converter and the Python checking program |

## Credits

Made for ECE 287 (digital systems design). The VGA display, frame buffer, memory setup, debounce circuit and pin assignments come from Dr. Peter Jamieson's DE1-SoC VGA starter code for the course ([course page](http://www.drpeterjamieson.com/teaching.html)). The filter engine, synchronizer, display modes, testbenches, scripts and the debounce fixes were added for this project.

