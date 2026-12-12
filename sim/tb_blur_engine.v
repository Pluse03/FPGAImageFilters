// Testbench for blur_engine.v
// Runs the engine in each mode, captures every pixel it writes, and saves them to
// out_mode0.hex (original), out_mode1.hex (blur), out_mode2.hex (sharpen),
// out_mode3.hex (grayscale) and out_mode4.hex (edge detection).
// check_results.py then compares those files with a Python version of the same math.
`timescale 1ns/1ns

module tb_blur_engine;

reg clk;
reg rst;
reg [2:0] mode;
reg split;
reg side;

wire [14:0] src_address;
wire [23:0] src_q;
wire [14:0] write_mem_address;
wire [23:0] write_mem_data;
wire write_a_pixel;
wire done;

/* source image memory - same model as the real vga_frame */
vga_frame source_image(src_address, clk, 24'd0, 1'b0, src_q);

blur_engine dut(
	.clk(clk), .rst(rst), .mode(mode), .split(split), .side(side),
	.src_address(src_address), .src_q(src_q),
	.write_mem_address(write_mem_address),
	.write_mem_data(write_mem_data),
	.write_a_pixel(write_a_pixel),
	.done(done)
);

/* 50 MHz clock */
always #10 clk = ~clk;

/* capture what the engine writes into the frame */
reg [23:0] result [0:19199];
integer writes;

always @(posedge clk)
	if (write_a_pixel == 1'b1)
	begin
		result[write_mem_address] = write_mem_data;
		writes = writes + 1;
	end

integer i;
integer cycles;

task run_mode;
	input [2:0] m;
	input sp;
	input sd;
	begin
		for (i = 0; i < 19200; i = i + 1) result[i] = 24'hxxxxxx;
		writes = 0;
		cycles = 0;
		mode = m;
		split = sp;
		side = sd;
		@(posedge clk);
		while (done == 1'b1) @(posedge clk);   // wait for the engine to notice the new mode
		while (done == 1'b0) begin @(posedge clk); cycles = cycles + 1; end
		$display("mode %0d split %0d side %0d: %0d pixels written in %0d clock cycles (%0d us at 50 MHz)",
			m, sp, sd, writes, cycles, cycles / 50);
	end
endtask

initial
begin
	clk = 0;
	rst = 0;
	mode = 3'd0;
	split = 1'b0;
	side = 1'b0;
	writes = 0;
	#45 rst = 1;   // let go of reset (KEY[0])

	/* mode 0 runs right after reset */
	while (done == 1'b0) @(posedge clk);
	$display("mode 0 (after reset) finished");
	$writememh("out_mode0.hex", result);

	run_mode(3'd1, 1'b0, 1'b0);  $writememh("out_mode1.hex", result);
	run_mode(3'd2, 1'b0, 1'b0);  $writememh("out_mode2.hex", result);
	run_mode(3'd3, 1'b0, 1'b0);  $writememh("out_mode3.hex", result);
	run_mode(3'd4, 1'b0, 1'b0);  $writememh("out_mode4.hex", result);
	/* split screen: same filters, left half original */
	run_mode(3'd4, 1'b1, 1'b0);  $writememh("out_mode4_split.hex", result);  // only split changes
	run_mode(3'd1, 1'b1, 1'b0);  $writememh("out_mode1_split.hex", result);
	run_mode(3'd3, 1'b1, 1'b0);  $writememh("out_mode3_split.hex", result);
	run_mode(3'd3, 1'b0, 1'b0);  $writememh("out_mode3_nosplit.hex", result); // split back off
	/* side by side: two half size copies */
	run_mode(3'd3, 1'b0, 1'b1);  $writememh("out_mode3_side.hex", result);   // only side changes
	run_mode(3'd4, 1'b0, 1'b1);  $writememh("out_mode4_side.hex", result);
	run_mode(3'd1, 1'b0, 1'b1);  $writememh("out_mode1_side.hex", result);
	run_mode(3'd2, 1'b1, 1'b1);  $writememh("out_mode2_side_split.hex", result); // side wins
	run_mode(3'd0, 1'b0, 1'b1);  $writememh("out_mode0_side.hex", result);
	run_mode(3'd0, 1'b0, 1'b0);  $writememh("out_mode0_again.hex", result);
	$finish;
end

endmodule
