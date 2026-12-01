// tb_ariel.v - Ariel behind v8.v, hooked up as in lcii_machine.v: one
// register access per byte cycle, reads and writes.
// Run: iverilog -g2012 -o tb sim/v8/tb_ariel.v rtl/v8.v rtl/ariel_ramdac.sv && vvp tb

`timescale 1ns/1ps

module tb_ariel;
  reg clk = 0, c16 = 0, reset_n = 0;
  always #16 clk = !clk;
  always @(posedge clk) c16 <= !c16;

  reg  [31:0] addr = 0, dout = 0;
  reg         as_n = 1, rw_n = 1;
  reg   [1:0] siz = 0;
  wire [31:0] din;
  wire  [1:0] dsack_n;
  wire        berr;
  wire        dev_rw, dev_strobe, ariel_sel;
  wire [12:0] dev_addr;
  wire  [7:0] dev_wdata, ariel_rdata;
  reg   [7:0] pix = 0;
  wire [23:0] rgb;

  v8 dut (
    .clk(clk), .c16_en(c16), .reset_n(reset_n),
    .cpu_addr(addr), .cpu_as_n(as_n), .cpu_rw_n(rw_n), .cpu_fc(3'd5), .cpu_siz(siz),
    .cpu_dout(dout), .cpu_din(din), .dsack_n(dsack_n), .berr(berr), .ipl_n(),
    .mem_early(), .mem_req(), .mem_we(), .mem_addr(), .mem_be(), .mem_wdata(),
    .mem_rdata(32'h0), .mem_ack(1'b0),
    .vram_we(), .vram_waddr(), .vram_be(), .vram_wdata(),
    .via1_sel(), .scc_sel(), .scsi_sel(), .scsi_dack(), .asc_sel(), .swim_sel(),
    .ariel_sel(ariel_sel), .pvia_sel(), .dev_strobe(dev_strobe), .dev_addr(dev_addr),
    .dev_rw(dev_rw), .dev_wdata(dev_wdata),
    .dev_rdata(ariel_sel ? ariel_rdata : 8'h00), .scsi_drq(1'b0),
    .e_clk(), .c3m_en(),
    .simm_size(2'd0), .board_4m(1'b1), .cfg_we(1'b0), .cfg_wdata(8'h00), .overlay(),
    .via1_irq_n(1'b1), .pvia_irq_n(1'b1), .scc_irq_n(1'b1), .nmi_n(1'b1));

  ariel_ramdac ariel (
    .clk_sys(clk), .clk_pix(clk), .reset(!reset_n),
    .reg_addr(dev_addr[11:1]), .uds_n(dev_addr[0]), .lds_n(!dev_addr[0]),
    .data_in(dev_wdata), .data_out(ariel_rdata),
    .we(!dev_rw), .req(ariel_sel), .mem_latch(dev_rw || (dev_strobe && c16)), .cpu_as_n(!ariel_sel),
    .pixel_index(pix), .rgb_out(rgb), .ariel_written());

  integer errors = 0;
  reg [1:0] got_dsack;
  reg [7:0] got_b, r, g, b;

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

  localparam A = 32'h50F24000;

  initial begin
    repeat (4) @(posedge clk); reset_n = 1;
    repeat (300) @(posedge clk);                // the palette's init pass

    // entries 5 and 6, three writes each, the address auto-incrementing
    cyc(A + 0, 0, 8'h05);
    check("8-bit port", got_dsack == 2'b10);
    cyc(A + 1, 0, 8'h11); cyc(A + 1, 0, 8'h22); cyc(A + 1, 0, 8'h33);
    cyc(A + 1, 0, 8'h44); cyc(A + 1, 0, 8'h55); cyc(A + 1, 0, 8'h66);
    check("entry 5 = $112233", ariel.palette[5] == 24'h112233);
    check("entry 6 = $445566", ariel.palette[6] == 24'h445566);
    check("entry 7 untouched", ariel.palette[7] != 24'h445566);

    // read back: one advance per read
    cyc(A + 0, 0, 8'h05);
    cyc(A + 1, 1, 0); r = got_b;
    cyc(A + 1, 1, 0); g = got_b;
    cyc(A + 1, 1, 0); b = got_b;
    check("read entry 5", {r, g, b} == 24'h112233);
    cyc(A + 1, 1, 0); r = got_b;
    check("read wraps to entry 6", r == 8'h44);

    // a component rewrite keeps the rest of the entry
    cyc(A + 0, 0, 8'h06);
    cyc(A + 1, 0, 8'hAA);
    check("entry 6 = $AA5566", ariel.palette[6] == 24'hAA5566);

    cyc(A + 2, 0, 8'h5A); cyc(A + 2, 1, 0);
    check("control reads back", got_b == 8'h5A);
    cyc(A + 3, 0, 8'hC3); cyc(A + 3, 1, 0);
    check("key color reads back", got_b == 8'hC3);

    // the video lookup
    pix = 8'h05; @(posedge clk); @(posedge clk); #1;
    check("lookup entry 5", rgb == 24'h112233);

    if (errors == 0) $display("PASS"); else $display("%0d FAILED", errors);
    $finish;
  end
endmodule
