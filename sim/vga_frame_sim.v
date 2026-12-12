// Simulation only model of the Quartus vga_frame memory (do NOT add to the Quartus project).
// Behaves like the real one: single port, 32768 x 24 bits, the address is registered on the
// clock edge and q comes straight out (outdata_reg_a = "UNREGISTERED"), so data shows up
// one clock after the address is set.
module vga_frame (
	address,
	clock,
	data,
	wren,
	q);

	input	[14:0]  address;
	input	  clock;
	input	[23:0]  data;
	input	  wren;
	output	[23:0]  q;

	reg [23:0] mem [0:32767];
	reg [14:0] address_reg;

	initial $readmemh("image.hex", mem, 0, 19199);

	always @(posedge clock)
	begin
		if (wren)
			mem[address] <= data;
		address_reg <= address;
	end

	assign q = mem[address_reg];
endmodule
