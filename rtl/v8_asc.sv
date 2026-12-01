// v8_asc.sv - the V8's ASC (MAME asc_v8_device): mono, FIFO A only, version
// $E8.  FIFO B writes and the MODE, CONTROL, WTCONTROL and CLOCK registers
// do nothing; their reads are hardwired.  FIFO bytes are offset binary.
//
// The window is 4 KB: FIFO A at $000-$3FF, FIFO B at $400-$7FF, the
// registers at $800-$80F.  The V8 port is 8 bits wide, so every byte is a
// device cycle of its own.
//
// The sample clock is C15M / 704 (22254.5 Hz), SAMPLE_DIV clk periods.

module v8_asc #(
	parameter SAMPLE_DIV = 1408          // clk = 31.3344 MHz
) (
	input             clk,
	input             reset,

	input             cs,
	input      [11:0] addr,
	input       [7:0] data_in,
	output reg  [7:0] data_out,
	input             we,                // one clk per write
	input             rd,                // level, through a read cycle

	output reg signed [15:0] sample,
	output reg        irq
);

	(* ramstyle = "M10K,no_rw_check" *) reg [7:0] fifo_a [0:1023];
	reg  [7:0] fifo_a_q, fifo_a_fwd;
	reg        fifo_a_fwd_v;
	reg  [9:0] wptr, rptr;
	reg [10:0] count;                    // 0..1024
	reg [10:0] div;
	reg  [7:0] regs [6:15];              // VOLUME and up; 7 and 8 read 0

	wire is_reg     = (addr[11:4] == 8'h80);
	wire fifo_write = cs && we && (addr < 12'h400);
	wire reg_write  = cs && we && is_reg;
	wire stat_read  = cs && rd && is_reg && (addr[3:0] == 4'h4);
	wire fifo_clear = reg_write && (addr[3:0] == 4'h3) && data_in[7];

	wire pop_tick = (div == SAMPLE_DIV - 1);
	wire pop      = pop_tick && (count != 0);
	wire push     = fifo_write && (count < 11'd1024) && !fifo_clear;

	// A write into an empty FIFO lands on the read slot: forward it for a
	// pop on the next clock.
	wire [7:0] head = fifo_a_fwd_v ? fifo_a_fwd : fifo_a_q;
	always @(posedge clk) begin
		if (push && !reset) fifo_a[wptr] <= data_in;
		fifo_a_q     <= fifo_a[rptr];
		fifo_a_fwd_v <= push && (count == 0);
		if (push && (count == 0)) fifo_a_fwd <= data_in;
	end

	// bit 0 half empty, bit 1 empty or full (the ROM's FIFO test fills it
	// and waits for full)
	integer i;
	wire [7:0] fifo_stat = {6'b0, (count == 0) || (count >= 11'd1023), (count < 11'd512)};

	always @(posedge clk) begin
		if (reset) begin
			wptr <= 0; rptr <= 0; count <= 0; div <= 0;
			sample <= 0; irq <= 0;
			for (i = 6; i < 16; i = i + 1) regs[i] <= 8'h00;
		end else begin
			// an empty FIFO holds the last sample
			if (pop_tick) begin
				div <= 0;
				if (count != 0) sample <= {~head[7], head[6:0], 8'h00};
			end else
				div <= div + 1'b1;

			if (fifo_clear) begin
				wptr <= 0; rptr <= 0; count <= 0;
			end else begin
				if (push) wptr <= wptr + 1'b1;
				if (pop)  rptr <= rptr + 1'b1;
				case ({push, pop})
					2'b10: count <= count + 1'b1;
					2'b01: count <= count - 1'b1;
					default: ;
				endcase
			end

			if (reg_write && (addr[3:0] == 4'h6 || addr[3:0] >= 4'h9))
				regs[addr[3:0]] <= data_in;

			// Half-empty IRQ, raised once per sample (MAME's stream update)
			// and cleared by a FIFOSTAT read until the next one.
			if (stat_read)
				irq <= 1'b0;
			else if (pop_tick && (count < 11'd512))
				irq <= 1'b1;
		end
	end

	always @(*) begin
		data_out = 8'h00;
		if (is_reg)
			case (addr[3:0])
				4'h0: data_out = 8'hE8;
				4'h1, 4'h2, 4'h3: data_out = 8'h01;
				4'h4: data_out = fifo_stat;
				4'h5, 4'h7, 4'h8: data_out = 8'h00;
				default: data_out = regs[addr[3:0]];
			endcase
	end

endmodule
