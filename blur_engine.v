//////////////////////////////////////////////////////////////////////////////
// blur_engine.v
//
// Applies a 3x3 image filter to a 160x120 picture. For each pixel, the engine
// reads the pixel and its 8 neighbors from the source image memory, combines
// them using the filter's weights, and writes the result into the VGA frame
// buffer. The whole image is recalculated whenever a switch setting changes.
//
// Filters (selected by mode):
//   0  Original (no filter)
//   1  Gaussian blur   weights 1 2 1 / 2 4 2 / 1 2 1, then divide by 16
//   2  Sharpen         weights 0 -1 0 / -1 5 -1 / 0 -1 0, kept within 0-255
//   3  Grayscale       (R + 2G + B) / 4, using only the pixel itself
//   4  Edge detection  Sobel filter on the grayscale values, |Gx| + |Gy|
//   5-7 Original
//
// Display options:
//   split = 1  left half shows the original, right half shows the filter
//   side  = 1  two half size copies side by side: original and filtered
//
// How it works:
//   - A state machine handles one pixel at a time. For each of the 9
//     neighbors it sets the memory address, waits one clock for the memory,
//     and adds the value with its weight. Then it writes the finished pixel.
//     This takes about 39 clocks per pixel, or about 14.6 ms for the whole
//     image at 50 MHz (faster than one screen refresh).
//   - Every weight is a power of 2, so multiplying and dividing are done with
//     bit shifts (x2 = << 1, x4 = << 2, /16 = >> 4). No multipliers are used.
//   - Sharpen and edge detection have negative weights. Instead of using
//     negative numbers, the positive and negative parts are added up
//     separately and compared at the end.
//   - The image is stored one column at a time: address = x * 120 + y.
//     So the pixel above or below is -1 / +1, and left or right is -120 / +120.
//   - Pixels on the edge of the image don't have all 8 neighbors, so they are
//     copied unchanged (or drawn black for edge detection).
//////////////////////////////////////////////////////////////////////////////

module blur_engine(
input clk,              // 50 MHz board clock
input rst,              // reset, active low (KEY0)
input [2:0] mode,       // which filter to use (from SW[2:0])
input split,            // split screen on (SW9)
input side,             // side by side on (SW8)

/* reads the original image. The pixel at src_address arrives on src_q one clock later. */
output reg [14:0] src_address,
input [23:0] src_q,     // pixel color: red [23:16], green [15:8], blue [7:0]

/* writes one finished pixel into the frame buffer that is shown on screen */
output reg [14:0] write_mem_address,
output reg [23:0] write_mem_data,
output reg write_a_pixel,

output reg done         // 1 when the whole image is finished (LEDR0)
);

/* image size: 160 x 120 pixels */
parameter LAST_X = 8'd159;
parameter LAST_Y = 7'd119;
parameter SPLIT_X = 8'd80;     // middle of the screen: where the filtered half starts
parameter SIDE_TOP = 7'd30;    // side by side: the images use rows 30-89
parameter SIDE_BOTTOM = 7'd89;

parameter MODE_COPY    = 3'd0,
		  MODE_BLUR    = 3'd1,
		  MODE_SHARPEN = 3'd2,
		  MODE_GRAY    = 3'd3,
		  MODE_EDGE    = 3'd4;

reg [7:0]S;
reg [7:0]NS;
parameter
	START 		= 8'd0,
	INIT 		= 8'd1,  // save the switch settings, start at pixel (0, 0)
	PIX_START 	= 8'd2,  // start a new pixel: clear the sums
	SET_ADDR 	= 8'd3,  // send the next neighbor's address to memory
	WAIT_READ 	= 8'd4,  // wait one clock for the memory
	ACCUM 		= 8'd5,  // add the neighbor's value with its weight
	NEXT_K 		= 8'd6,  // move to the next neighbor
	WRITE 		= 8'd7,  // write the finished pixel
	NEXT_PIXEL 	= 8'd8,  // move to the next pixel
	DONE 		= 8'd9,  // image finished, wait for a switch change
	ERROR 		= 8'hFF; // not used: any invalid state goes back to START

