// lcii_machine.v - the LC II's logic board: the 68030, the V8, VIA1, the
// SWIM with the internal FDHD, the SCSI and the SCC.  Modeled on
// se30_machine.v, with the V8 in GLUE's place.
//
// CLOCKS
//   clk is 2 x C16M (31.3344 MHz); phi1 and phi2 mark C16M's edges.  The
//   V8 and the devices take c16_en = phi1.
//
// THE MEMORY PORT
//   The V8's: one 32-bit access per cycle to sdram, longword address
//   (bank B at 0, the SIMM at 4 MB, VRAM at 12 MB, ROM at 24 MB).
//   mem_start is ECS with a RAM, VRAM or ROM address.
//
// VIA1 (MAME v8.cpp)
//   PA reads $D5 where undriven (PA0 high: diagnostic mode off); PA5 is HDSEL; PA7 is the
//   SCC's /W//REQ.  PB3 is Egret's transceiver session, PB4-PB5 its
//   handshake outputs, CB1/CB2 its shift clock and data.  CA1 is the V8's
//   60.15 Hz tick.
//
// EGRET (MAME egret.cpp)
//   MacLC_MiSTer's 68HC05 running Apple's 341S0850 firmware: ADB, PRAM, the
//   RTC, and the 68030's reset (Port C bit 3; the rest of the board only sees
//   reset_n).
//
// PSEUDO-VIA (MAME pseudovia.cpp, v8.cpp)
//   MacLC_MiSTer's.  Its $01 is the V8's RAM config register.  The 53C80's
//   IRQ and DRQ don't reach it (MAME maclc.cpp connects neither).
//
// ASC (MAME asc.cpp asc_v8_device)
//   The V8's mono FIFO chip, on VIA1's reset like the other devices.  Its
//   half-empty interrupt goes to the pseudo-VIA.
//
// VIDEO (MacLC_MiSTer's V8 scanout, Ariel and dual-port framebuffer)
//   The CPU reads and writes VRAM at SDRAM 12 MB; each write is also packed
//   (line * words_per_line + column, the 1024-byte stride gap dropped) into
//   a scanout copy. The on-chip RAM crosses from clk to clk_pix.
//   The optional DDR3 backend requires a related, faster clk_mem.
//   VBL goes to the pseudo-VIA, which also holds the depth and the sense
//   lines.
//
// NOT HERE YET - the PDS slot interrupt.

`timescale 1ns/1ps

module lcii_machine #(
  parameter CDROM_EN = 1,              // the CD-ROM at SCSI ID 3
  parameter CPU020   = 0,              // 1: the LC: a 68020 with the LC's HMMU and no PMMU (tg68k.v)
  parameter ONCHIP_VIDEO = 1
) (
  input         clk,
  input         clk_k,
  input         phi1,
  input         phi2,
  input         reset_n,
  input   [1:0] simm_size,             // 0 none, 1 2 MB, 2 4 MB, 3 8 MB

  // the memory port, to sdram
  output        mem_start,
  output        mem_req,
  output        mem_we,
  output [24:0] mem_addr,
  output  [3:0] mem_be,
  output [31:0] mem_wdata,
  input  [31:0] mem_rdata,
  input         mem_ack,

`ifdef MACLCII_IIE
  input         iie_ready,
  output        iie_req, iie_we,
  output [22:0] iie_addr,
  output  [3:0] iie_be,
  output [31:0] iie_wdata,
  input  [31:0] iie_rdata,
  input         iie_ack,
