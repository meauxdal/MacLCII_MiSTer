// v8.v - the LC II's V8 (343S0116): address decode, the bus acknowledge,
// the RAM, VRAM and ROM ports, the E and SCC clocks, the bus-error
// timeout and the interrupt encoder.
//
// The cycle machine is the SE/30 GLUE's (se30_glue.v), on the V8's map and
// ports.  The V8's timings are undocumented here (no LC Developer Note);
// where a number is GLUE's, borrowed, it is marked OPEN.
//
// THE BUS (schematic 051-0021 sheets 2-10)
//   The V8 sees A31, A23-A0, FC, SIZ, AS* and R/W*.  Ports:
//     ROM          32-bit, DSACK 00, D31-D0
//     RAM, VRAM    16-bit, DSACK 01, D31-D16 (the 74LS245s)
//     I/O          8-bit, DSACK 10, D31-D24: VIA1, pseudo-VIA, ASC, Ariel
//                  (V8 internal); 85C80 SCC and SCSI; SWIM
//   AVEC is grounded: interrupt acknowledges never reach here (tg68k.v
//   answers them).  A cycle nothing answers - A31 = 1 with no PDS card,
//   CPU space (no FPU), an empty window - times out with BERR.
//
// THE MAP (A31 = 0; MAME maclc.cpp, v8.cpp)
//   $000000-$9FFFFF  RAM (the config register; below), or the ROM while
//                    the overlay is on
//   $A00000-$AFFFFF  ROM; a read clears the overlay
//   $F00000-$F3FFFF  I/O, window A17-A13: 00 VIA1, 02 SCC, 03 SCSI
//                    handshake, 08 SCSI, 09 SCSI DMA, 0A ASC, 0B SWIM,
//                    12 Ariel, 13 pseudo-VIA
//   $F40000-$FBFFFF  VRAM
//
// RAM (MAME v8.cpp ram_size): bank B (soldered, 4 MB on the LC II) always
//   appears at $800000-$9FFFFF (its first 2 MB).  The config register
//   (pseudo-VIA $01) places the rest: bits 7-6 the SIMM size (0, 2, 4,
//   8 MB) - the SIMM at 0, bank B after it unless 8 MB; bit 5 limits bank
//   B to 2 MB.  Clearing the overlay sets the register to $C0.
//
// THE MEMORY PORT: one 32-bit SDRAM access per cycle, longword address
//   (byte offsets): bank B at 0, the SIMM at 4 MB, VRAM at 12 MB, ROM at
//   24 MB (the floppy images sit at 16 and 18 MB).  A 16-bit port's word
//   is one half of the long (A1), on both halves of the write data.