reg [7:0] x;            // current image x, 0-159
reg [6:0] y;            // current image y, 0-119
reg [14:0] center;      // memory address of the current pixel (x*120 + y)
reg [3:0] k;            // which neighbor (0-8, 4 is the center)
reg [2:0] run_mode;     // switch settings saved at the start, so the whole image
reg run_split;          // uses the same settings even if a switch moves halfway
reg run_side;
reg black_pixel;        // side by side: this pixel is above or below the images
reg [14:0] src_center;  // address in the original image to filter
reg copy_only;          // only read the pixel itself, not its neighbors
reg keep_original;      // write the original pixel instead of the filtered one

/* running totals for each color. 12 bits because the largest blur total
   is 255 * 16 = 4080, which doesn't fit in 8 bits. */
reg [11:0] sum_r, sum_g, sum_b;  // values with positive weights
reg [11:0] neg_r, neg_g, neg_b;  // values with negative weights (sharpen)

/* edge detection totals, also split into positive and negative parts */
reg [11:0] gx_pos, gx_neg;  // Gx: right column minus left column
reg [11:0] gy_pos, gy_neg;  // Gy: bottom row minus top row

wire [7:0] q_r = src_q[23:16];
wire [7:0] q_g = src_q[15:8];
wire [7:0] q_b = src_q[7:0];

/* gray (brightness) value of the pixel from memory: (R + 2G + B) / 4 */
wire [9:0] q_gray_sum = q_r + (q_g << 1) + q_b;   // up to 1020, needs 10 bits
wire [7:0] q_gray = q_gray_sum[9:2];

/* gray value of the current pixel, used by grayscale mode */
wire [9:0] c_gray_sum = sum_r[7:0] + (sum_g[7:0] << 1) + sum_b[7:0];
wire [7:0] c_gray = c_gray_sum[9:2];

/* -------------------------------- */
/* side by side: each half shows the image at half size by using every other
   pixel. Screen pixel (x, y) shows original pixel (2 * (x mod 80), 2 * (y - 30)). */
wire [6:0] half_x = (x < SPLIT_X) ? x[6:0] : (x - SPLIT_X);  // x within its half, 0-79
wire [6:0] img_row = y - SIDE_TOP;                             // row within the image, 0-59
/* address = half_x * 240 + img_row * 2. Multiplying by 240 is done as 256 - 16. */
wire [14:0] side_src = (half_x << 8) - (half_x << 4) + (img_row << 1);

