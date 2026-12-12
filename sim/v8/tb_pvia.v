// tb_pvia.v - the pseudo-VIA behind v8.v, hooked up as in lcii_machine.v:
// the config register drives the V8's RAM map, an interrupt reaches IPL 2.
// Run: iverilog -g2012 -o tb sim/v8/tb_pvia.v rtl/v8.v rtl/pseudovia.sv && vvp tb

`timescale 1ns/1ps

module tb_pvia;
  reg clk = 0, c16 = 0, reset_n = 0;
  always #16 clk = !clk;
  always @(posedge clk) c16 <= !c16;

  reg  [31:0] addr = 0, dout = 0;
  reg         as_n = 1, rw_n = 1;
  reg   [2:0] fc = 3'd5;
  reg   [1:0] siz = 0;
  wire [31:0] din;
  wire  [1:0] dsack_n;
  wire        berr;
  wire        mem_early, mem_req, mem_we;
  wire [24:0] mem_addr;
  wire  [3:0] mem_be;
  wire [31:0] mem_wdata;
  reg  [31:0] mem_rdata;
  reg         mem_ack = 0;
  wire        cfg_we, pvia_irq;
  wire  [7:0] cfg_wdata, pvia_rdata;
  wire  [2:0] ipl_n;
  wire        dev_rw;
  reg         asc_irq = 0;
  wire        overlay, dev_strobe;
  wire [12:0] dev_addr;
  wire  [7:0] dev_wdata;
  wire        via1_sel, pvia_sel, vram_we;

  v8 dut (
    .clk(clk), .c16_en(c16), .reset_n(reset_n),
    .cpu_addr(addr), .cpu_as_n(as_n), .cpu_rw_n(rw_n), .cpu_fc(fc), .cpu_siz(siz),
    .cpu_dout(dout), .cpu_din(din), .dsack_n(dsack_n), .berr(berr), .ipl_n(ipl_n),
    .mem_early(mem_early), .mem_req(mem_req), .mem_we(mem_we), .mem_addr(mem_addr),
    .mem_be(mem_be), .mem_wdata(mem_wdata), .mem_rdata(mem_rdata), .mem_ack(mem_ack),
    .vram_we(vram_we), .vram_waddr(), .vram_be(), .vram_wdata(),
    .via1_sel(via1_sel), .scc_sel(), .scsi_sel(), .scsi_dack(), .asc_sel(), .swim_sel(),
    .ariel_sel(), .pvia_sel(pvia_sel), .dev_strobe(dev_strobe), .dev_addr(dev_addr),
    .dev_rw(dev_rw), .dev_wdata(dev_wdata), .dev_rdata(pvia_sel ? pvia_rdata : 8'h5A), .scsi_drq(1'b0),
    .e_clk(), .c3m_en(),
    .simm_size(2'd0), .board_4m(1'b1), .cfg_we(cfg_we), .cfg_wdata(cfg_wdata), .overlay(overlay),
    .via1_irq_n(1'b1), .pvia_irq_n(!pvia_irq), .scc_irq_n(1'b1), .nmi_n(1'b1));

  pseudovia pvia (
    .clk_sys(clk), .reset(!reset_n), .soft_rst(1'b0), .cpu_reset(1'b0),
    .addr(dev_addr), .data_in(dev_wdata), .data_out(pvia_rdata),
    .we(!dev_rw), .req(pvia_sel && (dev_rw || (dev_strobe && c16))),
    .vblank_irq(1'b0), .slot_irq(1'b0), .asc_irq(asc_irq), .scsi_irq(1'b0), .scsi_drq(1'b0),
    .irq_out(pvia_irq), .ram_config(8'h00), .monitor_id(4'h6), .video_config(),
    .ram_config_out(cfg_wdata), .ram_configured(cfg_we));

  // SDRAM: 8M longwords, acknowledges 3 clk after the request, a level
  reg [31:0] sdram [0:32'h7FFFFF];
  reg  [2:0] lat = 0;
  integer i;
  always @(posedge clk) begin
    if (!mem_req) begin mem_ack <= 0; lat <= 0; end
    else if (!mem_ack) begin
      lat <= lat + 1'b1;
      if (lat == 3'd3) begin
        mem_ack <= 1;
        if (mem_we) begin
          for (i = 0; i < 4; i = i + 1)
            if (mem_be[i]) sdram[mem_addr[22:0]][8*i +: 8] <= mem_wdata[8*i +: 8];
        end else mem_rdata <= sdram[mem_addr[22:0]];
      end
    end
  end

  integer errors = 0, clocks;
  reg [1:0] got_dsack;
  reg       got_berr;
  reg [31:0] got_din;

  // to just before a c16_en edge
  task step; begin @(negedge clk); while (!c16) @(negedge clk); end endtask

  // one 68030 cycle: AS* at S1, then wait for DSACK* or BERR on C16M
  task cyc(input [31:0] ad, input rd, input [1:0] sz, input [31:0] wd);
    begin
      step; addr = ad; rw_n = rd; siz = sz; dout = wd;
      step; as_n = 0; clocks = 0;
      while (dsack_n == 2'b11 && !berr) begin step; clocks = clocks + 1; end
      got_dsack = dsack_n; got_berr = berr;
      step; got_din = din;
      as_n = 1;
      step;
    end
  endtask

  task check(input [255:0] what, input cond);
    if (!cond) begin errors = errors + 1; $display("FAIL %0s", what); end
  endtask

  initial begin
    for (i = 0; i < 32'h800000; i = i + 1) sdram[i] = 32'h0;
    for (i = 0; i < 32'h20000; i = i + 1) sdram[32'h600000 + i] = 32'hA0000000 + i;   // ROM at 24 MB
    repeat (4) @(posedge clk); reset_n = 1;

    cyc(32'h40A00004, 1, 2'b00, 0);
    check("overlay cleared", !overlay);
    cyc(32'h50F26001, 1, 2'b01, 0);
    check("$01 reads the unwritten config | 4", got_dsack == 2'b10 && got_din[31:24] == 8'h04);
    cyc(32'h00000000, 1, 2'b10, 0);
    check("$C0 map: nothing at 0", got_din[31:16] == 16'hFFFF);
    cyc(32'h50F26001, 0, 2'b01, 32'h00000000);
    check("$01 write sets the V8's config", cfg_we && dut.cfg == 8'h00);
    cyc(32'h00000000, 0, 2'b10, 32'h12341234);
    cyc(32'h00000000, 1, 2'b10, 0);
    check("RAM at 0 after the write", got_din[31:16] == 16'h1234);
    cyc(32'h50F26001, 0, 2'b01, 32'h20202020);
    cyc(32'h50F26001, 1, 2'b01, 0);
    check("$01 reads back | 4", got_din[31:24] == 8'h24 && dut.cfg == 8'h20);
    cyc(32'h50F26013, 0, 2'b01, 32'h90909090);
    cyc(32'h50F26013, 1, 2'b01, 0);
    check("IER reads $10", got_din[31:24] == 8'h10);
    step; asc_irq = 1; step; step; asc_irq = 0; step; step;
    check("ASC edge: IRQ at IPL 2", pvia_irq && ipl_n == 3'b101);
    cyc(32'h50F26003, 1, 2'b01, 0);
    check("IFR reads $90", got_din[31:24] == 8'h90);
    cyc(32'h50F26003, 0, 2'b01, 32'h10101010);
    step; step;
    check("W1C clears the IRQ", !pvia_irq && ipl_n == 3'b111);
    cyc(32'h50F26010, 0, 2'b01, 32'h02020202);
    cyc(32'h50F26010, 1, 2'b01, 0);
    check("$10 reads the monitor and depth", got_din[31:24] == {1'b0, 4'h6, 3'd2});
    if (errors == 0) $display("PASS"); else $display("%0d FAILED", errors);
    $finish;
  end
endmodule
