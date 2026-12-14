`timescale 1ns/10ps

module pll_0002 (
	input  wire        refclk,
	input  wire        rst,
	output wire        outclk_0,
	output wire        outclk_1,
	output wire        outclk_2,
	output wire        outclk_3,
	output wire        locked
);

	// Fixed capture A, 78 VCO eighth-periods (0.266 ns before clk_mem).
	altera_pll #(
		.fractional_vco_multiplier("true"),
		.reference_clock_frequency("50.0 MHz"),
		.operation_mode("direct"),
		.number_of_clocks(4),
		.output_clock_frequency0("31.334400 MHz"),
		.phase_shift0("0 ps"),
		.duty_cycle0(50),
		.output_clock_frequency1("94.003200 MHz"),
		.phase_shift1("0 ps"),
		.duty_cycle1(50),
		.output_clock_frequency2("94.003200 MHz"),
		.phase_shift2("1064 ps"),
		.duty_cycle2(50),
		.output_clock_frequency3("94.003200 MHz"),
		.phase_shift3("10372 ps"),
		.duty_cycle3(50),
		.pll_type("General"),
		.pll_subtype("General")
	) altera_pll_i (
		.refclk(refclk), .rst(rst), .locked(locked),
		.outclk({outclk_3, outclk_2, outclk_1, outclk_0}),
		.fboutclk(), .fbclk(1'b0)
	);

endmodule
