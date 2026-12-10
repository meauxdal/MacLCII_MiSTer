`timescale 1ps/1ps

module pll (
	input  wire        refclk,
	input  wire        rst,
	output wire        outclk_0,
	output wire        outclk_1,
	output wire        outclk_2,
	output wire        outclk_3,
	output wire        locked,
	input  wire [63:0] reconfig_to_pll,
	output wire [63:0] reconfig_from_pll
);

	pll_0002 pll_inst (
		.refclk(refclk), .rst(rst), .locked(locked),
		.outclk_0(outclk_0), .outclk_1(outclk_1),
		.outclk_2(outclk_2), .outclk_3(outclk_3),
		.reconfig_to_pll(reconfig_to_pll), .reconfig_from_pll(reconfig_from_pll)
	);

endmodule