`endif

  // the programmer's switch
  input         nmi_n,
  input         pace_en,
  input   [3:0] monitor_id,            // the sense lines (MAME MONTYPE): 6 is 13" RGB

  // the keyboard, the mouse and the time, from hps_io
  input  [10:0] ps2_key,
  input  [24:0] ps2_mouse,
  input   [2:0] osd_chord,             // Control-Reset, Control-Command-Reset, Control-Command-Esc
  output        capslock,              // the keyboard's Caps Lock LED
  input  [32:0] timestamp,
  // Egret's PRAM, for persistence (MacSE30.sv's pram); reset_n waits for its load
  input         pram_h_we,
  input   [7:0] pram_h_addr,
  input   [7:0] pram_h_wdata,
  input   [7:0] pram_h_raddr,
  output  [7:0] pram_h_rdata,
  output        pram_wr,               // the Mac wrote PRAM

  // the internal drive's disk (fdhd's disk interface)
  input         disk_in,
  output        disk_eject,
  output  [6:0] disk_cyl,
  input   [6:0] trk_cyl,
  input         trk_valid,
  output [17:0] trk_addr,
  output        trk_side,
  input         trk_bit,
  input         disk_wprot,
  input         disk_hd,
  output        trk_we,
  output        trk_wbit,
  output [17:0] trk_cells,
  output        arc_done,
  output        arc_side,
  output [17:0] arc_start,
  output [17:0] arc_end,
  output        arc_whole,

  // the SCSI disks' images: hps_io slots, one per disk
  input   [2:0] scsi_img_mounted,      // {CD, disk 1, disk 0}
  input  [31:0] scsi_img_blocks,
  output [95:0] scsi_io_lba,
  output  [2:0] scsi_io_rd,
  output  [2:0] scsi_io_wr,
  output [17:0] scsi_io_blk_cnt,
  input   [2:0] scsi_io_ack,
  input  [12:0] scsi_sd_buff_addr,
  input  [15:0] scsi_sd_buff_dout,
  output [47:0] scsi_sd_buff_din,
  input         scsi_sd_buff_wr,

  // the SCC's serial ports
  input   [5:0] scc_port_in,           // {A RxD, A HSKi, A GPi, B RxD, B HSKi, B GPi}
  output  [5:0] scc_port_out,          // {A TxD, A TxD enable, A HSKo, B TxD, B TxD enable, B HSKo}

  output [31:0] dbg_addr,
  output  [2:0] dbg_fc,
  output        dbg_as_n,
  output        dbg_berr,
  output        dbg_halted,
  output        dbg_cpu_reset_n,
  output        dbg_ariel_written,
  output        dbg_visible_write,
  output signed [15:0] audio,          // the ASC, mono

  // video
  input   [1:0] video_diag,
  input         clk_pix,               // the monitor's dot clock
  input         pix_hold,              // async: hold scanout (pixel PLL unlocked or retuning)
  output        hsync,
  output        vsync,
  output        hblank,
  output        vblank,
  output        de,
  output        ce_pix,
  output  [7:0] vga_r,
  output  [7:0] vga_g,
  output  [7:0] vga_b,

  // the framebuffer's DDR3 port (Avalon, clk_mem)
  input         clk_mem,
  output [28:0] ddr_address,
  output  [7:0] ddr_burstcount,
  output [63:0] ddr_writedata,
  output  [7:0] ddr_byteenable,
  output        ddr_read,
  output        ddr_write,
  input         ddr_waitrequest,
  input         ddr_readdatavalid,
  input  [63:0] ddr_readdata,

  output        reset_out_n,           // the RESET instruction: the peripherals' reset
  output [63:0] dbg_regs               // {D6, D7}: the test manager's failure code and flags
);

  // ---------------------------------------------------------- the bus
  wire [31:0] cpu_addr, cpu_dout, cpu_din;
  wire        ecs, cpu_as_n, cpu_ds_n, cpu_rw_n, berr, halted;
  wire  [2:0] cpu_fc, ipl_n;
  wire  [1:0] cpu_siz, dsack_n;
  wire        c16_en = phi1;
  wire        egret_reset_680x0;
  wire        pvia_hmmu_24;          // CPU020: the LC HMMU's 24-bit mode, pseudo-VIA PB3 low
  wire        cpu_reset_n = reset_n && !egret_reset_680x0;

  // post_en 0: the write buffer assumes a 32-bit RAM port (the LC II's is
  // 16-bit).  No CDIS* line on this board.
  tg68k #(.CPU020(CPU020), .HMMU_LC(1), .PMMU(CPU020 ? 0 : 1)) cpu (
    .clk(clk), .clk_k(clk_k), .phi1(phi1), .phi2(phi2), .reset_n(cpu_reset_n),
    .ecs(ecs), .cpu_addr(cpu_addr), .cpu_as_n(cpu_as_n), .cpu_ds_n(cpu_ds_n), .cpu_rw_n(cpu_rw_n),
    .cpu_fc(cpu_fc), .cpu_siz(cpu_siz), .cpu_dout(cpu_dout), .cpu_din(cpu_din),
    .dsack_n(dsack_n), .berr(berr), .ipl_n(ipl_n),
    .cdis(1'b0), .hmmu_24(pvia_hmmu_24), .mmu851(1'b0), .coff(2'b00), .pace_en(pace_en), .post_en(1'b0),
    .cbreq(), .cback(1'b0), .xc_en(1'b0), .xc_flush(1'b0), .xc_big(1'b0), .dbg_xc(),
    .reset_out_n(reset_out_n), .halted(halted),
    .dbg_d6(dbg_regs[63:32]), .dbg_d7(dbg_regs[31:0]), .dbg_trg(), .dbg_exc(), .dbg_pace(),
    .dbg_wrap(), .dbg_cache(), .dbg_mmuf(), .dbg_rpr(), .dbg_rpk(), .dbg_jtp(), .dbg_jte());

  assign dbg_addr = cpu_addr;  assign dbg_fc = cpu_fc;  assign dbg_as_n = cpu_as_n;
  assign dbg_berr = berr;      assign dbg_halted = halted;
  assign dbg_cpu_reset_n = cpu_reset_n;

  // --------------------------------------------------------------- V8
  wire        mem_early;
  wire        via1_sel, scc_sel, scsi_sel, scsi_dack, asc_sel, swim_sel, ariel_sel, pvia_sel;
  wire        dev_strobe, dev_rw, e_clk, c3m_en;
  wire [12:0] dev_addr;
  wire  [7:0] dev_wdata, dev_rdata;
  wire        scsi_drq, scsi_irq;
  wire        via1_irq_n, scc_irq_n, scc_w_req_n;
  wire        pvia_irq, asc_irq;
  wire        pvia_irq_n = !pvia_irq;
  wire        pvia_cfg_set;
  wire  [7:0] pvia_cfg;
  wire        overlay;
  wire        vram_we;
  wire [17:0] vram_waddr;
  wire  [1:0] vram_be;
  wire [15:0] vram_wdata;
  wire  [7:0] pvia_vcfg;
  reg         vbl_meta, vblank_s;

  wire [31:0] v8_din;
  wire  [1:0] v8_dsack_n;
  wire        v8_berr;
`ifdef MACLCII_IIE
  wire        iie_claim, iie_error, iie_dtack_n;
  wire [15:0] iie_data;
  lcii_iie_binding iie (
    .clk(clk), .memory_ready(iie_ready), .host_reset(!cpu_reset_n || !reset_out_n),
    .cpu_addr(cpu_addr), .cpu_fc(cpu_fc), .cpu_siz(cpu_siz), .cpu_dout(cpu_dout),
    .cpu_as_n(cpu_as_n), .cpu_ds_n(cpu_ds_n), .cpu_rw_n(cpu_rw_n),
    .claim(iie_claim), .dtack_n(iie_dtack_n), .read_data(iie_data), .error(iie_error),
    .vr_req(iie_req), .vr_we(iie_we), .vr_addr(iie_addr), .vr_be(iie_be),
    .vr_wdata(iie_wdata), .vr_rdata(iie_rdata), .vr_ack(iie_ack));

  // All card aliases lie outside V8 memory and devices. Retain its bus timeout.
  assign cpu_din = iie_claim ? {iie_data, iie_data} : v8_din;
  assign dsack_n = iie_claim ? {iie_dtack_n, 1'b1} : v8_dsack_n;
  assign berr = v8_berr || iie_error;
`else
  assign cpu_din = v8_din;
  assign dsack_n = v8_dsack_n;
  assign berr = v8_berr;
`endif

  v8 v8 (
    .clk(clk), .c16_en(c16_en), .reset_n(reset_n),
    .cpu_addr(cpu_addr), .cpu_as_n(cpu_as_n), .cpu_rw_n(cpu_rw_n), .cpu_fc(cpu_fc),
    .cpu_siz(cpu_siz), .cpu_dout(cpu_dout), .cpu_din(v8_din),
    .dsack_n(v8_dsack_n), .berr(v8_berr), .ipl_n(ipl_n),
    .mem_early(mem_early), .mem_req(mem_req), .mem_we(mem_we), .mem_addr(mem_addr),
    .mem_be(mem_be), .mem_wdata(mem_wdata), .mem_rdata(mem_rdata), .mem_ack(mem_ack),
    .vram_we(vram_we), .vram_waddr(vram_waddr), .vram_be(vram_be), .vram_wdata(vram_wdata),
    .via1_sel(via1_sel), .scc_sel(scc_sel), .scsi_sel(scsi_sel), .scsi_dack(scsi_dack),
    .asc_sel(asc_sel), .swim_sel(swim_sel), .ariel_sel(ariel_sel), .pvia_sel(pvia_sel),
    .dev_strobe(dev_strobe), .dev_addr(dev_addr), .dev_rw(dev_rw), .dev_wdata(dev_wdata),
    .dev_rdata(dev_rdata), .scsi_drq(scsi_drq), .e_clk(e_clk), .c3m_en(c3m_en),
    .simm_size(simm_size), .board_4m(1'b1), .cfg_we(pvia_cfg_set), .cfg_wdata(pvia_cfg), .overlay(overlay),
    .via1_irq_n(via1_irq_n), .pvia_irq_n(pvia_irq_n), .scc_irq_n(scc_irq_n), .nmi_n(nmi_n));

  assign mem_start = ecs && mem_early;

  // the V8's 60.15 Hz tick on VIA1 CA1: C16M / 260470, low for one clock
  reg  [17:0] tick_cnt = 18'd0;
  always @(posedge clk)
    if (c16_en) tick_cnt <= (tick_cnt == 18'd260469) ? 18'd0 : tick_cnt + 1'b1;
  wire        tick_n = (tick_cnt != 18'd0);

  // ------------------------------------------------------------ VIA1
  wire        via_reset_n = reset_n && reset_out_n;
  wire  [7:0] via1_rdata, swim_rdata, scsi_rdata, scc_rdata, pvia_rdata, asc_rdata, ariel_rdata;
  wire  [7:0] via1_pa_out, via1_pa_oe, via1_pb_out, via1_pb_oe;
  wire  [7:0] via1_pa_ext = {scc_w_req_n, 7'h55};
  wire        via1_cb2_out, via1_cb2_oe;
  wire        egret_treq, egret_cb1, egret_cb2, egret_cb2_oe;
  wire  [7:0] via1_pb_ext = 8'h08;                   // PB3: Egret's session (open drain), pulled up
  wire  [7:0] via1_pa_pin = (via1_pa_oe & via1_pa_out) | (~via1_pa_oe & via1_pa_ext);
  wire  [7:0] via1_pb_mux = (via1_pb_oe & via1_pb_out) | (~via1_pb_oe & via1_pb_ext);
  wire  [7:0] via1_pb_pin = {via1_pb_mux[7:4], via1_pb_mux[3] && !egret_treq, via1_pb_mux[2:0]};

  assign dev_rdata = via1_sel ? via1_rdata : swim_sel ? swim_rdata :
                     (scsi_sel || scsi_dack) ? scsi_rdata : scc_sel ? scc_rdata :
                     pvia_sel ? pvia_rdata : asc_sel ? asc_rdata :
                     ariel_sel ? ariel_rdata : 8'h00;

  via6522 via1 (
    .clk(clk), .c16_en(c16_en), .reset_n(via_reset_n), .e_clk(e_clk),
    .sel(via1_sel), .strobe(dev_strobe), .rs(dev_addr[12:9]), .rw(dev_rw), .wdata(dev_wdata),
    .rdata(via1_rdata), .irq_n(via1_irq_n),
    .pa_in(via1_pa_pin), .pa_out(via1_pa_out), .pa_oe(via1_pa_oe),
    .pb_in(via1_pb_pin), .pb_out(via1_pb_out), .pb_oe(via1_pb_oe),
    .ca1(tick_n),
    .ca2_in(1'b1), .ca2_out(), .ca2_oe(),
    .cb1_in(egret_cb1), .cb1_out(), .cb1_oe(),        // Egret's shift clock
    .cb2_in(egret_cb2_oe ? egret_cb2 : 1'b1), .cb2_out(via1_cb2_out), .cb2_oe(via1_cb2_oe),
    .dbg_ifr(), .dbg_ier());

  // ----------------------------------------------------------- Egret
  // PB5 (the system session) holds while the ROM turns it to an input to read
  // PB3; PB4 (VIA full) is the output register.
  reg         via1_tip = 1'b0;
  always @(posedge clk)
    if (!via_reset_n)          via1_tip <= 1'b0;
    else if (via1_pb_oe[5])    via1_tip <= via1_pb_out[5];

  // the ADB line: open collector, Egret's PA7 and the devices pull it low
  wire        egret_adb_out, adb_dev_line;

  egret #(.ONESEC_TICKS(22'd3916799)) egret (   // cen is clk / 8
    .clk(clk), .clk8_en(c16_en), .reset(!reset_n), .timestamp(timestamp),
    .via_tip(via1_tip), .via_byteack_in(via1_pb_out[4]), .cuda_treq(egret_treq), .cuda_byteack(),
    .cuda_cb1(egret_cb1), .via_cb2_in(via1_cb2_oe ? via1_cb2_out : 1'b1),
    .cuda_cb2(egret_cb2), .cuda_cb2_oe(egret_cb2_oe),
    .via_sr_read(1'b0), .via_sr_write(1'b0), .via_sr_ext_clk(1'b0), .via_sr_dir(1'b0), .cuda_sr_irq(),
    .cuda_portb(), .cuda_portb_oe(),
    .adb_data_in(!egret_adb_out && adb_dev_line), .adb_data_out(egret_adb_out),
    .reset_680x0(egret_reset_680x0), .nmi_680x0(),
    .pram_load_wr(pram_h_we), .pram_load_addr(pram_h_addr), .pram_load_data(pram_h_wdata),
    .pram_save_addr(pram_h_raddr), .pram_save_data(pram_h_rdata), .pram_wr_stb(pram_wr),
    .pram_ready(1'b1),
    .dbg_cen(), .dbg_port_test_done(), .dbg_handshake_done(), .dbg_treq(), .dbg_tip_in(),
    .dbg_byteack_in(), .dbg_pb_out(), .dbg_pc_out(), .dbg_cpu_running());

  // the keyboard (address 2) and the mouse (address 3)
  adb_device adb (
    .clk(clk), .reset(!cpu_reset_n), .host_line(!egret_adb_out), .dev_line(adb_dev_line),
    .ps2_key(ps2_key), .ps2_mouse(ps2_mouse), .osd_chord(osd_chord), .capslock(capslock));

  // ------------------------------------------------------ pseudo-VIA
  // Reads update data_out every clock while selected, ready for the V8's
  // capture; writes land once, at the strobe.  Once the ROM writes $01, the
  // V8's config follows it.
  pseudovia pvia (
    .clk_sys(clk), .reset(!reset_n), .soft_rst(!reset_out_n), .cpu_reset(egret_reset_680x0),
    .addr(dev_addr), .data_in(dev_wdata), .data_out(pvia_rdata),
    .we(!dev_rw), .req(pvia_sel && (dev_rw || (dev_strobe && c16_en))),
    .vblank_irq(vblank_s), .slot_irq(1'b0), .asc_irq(asc_irq), .scsi_irq(1'b0), .scsi_drq(1'b0),
    .irq_out(pvia_irq), .ram_config(8'h00), .monitor_id(monitor_id), .video_config(pvia_vcfg),
    .ram_config_out(pvia_cfg), .ram_configured(pvia_cfg_set), .hmmu_24(pvia_hmmu_24));

  // ------------------------------------------------------------- ASC
  v8_asc asc (
    .clk(clk), .reset(!via_reset_n),
    .cs(asc_sel), .addr(dev_addr[11:0]), .data_in(dev_wdata), .data_out(asc_rdata),
    .we(dev_strobe && c16_en && !dev_rw), .rd(dev_rw),
    .sample(audio), .irq(asc_irq));

  // ----------------------------------------------------------- Ariel
  // One register access per CPU cycle (the data port auto-increments):
  // MacLC's _AS-armed one-shot, re-armed between selects.  A read fires on
  // the first clock of the select, ready for the V8's capture; a write at
  // the strobe.  Byte offsets 0-3 map onto its {A1, LDS} register select.
  wire  [7:0] ariel_index;
  wire [23:0] ariel_rgb;

  ariel ariel (
    .clk_sys(clk), .clk_pix(clk_pix), .reset(!reset_n),
    .reg_addr(dev_addr[11:1]), .uds_n(dev_addr[0]), .lds_n(!dev_addr[0]),
    .data_in(dev_wdata), .data_out(ariel_rdata),
    .we(!dev_rw), .req(ariel_sel), .mem_latch(dev_rw || (dev_strobe && c16_en)), .cpu_as_n(!ariel_sel),
    .pixel_index(ariel_index), .rgb_out(ariel_rgb), .ariel_written(dbg_ariel_written));

  // ----------------------------------------------------------- video
  reg         vid_meta = 1'b1, vid_reset = 1'b1;
  always @(posedge clk_pix) begin
    vid_meta  <= !reset_n || pix_hold;
    vid_reset <= vid_meta;
  end

  always @(posedge clk) begin
    vbl_meta <= vblank;
    vblank_s <= vbl_meta;
  end

  wire [10:0] words_per_line;
  wire [17:0] vid_raddr, vid_base;
  wire [15:0] vid_rdata;

  v8_video video (
    .clk_sys(clk_pix), .clk8_en_p(1'b0), .pix_ce(1'b1), .reset(vid_reset),
    .video_mode(pvia_vcfg[2:0]), .monitor_id(monitor_id), .iie_mode(pvia_cfg[0]),
    // 01: grayscale checker, 10: raw indices, 11: palette ramp.
    .test_bypass_vram(video_diag[0]), .test_pattern_sel({!video_diag[1], 1'b0}),
    .test_gray(^video_diag),
    .hsync(hsync), .vsync(vsync), .hblank(hblank), .vblank(vblank),
    .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b), .de(de), .ce_pix(ce_pix),
    .native_line_start(), .native_frame_start(), .native_width(), .native_height(),
    .palette_addr(ariel_index), .palette_data(ariel_rgb),
    .words_per_line(words_per_line), .vram_raddr(vid_raddr), .vram_rdata(vid_rdata),
    .fetch_base(vid_base));

  // the scanout copy: visible columns only, packed (words_per_line is
  // quasi-static, set with the depth)
  wire  [8:0] vram_line = vram_waddr[17:9];
  wire  [8:0] vram_col  = vram_waddr[8:0];
  wire [19:0] vram_pack = vram_line * words_per_line + {11'd0, vram_col};
  wire        vram_vis  = {2'b00, vram_col} < words_per_line;
  assign dbg_visible_write = vram_we && vram_vis;

  generate if (ONCHIP_VIDEO) begin : g_bram
    // Register the packed address before it fans out across 384 M10Ks.
    // Ignore writes to offscreen rows beyond the largest packed frame.
    reg [17:0] addr;
    reg [15:0] data;
    reg [1:0] lanes;
    reg we = 1'b0;
    always @(posedge clk) begin
      addr  <= vram_pack[17:0];
      data  <= vram_wdata;
      lanes <= vram_be;
      we    <= vram_we && vram_vis && vram_pack < 20'd196608;
    end
    vram_bram vram (
      .a_clk(clk), .a_addr(addr), .a_din(data), .a_be(lanes), .a_we(we), .a_dout(),
      .b_clk(clk_pix), .b_addr(vid_raddr), .b_dout(vid_rdata));

    assign ddr_read       = 1'b0;
    assign ddr_write      = 1'b0;
    assign ddr_address    = 29'd0;
    assign ddr_burstcount = 8'd1;
    assign ddr_writedata  = 64'd0;
    assign ddr_byteenable = 8'd0;
  end else begin : g_ddr
    vram_ddr3 vram (
      .clk_sys(clk), .cpu_addr(vram_pack[17:0]), .cpu_din(vram_wdata), .cpu_be(vram_be),
      .cpu_we(vram_we && vram_vis),
      .clk_vid(clk_pix), .reset_vid(vid_reset),
      .vid_base(vid_base), .vid_wpl(words_per_line), .vid_raddr(vid_raddr), .vid_rdata(vid_rdata),
      .clk_mem(clk_mem),
      .ddr_address(ddr_address), .ddr_burstcount(ddr_burstcount), .ddr_writedata(ddr_writedata),
      .ddr_byteenable(ddr_byteenable), .ddr_read(ddr_read), .ddr_write(ddr_write),
      .ddr_waitrequest(ddr_waitrequest), .ddr_readdatavalid(ddr_readdatavalid), .ddr_readdata(ddr_readdata),
      .wq_overflow(), .wq_peak());
  end endgenerate

  // ------------------------------------------------------------ SWIM
  // One internal FDHD on /ENBL1; the LC II has no external drive port.
  wire  [3:0] swim_ph, swim_ph_oe;
  wire        enbl1_n, fdhd_sense, swim_wrdata, swim_wrreq_n;
  wire  [3:0] swim_ph_pin = (swim_ph_oe & swim_ph) | ~swim_ph_oe;

  swim swim (
    .clk(clk), .c16_en(c16_en), .reset_n(via_reset_n),
    .sel(swim_sel), .strobe(dev_strobe), .rs(dev_addr[12:9]), .wdata(dev_wdata), .rdata(swim_rdata),
    .ph_out(swim_ph), .ph_oe(swim_ph_oe), .ph_in(swim_ph_pin),
    .enbl1_n(enbl1_n), .enbl2_n(), .sense(fdhd_sense),
    .wrdata(swim_wrdata), .wrreq_n(swim_wrreq_n), .hdsel(),
    .dbg(), .dbg_vread());

  fdhd fdhd_int (
    .clk(clk), .c16_en(c16_en), .reset_n(reset_n),
    .enbl_n(enbl1_n), .ph(swim_ph_pin), .sel(via1_pa_pin[5]),
    .sense(fdhd_sense), .disk_in(disk_in), .eject(disk_eject),
    .cyl(disk_cyl), .trk_cyl(trk_cyl), .trk_valid(trk_valid), .trk_addr(trk_addr), .trk_side(trk_side), .trk_bit(trk_bit),
    .hd(disk_hd), .wprot(disk_wprot), .wrreq_n(swim_wrreq_n), .wrdata(swim_wrdata),
    .trk_we(trk_we), .trk_wbit(trk_wbit), .trk_cells(trk_cells),
    .arc_done(arc_done), .arc_side(arc_side), .arc_start(arc_start), .arc_end(arc_end), .arc_whole(arc_whole),
    .dbg());

  // ------------------------------------------------------------ SCSI
  // A6-A4 select the 53C80 register at $F10000. V8 also supplies DACK
  // for the DMA windows and the two pseudo-DMA aliases in the register window.
  wire scsi_stb = dev_strobe && c16_en && (scsi_sel || scsi_dack);
  // Eight sectors per target free 36 M10Ks for the on-chip framebuffer.
  scsi_bus #(.CDROM_EN(CDROM_EN), .RING_LOG(ONCHIP_VIDEO ? 3 : 5)) scsi (
    .clk(clk), .reset_n(via_reset_n), .sys_reset_n(reset_n),
    .cs(scsi_sel), .dack(scsi_dack), .rd(scsi_stb && dev_rw), .wr(scsi_stb && !dev_rw),
    .rs(dev_addr[6:4]), .wdata(dev_wdata), .rdata(scsi_rdata), .drq(scsi_drq), .irq(scsi_irq),
    .img_mounted(scsi_img_mounted), .img_blocks(scsi_img_blocks),
    .io_lba(scsi_io_lba), .io_rd(scsi_io_rd), .io_wr(scsi_io_wr), .io_blk_cnt(scsi_io_blk_cnt), .io_ack(scsi_io_ack),
    .sd_buff_addr(scsi_sd_buff_addr), .sd_buff_dout(scsi_sd_buff_dout), .sd_buff_din(scsi_sd_buff_din),
    .sd_buff_wr(scsi_sd_buff_wr), .dbg());

  // ------------------------------------------------------------- SCC
  // the 85C30 at $F04000: A1 is A/B, A2 is D/C; no reset pin
  wire scc_stb = dev_strobe && c16_en && scc_sel;
  scc8530 scc (
    .clk(clk), .c16_en(c16_en), .c3m_en(c3m_en), .reset_n(reset_n),
    .stb(scc_stb), .rd(dev_rw), .a1(dev_addr[1]), .a2(dev_addr[2]), .wdata(dev_wdata), .rdata(scc_rdata),
    .irq_n(scc_irq_n),
    .vsync(via1_pa_pin[3]), .w_req_n(scc_w_req_n),
    .a_rxd(scc_port_in[5]), .a_hski(scc_port_in[4]), .a_gpi(scc_port_in[3]),
    .b_rxd(scc_port_in[2]), .b_hski(scc_port_in[1]), .b_gpi(scc_port_in[0]),
    .a_txd(scc_port_out[5]), .a_txd_en(scc_port_out[4]), .a_hsko(scc_port_out[3]),
    .b_txd(scc_port_out[2]), .b_txd_en(scc_port_out[1]), .b_hsko(scc_port_out[0]),
    .dbg());

endmodule