`timescale 1ns/1ps

module v8 (
  input         clk,
  input         c16_en,                // one clk per C16M period (15.6672 MHz)
  input         reset_n,

  // CPU: the 68030's bus
  input  [31:0] cpu_addr,
  input         cpu_as_n,
  input         cpu_rw_n,              // 1 = read
  input   [2:0] cpu_fc,
  input   [1:0] cpu_siz,               // bytes remaining, 00 = four
  input  [31:0] cpu_dout,              // lane 0 = D31:24
  output [31:0] cpu_din,
  output  [1:0] dsack_n,               // {DSACK1*, DSACK0*}
  output        berr,
  output  [2:0] ipl_n,

  // the memory port, to the SDRAM controller
  output        mem_early,             // RAM, VRAM or ROM: decode without AS*
  output        mem_req,
  output        mem_we,
  output [24:0] mem_addr,              // longword address
  output  [3:0] mem_be,                // bit 3 = D31:24
  output [31:0] mem_wdata,
  input  [31:0] mem_rdata,
  input         mem_ack,

  // VRAM writes, for the video's scanout copy: one clk per write
  output        vram_we,
  output [17:0] vram_waddr,            // word offset in VRAM
  output  [1:0] vram_be,
  output [15:0] vram_wdata,

  // 8-bit devices, on D31-D24
  output        via1_sel,
  output        scc_sel,
  output        scsi_sel,              // $F10000: the 53C80's registers
  output        scsi_dack,             // DMA window or pseudo-DMA register alias
  output        asc_sel,
  output        swim_sel,
  output        ariel_sel,
  output        pvia_sel,
  output reg    dev_strobe,            // one c16 clock: latch (write) or present (read)
  output [12:0] dev_addr,
  output        dev_rw,                // 1 = read
  output  [7:0] dev_wdata,
  input   [7:0] dev_rdata,
  input         scsi_drq,
  output        e_clk,                 // 783.36 kHz, VIA1's
  output reg    c3m_en,                // 3.672 MHz average: the 85C80's PCLK

  // RAM configuration
  input   [1:0] simm_size,             // installed SIMM: 0 none, 1 2 MB, 2 4 MB, 3 8 MB
  input         board_4m,              // bank B is 4 MB (the LC II)
  input         cfg_we,                // pseudo-VIA config register write
  input   [7:0] cfg_wdata,
  output        overlay,

  // interrupts
  input         via1_irq_n,
  input         pvia_irq_n,
  input         scc_irq_n,
  input         nmi_n
);

  localparam SCC_HOLD   = 6'd33;       // OPEN (GLUE's): 2.2 us between SCC selects
  localparam REF_PERIOD = 8'd244;      // OPEN (GLUE's): 15.6 us
  localparam REF_WINDOW = 8'd4;
  localparam BERR_TIME  = 10'd511;     // OPEN: C16M clocks, about 33 us

  // ------------------------------------------------------------- decode
  wire [23:0] a      = cpu_addr[23:0];
  wire        fc7    = (cpu_fc == 3'd7);
  wire        v8_sp  = !fc7 && !cpu_addr[31];
  wire        lo     = v8_sp && (a[23:20] <= 4'h9);
  wire        d_rom  = (v8_sp && a[23:20] == 4'hA) || (lo && overlay);
  wire        d_ram  = lo && !overlay;
  wire        d_vram = v8_sp && (a[23:18] >= 6'h3D) && (a[23:18] <= 6'h3E);
  wire        d_io   = v8_sp && (a[23:18] == 6'h3C);
  wire  [4:0] win    = a[17:13];
  wire        d_via1 = d_io && (win == 5'h00);
  wire        d_scc  = d_io && (win == 5'h02);
  wire        d_hs   = d_io && (win == 5'h03);
  wire        d_scsi_win = d_io && (win == 5'h08);
  // The register window also has a DMA alias for input-register reads
  // and output-register writes, as in MAME's maclc SCSI wrapper.
  wire        d_scsi_alias = d_scsi_win &&
                            (cpu_rw_n ? a[12:1] == 12'h130 : a[12:1] == 12'h100);
  wire        d_scsi = d_scsi_win && !d_scsi_alias;
  wire        d_scsi_wait = d_hs || d_scsi_alias;
  wire        d_dma  = d_io && (win == 5'h09);
  wire        d_asc  = d_io && (win == 5'h0A);
  wire        d_swim = d_io && (win == 5'h0B);
  wire        d_ari  = d_io && (win == 5'h12);
  wire        d_pvia = d_io && (win == 5'h13);
  wire        d_w16  = d_ram || d_vram;
  wire        d_mem  = d_rom || d_w16;
  wire        d_dev  = d_via1 || d_scc || d_scsi_win || d_hs || d_dma || d_asc || d_swim || d_ari || d_pvia;

  // ------------------------------------------------------------ RAM map
  reg   [7:0] cfg;
  wire  [3:0] simm_mb  = (simm_size == 2'd0) ? 4'd0 : (simm_size == 2'd1) ? 4'd2 :
                         (simm_size == 2'd2) ? 4'd4 : 4'd8;
  wire  [3:0] cfg_mb   = (cfg[7:6] == 2'd0) ? 4'd0 : (cfg[7:6] == 2'd1) ? 4'd2 :
                         (cfg[7:6] == 2'd2) ? 4'd4 : 4'd8;
  wire        simm_on  = (simm_size != 2'd0) && (cfg[7:6] != 2'd0);
  wire  [3:0] mb_loc   = simm_on ? cfg_mb : 4'd0;
  wire  [3:0] mb_mb    = (cfg[5] || !board_4m) ? 4'd2 : 4'd4;
  wire  [3:0] a_mb     = a[23:20];                         // whole megabytes
  wire        in_high  = (a_mb >= 4'd8);
  wire        in_board = (cfg[7:6] != 2'd3) && (a_mb >= mb_loc) && (a_mb < mb_loc + mb_mb);
  wire        in_simm  = simm_on && (a_mb < simm_mb);
  wire  [3:0] b_off_mb = in_high ? (a_mb - 4'd8) : (a_mb - mb_loc);
  wire [21:0] b_off    = {b_off_mb[1:0], a[19:0]};
  wire        ram_hit  = in_high || in_board || in_simm;

  // byte addresses in SDRAM
  wire [24:0] p_board  = {3'b000, b_off};
  wire [24:0] p_simm   = 25'h0400000 + {2'b00, a[22:0]};
  wire [24:0] p_vram   = 25'h0C00000 + {6'b0, a[18:0] - 19'h40000};
  wire [24:0] p_rom    = 25'h1800000 + {6'b0, a[18:0]};
  wire [24:0] phys     = d_rom ? p_rom : d_vram ? p_vram :
                         (in_high || in_board) ? p_board : p_simm;

  // 16-bit port: the word's lanes (UM Table 7-6), A0 = 0 on D31-D24
  wire  [1:0] be16  = {!a[0], a[0] || (cpu_siz != 2'b01)};
  // 32-bit port: lanes A1A0 to the end of SIZ or of the long (Table 7-7)
  wire  [2:0] siz_n = (cpu_siz == 2'b00) ? 3'd4 : {1'b0, cpu_siz};
  wire  [2:0] a10   = {1'b0, a[1:0]};
  wire  [3:0] be32  = { (a10 == 3'd0),
                        (a10 <= 3'd1) && (a10 + siz_n > 3'd1),
                        (a10 <= 3'd2) && (a10 + siz_n > 3'd2),
                        (a10 + siz_n > 3'd3) };

  // ------------------------------------------------------------ the cycle
  reg        active, done, mem_done;
  reg  [1:0] dcnt;
  reg [31:0] din_r;
  reg  [7:0] dev_q;
  reg  [5:0] scc_hold;
  reg  [9:0] to_cnt;
  reg        berr_r;

  // E (GLUE's, plan 4.4 there): a 20-clock reference, the rise taken early
  // and the high phase cut to four clocks for a VIA1 access
  reg  [4:0] eref;
  reg        e_r, rose, via_armed;
  reg  [3:0] eph;
  assign e_clk = e_r;
  wire via_pending = !cpu_as_n && d_via1 && !done;
  wire e_rise    = !e_r && !rose && (eph >= 4'd3) && (via_pending || eref >= 5'd9);
  wire e_fall    =  e_r && (via_armed ? (eph == 4'd3) : ((eref == 5'd19) || (via_pending && eph >= 4'd3)));
  wire e_strobe  =  e_r && via_armed && (eph == 4'd2);
  wire e_capture =  e_r && via_armed && (eph == 4'd3);

  // device cycles: strobe on clock cap-1, capture and acknowledge on cap
  wire [1:0] cap = (d_asc && cpu_rw_n) ? 2'd2 : 2'd1;          // OPEN (GLUE's ASC)
  wire dc_adv = !cpu_as_n && (!d_scsi_wait || dcnt != 0 || scsi_drq);
  wire fixed_port = d_hs || d_scsi_win || d_dma || d_asc || d_swim || d_ari || d_pvia;
  wire scc_go  = d_scc && (dcnt == 0) && (scc_hold == 0);
  wire capture = active && ( (fixed_port && dcnt == cap && dc_adv)
                          || (d_scc && dcnt == 2'd2)
                          || (d_via1 && e_capture) );

  // memory: the request goes out with AS*, once; an unpopulated RAM
  // address and a ROM write are answered here (OPEN: what the V8 does)
  reg  [7:0] refcnt;
  wire ref_busy  = d_w16 && (refcnt < REF_WINDOW);
  wire mem_local = (d_ram && !ram_hit) || (d_rom && !cpu_rw_n);
  assign mem_req   = !cpu_as_n && d_mem && !mem_local && !mem_done && !ref_busy;
  assign mem_early = d_mem;
  wire   m_ack     = mem_ack || (active && mem_local);

  always @(posedge clk or negedge reset_n)
    if (!reset_n) begin
      active <= 0; done <= 0; mem_done <= 0; dcnt <= 0;
      din_r <= 0; dev_q <= 0; dev_strobe <= 0; scc_hold <= 0;
    end else if (c16_en) begin
      dev_strobe <= 0;
      if (scc_hold != 0) scc_hold <= scc_hold - 1'b1;

      if (!active) begin
        if (!cpu_as_n) begin
          active <= 1; done <= 0; mem_done <= 0; dcnt <= 0;
          if (scc_go) begin dev_strobe <= 1; dcnt <= 1; end
          if (fixed_port && dc_adv) begin dcnt <= 1; if (cap == 2'd1) dev_strobe <= 1; end
        end
      end else if (cpu_as_n) begin
        active <= 0; done <= 0; mem_done <= 0; dcnt <= 0;
        if (d_scc) scc_hold <= SCC_HOLD;
      end else if (!done) begin
        if (d_mem && m_ack) begin
          mem_done <= 1; done <= 1;
          din_r <= mem_local ? 32'hFFFFFFFF :
                   d_rom ? mem_rdata :
                   phys[1] ? {mem_rdata[15:0], mem_rdata[15:0]} : {mem_rdata[31:16], mem_rdata[31:16]};
        end
        if (d_dev) begin
          if (d_scc) begin
            if (scc_go) begin dev_strobe <= 1; dcnt <= 1; end
            else if (dcnt != 0 && dcnt != 2'd3) dcnt <= dcnt + 1'b1;
          end else begin
            if (dc_adv && dcnt != 2'd3) dcnt <= dcnt + 1'b1;
            if (fixed_port && dc_adv && dcnt == cap - 1'b1) dev_strobe <= 1;
          end
          if (d_via1 && e_strobe) dev_strobe <= 1;
          if (capture) begin done <= 1; dev_q <= dev_rdata; end
        end
      end
    end

  assign cpu_din = (active && d_dev) ? {done ? dev_q : dev_rdata, 24'h000000} : din_r;
  assign dsack_n = (!cpu_as_n && done && !berr_r) ? (d_rom ? 2'b00 : d_w16 ? 2'b01 : 2'b10) : 2'b11;

  assign via1_sel  = !cpu_as_n && d_via1;
  assign scc_sel   = active && d_scc && (dcnt != 0);
  assign scsi_sel  = active && d_scsi;
  assign scsi_dack = active && (d_dma || (d_scsi_wait && dcnt != 0));
  assign asc_sel   = active && d_asc;
  assign swim_sel  = active && d_swim;
  assign ariel_sel = active && d_ari;
  assign pvia_sel  = active && d_pvia;
  assign dev_addr  = a[12:0];
  assign dev_rw    = cpu_rw_n;
  assign dev_wdata = cpu_dout[31:24];

  assign mem_we    = !cpu_rw_n && d_w16;
  assign mem_addr  = {2'b00, phys[24:2]};
  assign mem_be    = d_rom ? be32 : phys[1] ? {2'b00, be16} : {be16, 2'b00};
  assign mem_wdata = {cpu_dout[31:16], cpu_dout[31:16]};

  assign vram_we    = c16_en && active && d_vram && !cpu_rw_n && !done && mem_ack;
  assign vram_waddr = phys[18:1];
  assign vram_be    = be16;
  assign vram_wdata = cpu_dout[31:16];

  // --------------------------------------------------- overlay, config
  // the overlay ends after the first read of $A00000-$AFFFFF completes
  reg ovl, ovl_end;
  assign overlay = ovl;
  always @(posedge clk or negedge reset_n)
    if (!reset_n) begin
      ovl <= 1; ovl_end <= 0; cfg <= 8'h00;
    end else begin
      if (cfg_we) cfg <= cfg_wdata;
      if (c16_en) begin
        if (ovl && active && !done && v8_sp && a[23:20] == 4'hA && cpu_rw_n && m_ack) ovl_end <= 1;
        if (ovl_end && cpu_as_n) begin ovl <= 0; ovl_end <= 0; cfg <= 8'hC0; end
      end
    end

  // ------------------------------------------------------------- clocks
  always @(posedge clk or negedge reset_n)
    if (!reset_n) begin
      eref <= 0; e_r <= 0; rose <= 0; via_armed <= 0; eph <= 4'd15;
    end else if (c16_en) begin
      eref <= (eref == 5'd19) ? 5'd0 : eref + 1'b1;
      if (eref == 5'd19) rose <= 0;
      if (e_rise)      begin e_r <= 1; rose <= 1; via_armed <= via_pending; eph <= 0; end
      else if (e_fall) begin e_r <= 0; via_armed <= 0; eph <= 0; end
      else if (eph != 4'd15) eph <= eph + 1'b1;
    end

  reg [6:0] c3m_acc;
  always @(posedge clk or negedge reset_n)
    if (!reset_n) begin
      refcnt <= 0; c3m_acc <= 0; c3m_en <= 0;
    end else if (c16_en) begin
      refcnt <= (refcnt == REF_PERIOD - 1) ? 8'd0 : refcnt + 1'b1;
      if (c3m_acc + 7'd15 >= 7'd64) begin c3m_acc <= c3m_acc + 7'd15 - 7'd64; c3m_en <= 1; end
      else begin c3m_acc <= c3m_acc + 7'd15; c3m_en <= 0; end
    end

  // ---------------------------------------------------------- bus error
  always @(posedge clk or negedge reset_n)
    if (!reset_n) begin to_cnt <= 0; berr_r <= 0; end
    else if (c16_en) begin
      if (cpu_as_n || done) begin to_cnt <= 0; berr_r <= 0; end
      else if (to_cnt == BERR_TIME) berr_r <= 1;
      else to_cnt <= to_cnt + 1'b1;
    end
  assign berr = berr_r && !cpu_as_n && !done;

  // --------------------------------------------------------- interrupts
  assign ipl_n = !nmi_n      ? 3'b000 :
                 !scc_irq_n  ? 3'b011 :
                 !pvia_irq_n ? 3'b101 :
                 !via1_irq_n ? 3'b110 : 3'b111;

endmodule