/* position in the original image, used to find pixels on the edge of the image */
wire [7:0] src_x = (run_side == 1'b1) ? {half_x, 1'b0} : x;
wire [6:0] src_y = (run_side == 1'b1) ? {img_row[5:0], 1'b0} : y;
wire on_border = (src_x == 8'd0 || src_x == LAST_X || src_y == 7'd0 || src_y == LAST_Y);
wire outside_images = (run_side == 1'b1) && (y < SIDE_TOP || y > SIDE_BOTTOM);

/* -------------------------------- */
/* sharpen result: positive part minus negative part, kept between 0 and 255 */
reg [7:0] sharp_r, sharp_g, sharp_b;
reg [11:0] diff_r, diff_g, diff_b;

always @(*)
begin
	diff_r = sum_r - neg_r;
	diff_g = sum_g - neg_g;
	diff_b = sum_b - neg_b;

	if (neg_r > sum_r)          sharp_r = 8'd0;
	else if (diff_r > 12'd255)  sharp_r = 8'd255;
	else                        sharp_r = diff_r[7:0];

	if (neg_g > sum_g)          sharp_g = 8'd0;
	else if (diff_g > 12'd255)  sharp_g = 8'd255;
	else                        sharp_g = diff_g[7:0];

	if (neg_b > sum_b)          sharp_b = 8'd0;
	else if (diff_b > 12'd255)  sharp_b = 8'd255;
	else                        sharp_b = diff_b[7:0];
end

/* -------------------------------- */
/* edge result: size of the left to right change plus size of the top to bottom change,
   capped at 255 (white) */
reg [11:0] abs_gx, abs_gy, edge_sum;
reg [7:0] edge_out;

always @(*)
begin
	if (gx_pos > gx_neg) abs_gx = gx_pos - gx_neg;
	else                 abs_gx = gx_neg - gx_pos;

	if (gy_pos > gy_neg) abs_gy = gy_pos - gy_neg;
	else                 abs_gy = gy_neg - gy_pos;

	edge_sum = abs_gx + abs_gy;   // up to 2040

	if (edge_sum > 12'd255) edge_out = 8'd255;
	else                    edge_out = edge_sum[7:0];
end

/* -------------------------------- */
/* state machine: decides which state comes next */
always @(*)
	case (S)
		START: NS = INIT;
		INIT: NS = PIX_START;
		PIX_START: NS = SET_ADDR;
		SET_ADDR: NS = WAIT_READ;
		WAIT_READ: NS = ACCUM;
		ACCUM: NS = NEXT_K;
		NEXT_K:
			if (copy_only == 1'b1 || k == 4'd8)
				NS = WRITE;
			else
				NS = SET_ADDR;
		WRITE: NS = NEXT_PIXEL;
		NEXT_PIXEL:
			if (x == LAST_X && y == LAST_Y)
				NS = DONE;
			else
				NS = PIX_START;
		DONE:
			if (mode != run_mode || split != run_split || side != run_side)
				NS = INIT;   // a switch changed: recalculate the image
			else
				NS = DONE;
		default: NS = START;
	endcase

always @(posedge clk or negedge rst)
begin
	if (rst == 1'b0)
		S <= START;
	else
		S <= NS;
end

/* -------------------------------- */
/* what happens in each state */
always @(posedge clk or negedge rst)
begin
	if (rst == 1'b0)
	begin
		x <= 8'd0;
		y <= 7'd0;
		center <= 15'd0;
		k <= 4'd0;
		run_mode <= MODE_COPY;
		run_split <= 1'b0;
		run_side <= 1'b0;
		black_pixel <= 1'b0;
		src_center <= 15'd0;
		copy_only <= 1'b1;
		keep_original <= 1'b0;
		sum_r <= 12'd0; sum_g <= 12'd0; sum_b <= 12'd0;
		neg_r <= 12'd0; neg_g <= 12'd0; neg_b <= 12'd0;
		gx_pos <= 12'd0; gx_neg <= 12'd0; gy_pos <= 12'd0; gy_neg <= 12'd0;
		src_address <= 15'd0;
		write_mem_address <= 15'd0;
		write_mem_data <= 24'd0;
		write_a_pixel <= 1'b0;
		done <= 1'b0;
	end
	else
	begin
		case (S)
			INIT:
			begin
				x <= 8'd0;
				y <= 7'd0;
				center <= 15'd0;
				run_mode <= mode;
				run_split <= split;
				run_side <= side;
				done <= 1'b0;
				write_a_pixel <= 1'b0;
			end

			PIX_START:
			begin
				sum_r <= 12'd0; sum_g <= 12'd0; sum_b <= 12'd0;
				neg_r <= 12'd0; neg_g <= 12'd0; neg_b <= 12'd0;
				gx_pos <= 12'd0; gx_neg <= 12'd0; gy_pos <= 12'd0; gy_neg <= 12'd0;

				if (run_side == 1'b1)
					src_center <= side_src;
				else
					src_center <= center;

				black_pixel <= outside_images;

				/* split screen and side by side: the left half shows the original */
				if ((run_split == 1'b1 || run_side == 1'b1) && x < SPLIT_X)
					keep_original <= 1'b1;
				else
					keep_original <= 1'b0;

				/* only blur, sharpen and edge detection need the 8 neighbors */
				if (outside_images ||
					((run_split == 1'b1 || run_side == 1'b1) && x < SPLIT_X) ||
					(run_mode != MODE_BLUR && run_mode != MODE_SHARPEN && run_mode != MODE_EDGE) ||
					on_border)
				begin
					copy_only <= 1'b1;
					k <= 4'd4;   // just the center pixel
				end
				else
				begin
					copy_only <= 1'b0;
					k <= 4'd0;   // all 9 pixels
				end
			end

			/* neighbor numbers:   0 1 2
			                       3 4 5    (4 is the center pixel)
			                       6 7 8                              */
			SET_ADDR:
			begin
				case (k)
					4'd0: src_address <= src_center - 15'd121; // up left
					4'd1: src_address <= src_center - 15'd1;   // up
					4'd2: src_address <= src_center + 15'd119; // up right
					4'd3: src_address <= src_center - 15'd120; // left
					4'd4: src_address <= src_center;      // center
					4'd5: src_address <= src_center + 15'd120; // right
					4'd6: src_address <= src_center - 15'd119; // down left
					4'd7: src_address <= src_center + 15'd1;   // down
					4'd8: src_address <= src_center + 15'd121; // down right
					default: src_address <= src_center;
				endcase
			end

			/* WAIT_READ does nothing: it just gives the memory one clock to respond */

			ACCUM:
			begin
				if (copy_only == 1'b1)
				begin
					sum_r <= sum_r + q_r;
					sum_g <= sum_g + q_g;
					sum_b <= sum_b + q_b;
				end
				else if (run_mode == MODE_BLUR)
				begin
					case (k)
						4'd4: // center x4
						begin
							sum_r <= sum_r + (q_r << 2);
							sum_g <= sum_g + (q_g << 2);
							sum_b <= sum_b + (q_b << 2);
						end
						4'd1, 4'd3, 4'd5, 4'd7: // up, left, right, down x2
						begin
							sum_r <= sum_r + (q_r << 1);
							sum_g <= sum_g + (q_g << 1);
							sum_b <= sum_b + (q_b << 1);
						end
						default: // corners x1
						begin
							sum_r <= sum_r + q_r;
							sum_g <= sum_g + q_g;
							sum_b <= sum_b + q_b;
						end
					endcase
				end
				else if (run_mode == MODE_SHARPEN)
				begin
					case (k)
						4'd4: // center x5 = x4 + x1
						begin
							sum_r <= sum_r + (q_r << 2) + q_r;
							sum_g <= sum_g + (q_g << 2) + q_g;
							sum_b <= sum_b + (q_b << 2) + q_b;
						end
						4'd1, 4'd3, 4'd5, 4'd7: // up, left, right, down x(-1)
						begin
							neg_r <= neg_r + q_r;
							neg_g <= neg_g + q_g;
							neg_b <= neg_b + q_b;
						end
						default: ; // corners x0 - nothing to add
					endcase
				end
				else // MODE_EDGE: add each neighbor's gray value into Gx and Gy
				begin
					case (k)
						4'd0: begin gx_neg <= gx_neg + q_gray;        gy_neg <= gy_neg + q_gray; end // up left
						4'd1:                                          gy_neg <= gy_neg + (q_gray << 1); // up
						4'd2: begin gx_pos <= gx_pos + q_gray;        gy_neg <= gy_neg + q_gray; end // up right
						4'd3:       gx_neg <= gx_neg + (q_gray << 1);                                  // left
						4'd5:       gx_pos <= gx_pos + (q_gray << 1);                                  // right
						4'd6: begin gx_neg <= gx_neg + q_gray;        gy_pos <= gy_pos + q_gray; end // down left
						4'd7:                                          gy_pos <= gy_pos + (q_gray << 1); // down
						4'd8: begin gx_pos <= gx_pos + q_gray;        gy_pos <= gy_pos + q_gray; end // down right
						default: ; // center x0 - nothing to add
					endcase
				end
			end

			NEXT_K: k <= k + 1'b1;

			WRITE:
			begin
				write_mem_address <= center;
				write_a_pixel <= 1'b1;

				if (black_pixel == 1'b1)
					write_mem_data <= 24'd0;  // black bars above and below the images
				else if (keep_original == 1'b1)
					write_mem_data <= {sum_r[7:0], sum_g[7:0], sum_b[7:0]};
				else if (run_mode == MODE_GRAY)
					write_mem_data <= {c_gray, c_gray, c_gray};
				else if (copy_only == 1'b1 && run_mode == MODE_EDGE)
					write_mem_data <= 24'd0;  // black border for edge detection
				else if (copy_only == 1'b1)
					write_mem_data <= {sum_r[7:0], sum_g[7:0], sum_b[7:0]};
				else if (run_mode == MODE_BLUR)
					write_mem_data <= {sum_r[11:4], sum_g[11:4], sum_b[11:4]}; // divide by 16
				else if (run_mode == MODE_SHARPEN)
					write_mem_data <= {sharp_r, sharp_g, sharp_b};
				else
					write_mem_data <= {edge_out, edge_out, edge_out};
			end

			/* pixels are visited in the same order they are stored, so the address just goes up by 1 */
			NEXT_PIXEL:
			begin
				write_a_pixel <= 1'b0;
				center <= center + 1'b1;
				if (y == LAST_Y)
				begin
					y <= 7'd0;
					x <= x + 1'b1;
				end
				else
					y <= y + 1'b1;
			end

			DONE:
			begin
				write_a_pixel <= 1'b0;
				done <= 1'b1;
			end
		endcase
	end
end

endmodule
