`timescale 1ns/1ps

// Compile with the 16-bit kernel and rtl/tg68k/tg68k.v.
module tb_tg68k_bus;
	reg clk = 0;
	always #5 clk = !clk;

	reg reset = 1;
	reg phi1 = 0;
	always @(posedge clk) phi1 <= !phi1;

	wire [31:0] addr;
	wire [15:0] dout;
	wire as_n, rw_n, uds_n, lds_n;
	reg [15:0] mem [0:1023];
	reg [2:0] wait_cycles = 0;
	wire fault_cycle = addr == 'h500;
	wire berr = !as_n && wait_cycles == 3 && fault_cycle;
	wire dtack_n = as_n || wait_cycles < 3 || fault_cycle;
	always @(posedge clk) begin
		if (as_n)
			wait_cycles <= 0;
		else if (wait_cycles < 3)
			wait_cycles <= wait_cycles + 1'b1;

		if (!dtack_n && !rw_n) begin
			if (!uds_n) mem[addr[10:1]][15:8] <= dout[15:8];
			if (!lds_n) mem[addr[10:1]][7:0] <= dout[7:0];
		end

		if (!as_n && rw_n && addr == 'h404)
			$fatal(1, "CLR.W issued a destination read");
		if (!as_n && addr == 'h1408)
			$fatal(1, "CPU issued the logical address on the physical bus");
	end

	tg68k cpu (
		.clk(clk), .reset(reset), .phi1(phi1), .phi2(!phi1), .cpu(2'b10),
		.dtack_n(dtack_n), .rw_n(rw_n), .as_n(as_n), .uds_n(uds_n), .lds_n(lds_n),
		.E_div(1'b1), .vpa_n(1'b1), .br_n(1'b1), .bgack_n(1'b1),
		.ipl(3'b111), .berr(berr), .din(mem[addr[10:1]]), .dout(dout), .addr(addr)
	);

	initial begin
		for (integer i = 0; i < 1024; i = i + 1)
			mem[i] = 0;
		mem[0] = 0; mem[1] = 'h0700;
		mem[2] = 0; mem[3] = 'h0100;
		mem[4] = 0; mem[5] = 'h0180;
		mem['h80] = 'h21fc; // MOVE.L #$12345678,$0400.W
		mem['h81] = 'h1234;
		mem['h82] = 'h5678;
		mem['h83] = 'h0400;
		mem['h84] = 'h4278; // CLR.W $0404.W
		mem['h85] = 'h0404;
		mem['h86] = 'h3038; // MOVE.W $0500.W,D0 (BERR)
		mem['h87] = 'h0500;
		mem['h88] = 'h31fc; // MOVE.W #$BEEF,$0406.W
		mem['h89] = 'hbeef;
		mem['h8a] = 'h0406;
		mem['h8b] = 'hf038; // PMOVE $0608.W,CRP
		mem['h8c] = 'h4c00;
		mem['h8d] = 'h0608;
		mem['h8e] = 'hf038; // PMOVE $0610.W,TC
		mem['h8f] = 'h4000;
		mem['h90] = 'h0610;
		mem['h91] = 'h31fc; // MOVE.W #$CAFE,$1408.W (mapped to $0408)
		mem['h92] = 'hcafe;
		mem['h93] = 'h1408;
		mem['h94] = 'h60fe; // BRA.S *
		mem['hc0] = 'h026f; // ANDI.W #$FEFF,10(SP): clear DF
		mem['hc1] = 'hfeff;
		mem['hc2] = 'h000a;
		mem['hc3] = 'h42af; // CLR.L 44(SP): supply zero DIB
		mem['hc4] = 'h002c;
		mem['hc5] = 'h4e73; // RTE
		mem['h200] = 'hffff;
		mem['h201] = 'hffff;
		mem['h202] = 'hffff;
		mem['h301] = 'h0001; // Page 0 maps to physical page 0.
		mem['h303] = 'h0001; // Page 1 also maps to physical page 0.
		mem['h304] = 'h7fff; mem['h305] = 'h0002; // CRP: short descriptors.
		mem['h306] = 0; mem['h307] = 'h0600;
		mem['h308] = 'h80cc; mem['h309] = 'h8000; // TC: 4 KiB pages, 8-bit index.

		repeat (8) @(negedge clk);
		reset = 0;
		repeat (3000) @(negedge clk);
		if ({mem['h200], mem['h201], mem['h202]} !== 48'h123456780000)
			$fatal(1, "Expected MOVE.L and CLR.W results, got %h %h %h",
			       mem['h200], mem['h201], mem['h202]);
		if (mem['h203] !== 16'hbeef)
			$fatal(1, "Format-B RTE failed to resume at the next instruction");
		if (mem['h204] !== 16'hcafe || (mem['h303] & 16'h0018) !== 16'h0018)
			$fatal(1, "PMMU translation or descriptor update failed: %h %h", mem['h204], mem['h303]);
		$display("PASS: reset, delayed DTACK, split longword, write-only CLR, Format-B RTE, PMMU");
		$finish;
	end
endmodule
