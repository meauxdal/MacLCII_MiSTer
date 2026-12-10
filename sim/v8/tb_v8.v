// tb_v8.v - v8.v against the LC II port map: sizes, lanes, the overlay,
// the RAM config register, the bus-error timeout.
// Run: iverilog -g2012 -o tb sim/v8/tb_v8.v rtl/v8.v && vvp tb

`timescale 1ns/1ps

module tb_v8;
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
  reg         cfg_we = 0;
  reg   [7:0] cfg_wdata = 0;
  wire        overlay, dev_strobe;
  wire [12:0] dev_addr;
  wire  [7:0] dev_wdata;
  wire        via1_sel, pvia_sel, vram_we;
  wire        scsi_sel, scsi_dack;
  reg         scsi_drq = 0;

  v8 dut (
    .clk(clk), .c16_en(c16), .reset_n(reset_n),
    .cpu_addr(addr), .cpu_as_n(as_n), .cpu_rw_n(rw_n), .cpu_fc(fc), .cpu_siz(siz),
    .cpu_dout(dout), .cpu_din(din), .dsack_n(dsack_n), .berr(berr), .ipl_n(),
    .mem_early(mem_early), .mem_req(mem_req), .mem_we(mem_we), .mem_addr(mem_addr),
    .mem_be(mem_be), .mem_wdata(mem_wdata), .mem_rdata(mem_rdata), .mem_ack(mem_ack),
    .vram_we(vram_we), .vram_waddr(), .vram_be(), .vram_wdata(),
    .via1_sel(via1_sel), .scc_sel(), .scsi_sel(scsi_sel), .scsi_dack(scsi_dack), .asc_sel(), .swim_sel(),
    .ariel_sel(), .pvia_sel(pvia_sel), .dev_strobe(dev_strobe), .dev_addr(dev_addr),
    .dev_rw(), .dev_wdata(dev_wdata), .dev_rdata(8'h5A), .scsi_drq(scsi_drq),
    .e_clk(), .c3m_en(),
    .simm_size(2'd0), .board_4m(1'b1), .cfg_we(cfg_we), .cfg_wdata(cfg_wdata), .overlay(overlay),
    .via1_irq_n(1'b1), .pvia_irq_n(1'b1), .scc_irq_n(1'b1), .nmi_n(1'b1));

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
  reg [1:0] got_scsi_select;

  // to just before a c16_en edge
  task step; begin @(negedge clk); while (!c16) @(negedge clk); end endtask

  // one 68030 cycle: AS* at S1, then wait for DSACK* or BERR on C16M
  task cyc(input [31:0] ad, input rd, input [1:0] sz, input [31:0] wd);
    begin
      step; addr = ad; rw_n = rd; siz = sz; dout = wd;
      step; as_n = 0; clocks = 0;
      while (dsack_n == 2'b11 && !berr) begin step; clocks = clocks + 1; end
      got_dsack = dsack_n; got_berr = berr;
      got_scsi_select = {scsi_sel, scsi_dack};
      step; got_din = din;
      as_n = 1;
      step;
    end
  endtask

  task check(input string what, input cond);
    if (!cond) begin errors = errors + 1; $display("FAIL %0s", what); end
  endtask

  initial begin
    for (i = 0; i < 32'h800000; i = i + 1) sdram[i] = 32'h0;
    for (i = 0; i < 32'h20000; i = i + 1) sdram[32'h600000 + i] = 32'hA0000000 + i;   // ROM at 24 MB
    repeat (4) @(posedge clk); reset_n = 1;

    // the reset vector through the overlay: ROM long 0, a 32-bit port
    cyc(32'h00000000, 1, 2'b00, 0);
    check("overlay ROM long", got_dsack == 2'b00 && got_din == 32'hA0000000 && overlay);
    cyc(32'h40A00004, 1, 2'b00, 0);
    check("ROM at $40A00004", got_dsack == 2'b00 && got_din == 32'hA0000001);
    check("overlay cleared", !overlay);

    // $C0 with no SIMM: bank B only at $800000 (MAME)
    cyc(32'h00001000, 1, 2'b10, 0);
    check("$C0, no SIMM: nothing at 0", got_din[31:16] == 16'hFFFF);
    // config $00: bank B at 0 (4 MB) and $800000; a 16-bit port
    cfg_wdata = 8'h00; cfg_we = 1; @(negedge clk); cfg_we = 0;
    cyc(32'h00001000, 0, 2'b00, 32'h11223344);
    check("RAM long write is 16-bit", got_dsack == 2'b01);
    cyc(32'h00001002, 0, 2'b10, 32'h55665566);
    cyc(32'h00001000, 1, 2'b00, 0);
    check("RAM word read", got_dsack == 2'b01 && got_din[31:16] == 16'h1122);
    cyc(32'h00001002, 1, 2'b10, 0);
    check("RAM second word", got_din[31:16] == 16'h5566);
    cyc(32'h00801001, 1, 2'b01, 0);
    check("$800000 mirrors bank B; odd byte on D23-16", got_din[23:16] == 8'h22);
    cyc(32'h00001003, 0, 2'b01, 32'h77777777);
    cyc(32'h00001002, 1, 2'b10, 0);
    check("odd byte write lane", got_din[31:16] == 16'h5577);

    // config bit 5: bank B limited to 2 MB, $200000 unpopulated reads ones
    cfg_wdata = 8'h20; cfg_we = 1; @(negedge clk); cfg_we = 0;
    cyc(32'h00200000, 1, 2'b10, 0);
    check("unpopulated RAM reads ones", got_dsack == 2'b01 && got_din[31:16] == 16'hFFFF);

    // VIA1: 8-bit, E-synchronous
    cyc(32'h50F00000, 1, 2'b01, 0);
    check("VIA1 8-bit", got_dsack == 2'b10 && got_din[31:24] == 8'h5A);
    $display("VIA1 read: %0d clocks", clocks);
    cyc(32'h50F26000, 1, 2'b01, 0);
    check("pseudo-VIA 8-bit", got_dsack == 2'b10);

    // Each DMA alias only decodes its documented transfer direction.
    cyc(32'h50F10060, 1, 2'b01, 0);
    check("53C80 input register PIO", got_dsack == 2'b10 && got_scsi_select == 2'b10);
    cyc(32'h50F10200, 1, 2'b01, 0);
    check("DMA write alias read is PIO", got_dsack == 2'b10 && got_scsi_select == 2'b10);
    cyc(32'h50F10260, 0, 2'b01, 0);
    check("DMA read alias write is PIO", got_dsack == 2'b10 && got_scsi_select == 2'b10);
    fork
      cyc(32'h50F10260, 1, 2'b01, 0);
      begin
        wait (!as_n);
        repeat (4) begin
          step;
          check("DMA read waits for DRQ", !scsi_sel && !scsi_dack && !dev_strobe && dsack_n == 2'b11);
        end
        scsi_drq = 1;
      end
    join
    check("DMA read alias asserts only DACK", got_dsack == 2'b10 && got_scsi_select == 2'b01 &&
                                             got_din[31:24] == 8'h5A);
    cyc(32'h50F10200, 0, 2'b01, 32'hA5000000);
    check("DMA write alias asserts only DACK", got_dsack == 2'b10 && got_scsi_select == 2'b01);
    scsi_drq = 0;
    cyc(32'h50F10200, 0, 2'b01, 0);
    check("DMA write without DRQ times out", got_berr && got_scsi_select == 2'b00);

    // VRAM: 16-bit, mirrored write strobe
    cyc(32'h50F40000, 0, 2'b10, 32'hBEEFBEEF);
    check("VRAM 16-bit", got_dsack == 2'b01);

    // nothing there: PDS space, an empty I/O window, CPU space
    cyc(32'hFE000000, 1, 2'b00, 0);
    check("PDS bus error", got_berr);
    $display("timeout: %0d clocks", clocks);
    cyc(32'h50F02000, 1, 2'b01, 0);
    check("empty window bus error", got_berr);
    fc = 3'd7;
    cyc(32'h00022000, 1, 2'b00, 0);
    check("FPU absent bus error", got_berr);

    if (errors != 0) $fatal(1, "%0d FAILED", errors);
    $display("PASS");
    $finish;
  end
endmodule
