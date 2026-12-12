//////////////////////////////////////////////////////////////////////////////
// gaussian_blur_vga.v - top level module for the Terasic DE1-SoC
//
// Connects the switches, the original image memory, the filter engine and the
// VGA display:
//
//   switches -> synchronizer -> debounce -> blur_engine -> frame buffer -> VGA
//                       original image ----^
//
// Controls: SW[2:0] = filter, SW9 = split screen, SW8 = side by side, KEY0 = reset
// Status:   HEX0 = filter number, LEDR0 = image finished, LEDR[3:1] = filter,
//           LEDR8 = side by side, LEDR9 = split screen
//
// Based on Dr. Peter Jamieson's ECE 287 VGA starter project
// (vga_driver_to_frame_buf). His VGA driver and frame driver are used as is.
//////////////////////////////////////////////////////////////////////////////

module gaussian_blur_vga	(

	input 		          		CLOCK_50,

	output		     [6:0]		HEX0,
	output		     [6:0]		HEX1,
	output		     [6:0]		HEX2,
	output		     [6:0]		HEX3,

	input 		     [3:0]		KEY,

	output		     [9:0]		LEDR,

	input 		     [9:0]		SW,

	output		          		VGA_BLANK_N,
	output		     [7:0]		VGA_B,
	output		          		VGA_CLK,
	output		     [7:0]		VGA_G,
	output		          		VGA_HS,
	output		     [7:0]		VGA_R,
	output		          		VGA_SYNC_N,
	output		          		VGA_VS

);

// turn off the unused displays (a segment lights up when its bit is 0)
assign	HEX1		=	7'h7F;
assign	HEX2		=	7'h7F;
assign	HEX3		=	7'h7F;

wire clk;
wire rst;

assign clk = CLOCK_50;
assign rst = KEY[0];     // reset button, pressed = 0

wire [9:0]SW_db;

/* Synchronizer: each switch passes through two flip flops before it is used.
   The switches can change at any moment, and a switch that changes right at a
   clock edge could put the debounce state machine into an invalid state. On the
   board, this made switches stop responding until reset. The two flip flops
   give the signal time to settle first. */
reg [9:0] SW_sync1;
reg [9:0] SW_sync2;

always @(posedge clk or negedge rst)
begin
	if (rst == 1'b0)
	begin
		SW_sync1 <= 10'd0;
		SW_sync2 <= 10'd0;
	end
	else
	begin
		SW_sync1 <= SW;
		SW_sync2 <= SW_sync1;
	end
end

/* debounce: ignores the switch flickering when it is flipped. The output only
   changes after the switch has stayed steady for 100 clocks. */
debounce_switches db(
.clk(clk),
.rst(rst),
.SW(SW_sync2),
.SW_db(SW_db)
);

// VGA display (starter code)
wire active_pixels; // is on when we're in the active draw space
wire frame_done;
wire [9:0]x; // current x
wire [9:0]y; // current y - 10 bits = 1024 ... a little bit more than we need

/* signals the blur engine uses to write pixels into the frame buffer */
wire [14:0] the_vga_draw_frame_write_mem_address;
wire [23:0] the_vga_draw_frame_write_mem_data;
wire the_vga_draw_frame_write_a_pixel;

/* Shows the 160x120 frame buffer on a 640x480 screen at 60 Hz, drawing each
   pixel as a 4x4 block. Uses two extra buffers (double buffering) so the
   screen never shows a half updated image. */
vga_frame_driver my_frame_driver(
	.clk(clk),
	.rst(rst),

	.active_pixels(active_pixels),
	.frame_done(frame_done),

	.x(x),
	.y(y),

	.VGA_BLANK_N(VGA_BLANK_N),
	.VGA_CLK(VGA_CLK),
	.VGA_HS(VGA_HS),
	.VGA_SYNC_N(VGA_SYNC_N),
	.VGA_VS(VGA_VS),
	.VGA_B(VGA_B),
	.VGA_G(VGA_G),
	.VGA_R(VGA_R),

	.the_vga_draw_frame_write_mem_address(the_vga_draw_frame_write_mem_address),
	.the_vga_draw_frame_write_mem_data(the_vga_draw_frame_write_mem_data),
	.the_vga_draw_frame_write_a_pixel(the_vga_draw_frame_write_a_pixel)
);

/* -------------------------------- */
/* image filter (new for this project) */
/* -------------------------------- */

/* SW[2:0]: 0 original, 1 blur, 2 sharpen, 3 grayscale, 4 edges, 5-7 original */
wire [2:0] mode = SW_db[2:0];

wire split = SW_db[9];   // split screen: left half original
wire side = SW_db[8];    // side by side (used instead of split if both are on)

/* A copy of the original image that is never changed. The filter reads from
   here because (1) each memory can only do one read or write at a time, and the
   frame buffer is already busy, and (2) the filter needs the original pixels,
   not ones it has already changed. Loaded from image.mif. */
wire [14:0] src_address;
wire [23:0] src_q;

vga_frame source_image(
	src_address,
	clk,
	24'd0,
	1'b0,
	src_q);

wire blur_done;

blur_engine my_blur(
	.clk(clk),
	.rst(rst),
	.mode(mode),
	.split(split),
	.side(side),

	.src_address(src_address),
	.src_q(src_q),

	.write_mem_address(the_vga_draw_frame_write_mem_address),
	.write_mem_data(the_vga_draw_frame_write_mem_data),
	.write_a_pixel(the_vga_draw_frame_write_a_pixel),

	.done(blur_done)
);

/* LEDR9 = split, LEDR8 = side by side, LEDR[3:1] = filter, LEDR0 = finished */
assign LEDR = {split, side, 4'd0, mode, blur_done};

/* HEX0 shows the filter number. Segment order is g f e d c b a, and a segment
   lights up when its bit is 0. */
reg [6:0] hex0_out;
assign HEX0 = hex0_out;

always @(*)
	case (mode)
		3'd0: hex0_out = 7'b1000000; // 0
		3'd1: hex0_out = 7'b1111001; // 1
		3'd2: hex0_out = 7'b0100100; // 2
		3'd3: hex0_out = 7'b0110000; // 3
		3'd4: hex0_out = 7'b0011001; // 4
		3'd5: hex0_out = 7'b0010010; // 5
		3'd6: hex0_out = 7'b0000010; // 6
		3'd7: hex0_out = 7'b1111000; // 7
		default: hex0_out = 7'b1111111;
	endcase

endmodule
