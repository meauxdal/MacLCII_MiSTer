// tb_asc.v - the ASC behind v8.v, hooked up as in lcii_machine.v, its
// interrupt through the pseudo-VIA to IPL 2.
// Run: iverilog -g2012 -o tb sim/v8/tb_asc.v rtl/v8.v rtl/v8_asc.sv rtl/pseudovia.sv && vvp tb

`timescale 1ns/1ps

module tb_asc;
  reg clk = 0, c16 = 0, reset_n = 0;
  always #16 clk = !clk;
  always @(posedge clk) c16 <= !c16;

  reg  [31:0] addr = 0, dout = 0;
  reg         as_n = 1, rw_n = 1;
  reg   [1:0] siz = 0;
  wire [31:0] din;
  wire  [1:0] dsack_n;
  wire        berr;
  wire  [2:0] ipl_n;
  wire        dev_rw, dev_strobe, asc_sel, pvia_sel, pvia_irq, asc_irq, cfg_we;
  wire [12:0] dev_addr;
  wire  [7:0] dev_wdata, asc_rdata, pvia_rdata, cfg_wdata;
  wire signed [15:0] sample;

  v8 dut (
    .clk(clk), .c16_en(c16), .reset_n(reset_n),
    .cpu_addr(addr), .cpu_as_n(as_n), .cpu_rw_n(rw_n), .cpu_fc(3'd5), .cpu_siz(siz),
    .cpu_dout(dout), .cpu_din(din), .dsack_n(dsack_n), .berr(berr), .ipl_n(ipl_n),
    .mem_early(), .mem_req(), .mem_we(), .mem_addr(), .mem_be(), .mem_wdata(),
    .mem_rdata(32'h0), .mem_ack(1'b0),
    .vram_we(), .vram_waddr(), .vram_be(), .vram_wdata(),
    .via1_sel(), .scc_sel(), .scsi_sel(), .scsi_dack(), .asc_sel(asc_sel), .swim_sel(),
    .ariel_sel(), .pvia_sel(pvia_sel), .dev_strobe(dev_strobe), .dev_addr(dev_addr),
    .dev_rw(dev_rw), .dev_wdata(dev_wdata),
    .dev_rdata(pvia_sel ? pvia_rdata : asc_sel ? asc_rdata : 8'h00), .scsi_drq(1'b0),
    .e_clk(), .c3m_en(),
    .simm_size(2'd0), .board_4m(1'b1), .cfg_we(cfg_we), .cfg_wdata(cfg_wdata), .overlay(),
    .via1_irq_n(1'b1), .pvia_irq_n(!pvia_irq), .scc_irq_n(1'b1), .nmi_n(1'b1));

  v8_asc asc (
    .clk(clk), .reset(!reset_n),
    .cs(asc_sel), .addr(dev_addr[11:0]), .data_in(dev_wdata), .data_out(asc_rdata),
    .we(dev_strobe && c16 && !dev_rw), .rd(dev_rw),
    .sample(sample), .irq(asc_irq));

  pseudovia pvia (
    .clk_sys(clk), .reset(!reset_n), .soft_rst(1'b0), .cpu_reset(1'b0),
    .addr(dev_addr), .data_in(dev_wdata), .data_out(pvia_rdata),
    .we(!dev_rw), .req(pvia_sel && (dev_rw || (dev_strobe && c16))),
    .vblank_irq(1'b0), .slot_irq(1'b0), .asc_irq(asc_irq), .scsi_irq(1'b0), .scsi_drq(1'b0),
    .irq_out(pvia_irq), .ram_config(8'h00), .monitor_id(4'h6), .video_config(),
    .ram_config_out(cfg_wdata), .ram_configured(cfg_we));

  integer errors = 0, n;
  reg [1:0] got_dsack;
  reg [7:0] got_b;

  task step; begin @(negedge clk); while (!c16) @(negedge clk); end endtask

  // one byte cycle on D31-D24
  task cyc(input [31:0] ad, input rd, input [7:0] wd);
    begin
      step; addr = ad; rw_n = rd; siz = 2'b01; dout = {4{wd}};
      step; as_n = 0;
      while (dsack_n == 2'b11 && !berr) step;
      got_dsack = dsack_n;
      step; got_b = din[31:24];
      as_n = 1;
      step;
    end
  endtask

  task check(input [255:0] what, input cond);
    if (!cond) begin errors = errors + 1; $display("FAIL %0s", what); end
  endtask

  task wait_pop; begin @(posedge clk); while (asc.div != 0) @(posedge clk); @(posedge clk); end endtask

  initial begin
    repeat (4) @(posedge clk); reset_n = 1;

    cyc(32'h50F14800, 1, 0);
    check("VERSION $E8, 8-bit port", got_dsack == 2'b10 && got_b == 8'hE8);
    cyc(32'h50F14801, 1, 0);
    check("MODE reads 1", got_b == 8'h01);
    cyc(32'h50F14807, 1, 0);
    check("CLOCK reads 0", got_b == 8'h00);
    cyc(32'h50F14804, 1, 0);
    check("idle FIFOSTAT $03", got_b == 8'h03);
    cyc(32'h50F14806, 0, 8'h5C);
    cyc(32'h50F14806, 1, 0);
    check("VOLUME reads back", got_b == 8'h5C);

    // one push per byte cycle
    for (n = 0; n < 600; n = n + 1) cyc(32'h50F14000 + n, 0, 8'h80);
    check("600 bytes, 600 pushes", asc.wptr == 10'd600);
    cyc(32'h50F14804, 1, 0);
    check("over half: FIFOSTAT $00", got_b == 8'h00);
    cyc(32'h50F14400, 0, 8'h80);
    check("FIFO B ignored", asc.wptr == 10'd600);
    while (asc.count < 11'd1023) cyc(32'h50F14000, 0, 8'h80);
    cyc(32'h50F14804, 1, 0);
    check("full: FIFOSTAT $02", got_b == 8'h02);

    cyc(32'h50F14803, 0, 8'h80);
    check("FIFOMODE bit 7 clears", asc.count == 0);

    // a byte into the empty FIFO plays at the next sample
    cyc(32'h50F14000, 0, 8'hC0);
    wait_pop;
    check("sample $C0 -> $4000", sample == 16'sh4000 && asc.count == 0);

    // the half-empty IRQ, unmasked in the pseudo-VIA, reaches IPL 2
    cyc(32'h50F26013, 0, 8'h90);
    wait_pop; step; step;
    check("ASC IRQ at IPL 2", asc_irq && pvia_irq && ipl_n == 3'b101);
    cyc(32'h50F14804, 1, 0);
    check("FIFOSTAT read clears the ASC's IRQ", !asc_irq);
    cyc(32'h50F26003, 0, 8'h10);
    step; step;
    check("W1C clears the pseudo-VIA's", !pvia_irq && ipl_n == 3'b111);

    if (errors == 0) $display("PASS"); else $display("%0d FAILED", errors);
    $finish;
  end
endmodule
