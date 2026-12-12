// Full design test: the instructor's modules + the blur engine, driven like the real board.
// Flips the switches through every mode and split screen on/off (including turning switches
// back OFF), and for each
// mode captures one whole frame from the VGA pins (VGA_R, VGA_G, VGA_B), one sample per
// 4x4 block, into screen_modeN.hex. check_results.py compares them with the expected images.
`timescale 1ns/1ns
module tb_top;
reg CLOCK_50 = 0;
reg [3:0] KEY = 4'b1110;   // KEY[0] pressed = reset
reg [9:0] SW = 10'd0;
wire [6:0] HEX0, HEX1, HEX2, HEX3;
wire [9:0] LEDR;
wire VGA_BLANK_N, VGA_CLK, VGA_HS, VGA_SYNC_N, VGA_VS;
wire [7:0] VGA_R, VGA_G, VGA_B;

gaussian_blur_vga dut(.CLOCK_50(CLOCK_50), .HEX0(HEX0), .HEX1(HEX1), .HEX2(HEX2), .HEX3(HEX3),
	.KEY(KEY), .LEDR(LEDR), .SW(SW), .VGA_BLANK_N(VGA_BLANK_N), .VGA_B(VGA_B), .VGA_CLK(VGA_CLK),
	.VGA_G(VGA_G), .VGA_HS(VGA_HS), .VGA_R(VGA_R), .VGA_SYNC_N(VGA_SYNC_N), .VGA_VS(VGA_VS));

always #10 CLOCK_50 = ~CLOCK_50;

/* capture the screen: sample the middle of each 4x4 block while VGA_BLANK_N is on */
reg [23:0] screen [0:19199];
reg capturing = 0;
integer i;
always @(posedge CLOCK_50)
	if (capturing && VGA_BLANK_N && dut.x[1:0] == 2'd2 && dut.y[1:0] == 2'd2)
		screen[(dut.x / 4) * 120 + dut.y / 4] = {VGA_R, VGA_G, VGA_B};

task set_mode_and_capture;
	input sw9;
	input sw8;
	input [2:0] sw_value;
	input [8*28:1] file_name;
	begin
		SW[2:0] = sw_value;
		SW[9] = sw9;
		SW[8] = sw8;
		#1000000;                        // 1 ms: switch debounced, engine restarted
		wait (LEDR[0] == 1'b1);          // filter finished
		@(negedge VGA_VS); @(negedge VGA_VS);   // let the frame buffers catch up
		for (i = 0; i < 19200; i = i + 1) screen[i] = 24'hxxxxxx;
		@(negedge VGA_VS); capturing = 1;
		@(negedge VGA_VS); capturing = 0;
		$writememh(file_name, screen);
		$display("SW9=%b SW8=%b SW[2:0]=%b  LEDR9=%b LEDR8=%b LEDR[3:1]=%0d  HEX0=%b  -> %0s", SW[9], SW[8], SW[2:0], LEDR[9], LEDR[8], LEDR[3:1], HEX0, file_name);
	end
endtask

initial begin
	#100 KEY[0] = 1;   // let go of reset
	set_mode_and_capture(1'b0, 1'b0, 3'b000, "screen_mode0.hex");
	set_mode_and_capture(1'b0, 1'b0, 3'b001, "screen_mode1.hex");
	set_mode_and_capture(1'b0, 1'b0, 3'b010, "screen_mode2.hex");   // SW0 turned back off
	set_mode_and_capture(1'b0, 1'b0, 3'b011, "screen_mode3.hex");
	set_mode_and_capture(1'b0, 1'b0, 3'b100, "screen_mode4.hex");   // SW0 and SW1 turned off
	set_mode_and_capture(1'b1, 1'b0, 3'b100, "screen_mode4_split.hex");   // SW9 up: split screen
	set_mode_and_capture(1'b1, 1'b0, 3'b010, "screen_mode2_split.hex");
	set_mode_and_capture(1'b0, 1'b0, 3'b010, "screen_mode2_nosplit.hex"); // SW9 back down
	set_mode_and_capture(1'b0, 1'b1, 3'b100, "screen_mode4_side.hex");    // SW8 up: side by side
	set_mode_and_capture(1'b0, 1'b1, 3'b001, "screen_mode1_side.hex");
	set_mode_and_capture(1'b0, 1'b0, 3'b001, "screen_mode1_noside.hex");  // SW8 back down
	set_mode_and_capture(1'b0, 1'b0, 3'b000, "screen_mode0_again.hex");
	$finish;
end
endmodule
