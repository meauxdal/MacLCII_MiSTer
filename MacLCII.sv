//============================================================================
//  Macintosh LC II for MiSTer
//
//  The framework shell: the PLLs, hps_io, the reset, the ROM download, the
//  floppy image chain, PRAM and the SDRAM controller around
//  rtl/lcii_machine.v, which is the logic board.  Adapted from Daniel Baum's
//  Macintosh SE/30 shell; the pixel clock is MacLC_MiSTer's.
//
//  Copyright (C) 2026 Daniel Baum
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program; if not, write to the Free Software Foundation, Inc.,
//  51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
//============================================================================

module emu
(
	`include "sys/emu_ports.vh"
);

///////// Default values for ports not used in this core /////////

assign ADC_BUS  = 'Z;
assign USER_OUT = '1;
assign {UART_RTS, UART_TXD, UART_DTR} = 0;
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;

assign VGA_SL = 0;
assign VGA_F1 = 0;
assign VGA_SCALER  = 0;
assign VGA_DISABLE = 0;
assign HDMI_FREEZE = 0;
assign HDMI_BLACKOUT = 0;
assign HDMI_BOB_DEINT = 0;

// the ASC: signed PCM, mono
wire [15:0] asc_audio;
assign AUDIO_S = 1;
assign AUDIO_L = asc_audio;
assign AUDIO_R = asc_audio;
assign AUDIO_MIX = 0;

assign LED_POWER = 0;
assign LED_USER  = ioctl_download;
assign BUTTONS   = 0;

//////////////////////////////////////////////////////////////////

`include "build_id.v"

// The CD-ROM: an AppleCD SC at SCSI ID 3, data only (ISO and Toast images).
// Define LCII_NO_CDROM to build without it.
`ifdef LCII_NO_CDROM
localparam CDROM_EN = 0;
`else
localparam CDROM_EN = 1;
`endif

// Disk slots as MacLC_MiSTer's: SC0/SC1 the SCSI disks, SC2 PRAM, SC4 the
// CD-ROM, S6 the internal floppy.  Status bits keep the LC II core's saved
// assignments.
localparam CONF_STR = {
	"MacLCII;;",
	"S6,DSKIM*DC*,3.5 Floppy;",
	"-;",
	"SC0,HDAIMGVHD,HDD (SCSI ID 0);",
	"SC1,HDAIMGVHD,HDD (SCSI ID 1);",
`ifndef LCII_NO_CDROM
	"-;",
	"SC4,ISOTO*,CD-ROM (SCSI ID 3);",
`endif
	"-;",
	"O[3:2],Memory,4 MB,6 MB,10 MB;",
	"-;",

	"P2,Video;",
	"P2O[10],Monitor,640x480,512x384;",
	"P2O[8:7],Aspect ratio,Original,Full Screen,[ARC1],[ARC2];",
	"P2O[13:12],Scale,Normal,V-Integer,Narrower HV-Integer,Wider HV-Integer;",
	"P2O[16:15],Display,Mac,Checker,Raw pixels,Palette;",

	"P3,Advanced;",
	"P3F0,ROM,Load ROM;",
	"P3-;",
	"P3SC2,NVR,PRAM image;",
	"P3R[6],Clear PRAM and reset;",
	"P2-;",
	"P3R[5],Interrupt (NMI);",
	"P3-;",
	"P3O[14],Swap Alt/Win keys,No,Yes;",

	"P4,Boot status;",
	"H1P4-,Waiting for ROM;",
	"h1P4-,ROM download seen;",
	"h2P4-,Last ROM word accepted;",
	"h3P4-,SDRAM ready;",
	"h4P4-,SDRAM chip 0 trained OK;",
	"h5P4-,PRAM ready;",
	"h6P4-,Board reset released;",
	"h7P4-,CPU reset released;",
	"h8P4-,ROM read acknowledged;",
	"h9P4-,Stock ROM header OK;",
	"hAP4-,Reset PC OK;",
	"hEP4-,Nonzero audio seen;",
	"hFP4-,ROM $3E10 fetch;",
	"hCP4-,Ariel written;",
	"hBP4-,VRAM copy write seen;",
	"hDP4-,CPU halt seen;",

	"-;",
	"h0-,Changes pending;",
	"R[0],Apply and reset;",
	"V,v",`BUILD_DATE
};

localparam VD_SCSI0  = 0;
localparam VD_SCSI1  = 1;
localparam VD_PRAM   = 2;
localparam VD_CDROM  = 4;
localparam VD_FLOPPY = 6;

wire   [1:0] buttons;
wire [127:0] status;
wire  [10:0] ps2_key;
wire  [24:0] ps2_mouse;
wire  [32:0] TIMESTAMP;
wire         ioctl_download, ioctl_wr;
wire  [15:0] ioctl_index;
wire  [26:0] ioctl_addr;
wire  [15:0] ioctl_dout;
wire         ioctl_wait;

// 512-byte blocks; the data bus is shared, and each client takes
// sd_buff_wr only under its own sd_ack.
wire   [6:0] img_mounted;
wire         img_readonly;
wire  [63:0] img_size;
wire  [31:0] sd_lba[7];
wire   [5:0] sd_blk_cnt[7];
wire  [15:0] sd_buff_din[7];
wire   [6:0] sd_rd, sd_wr, sd_ack;
wire         sd_buff_wr;
wire  [12:0] sd_buff_addr;
wire  [15:0] sd_buff_dout;
wire  [31:0] flp_sd_lba, flp_wr_lba;
wire         flp_sd_rd, flp_sd_wr;
wire  [15:0] flp_sd_din;
wire  [95:0] scsi_io_lba;                       // {CD, disk 1, disk 0}
wire  [47:0] scsi_sd_buff_din;
wire   [2:0] scsi_io_rd, scsi_io_wr;
wire  [17:0] scsi_io_blk_cnt;
wire         pram_sd_rd, pram_sd_wr;
wire  [15:0] pram_sd_din;

assign sd_lba[VD_SCSI0]       = scsi_io_lba[31:0];
assign sd_lba[VD_SCSI1]       = scsi_io_lba[63:32];
assign sd_lba[VD_PRAM]        = 32'd0;           // one sector
assign sd_lba[3]              = 32'd0;
assign sd_lba[VD_CDROM]       = scsi_io_lba[95:64];
assign sd_lba[5]              = 32'd0;
assign sd_lba[VD_FLOPPY]      = flp_sd_wr ? flp_wr_lba : flp_sd_lba;
assign sd_blk_cnt[VD_SCSI0]   = scsi_io_blk_cnt[5:0];
assign sd_blk_cnt[VD_SCSI1]   = scsi_io_blk_cnt[11:6];
assign sd_blk_cnt[VD_PRAM]    = 6'd0;
assign sd_blk_cnt[3]          = 6'd0;
assign sd_blk_cnt[VD_CDROM]   = 6'd0;
assign sd_blk_cnt[5]          = 6'd0;
assign sd_blk_cnt[VD_FLOPPY]  = 6'd0;
assign sd_buff_din[VD_SCSI0]  = scsi_sd_buff_din[15:0];
assign sd_buff_din[VD_SCSI1]  = scsi_sd_buff_din[31:16];
assign sd_buff_din[VD_PRAM]   = pram_sd_din;
assign sd_buff_din[3]         = 16'd0;
assign sd_buff_din[VD_CDROM]  = scsi_sd_buff_din[47:32];
assign sd_buff_din[5]         = 16'd0;
assign sd_buff_din[VD_FLOPPY] = flp_sd_din;
assign sd_rd = {flp_sd_rd, 1'b0, scsi_io_rd[2], 1'b0, pram_sd_rd, scsi_io_rd[1:0]};
assign sd_wr = {flp_sd_wr, 1'b0, 1'b0, 1'b0, pram_sd_wr, scsi_io_wr[1:0]};   // the CD never writes

wire [15:0] menumask;

hps_io #(.CONF_STR(CONF_STR), .WIDE(1), .VDNUM(7)) hps_io
(
	.clk_sys(clk_sys),
	.HPS_BUS(HPS_BUS),
	.EXT_BUS(),
	.gamma_bus(),

	.buttons(buttons),
	.status(status),
	.status_menumask(menumask),

	.ps2_key(ps2_key),
	.ps2_mouse(ps2_mouse),
	.TIMESTAMP(TIMESTAMP),

	.img_mounted(img_mounted),
	.img_readonly(img_readonly),
	.img_size(img_size),
	.sd_lba(sd_lba),
	.sd_blk_cnt(sd_blk_cnt),
	.sd_rd(sd_rd),
	.sd_wr(sd_wr),
	.sd_ack(sd_ack),
	.sd_buff_addr(sd_buff_addr),
	.sd_buff_dout(sd_buff_dout),
	.sd_buff_din(sd_buff_din),
	.sd_buff_wr(sd_buff_wr),

	.ioctl_download(ioctl_download),
	.ioctl_index(ioctl_index),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_wait(ioctl_wait)
);

///////////////////////   CLOCKS   ///////////////////////////////
// rtl/pll: clk_sys is 2 x C16M = 31.3344 MHz; clk_mem is 3 x clk_sys for the
// SDRAM, phase-locked, and also clocks the optional DDR3 port;
// clk_sdc drives the SDRAM clock. The diagnostic fixes clk_cap at A
// throughout training and ROM download. phi1
// and phi2 mark C16M's edges, one clk_sys each, alternating.

wire clk_sys, clk_mem, clk_sdc, clk_cap, pll_locked;
reg memory_pll_reset = 1'b1;
always @(posedge CLK_50M) memory_pll_reset <= 1'b0;
pll pll
(
	.refclk(CLK_50M),
	.rst(memory_pll_reset),
	.outclk_0(clk_sys),
	.outclk_1(clk_mem),
	.outclk_2(clk_sdc),
	.outclk_3(clk_cap),
	.locked(pll_locked)
);

reg phi = 0;
always @(posedge clk_sys) phi <= ~phi;
wire phi1 = ~phi;
wire phi2 = phi;

reg [1:0] lock_s = 0;
always @(posedge clk_sys) lock_s <= {lock_s[0], pll_locked};

// The dot clock (MacLC_MiSTer's rtl/pll_video): one output whose C0 divider
// is reprogrammed for the monitor, 25.175 MHz (640x480) or 15.664 MHz
// (512x384).  CLK_VIDEO must be a raw PLL output, so the rate changes by
// reconfiguration, not a clock mux.  The static setting is the fastest
// rate (58.742 MHz) so timing covers every one; a 640x480 boot needs no
// reconfiguration.  pix_quiet holds scanout from a pending retarget until
// ~84 ms after it, so the HDMI side only ever measures whole frames.
wire clk_vid, pll_video_locked;
wire [63:0] reconfig_to_pll, reconfig_from_pll;
pll_video pllv
(
	.refclk(CLK_50M),
	.rst(1'b0),
	.outclk_0(clk_vid),
	.locked(pll_video_locked),
	.reconfig_to_pll(reconfig_to_pll),
	.reconfig_from_pll(reconfig_from_pll)
);

wire        pixcfg_waitrequest;
reg         pixcfg_write;
reg   [5:0] pixcfg_address;
reg  [31:0] pixcfg_data;
pll_cfg pll_video_cfg
(
	.mgmt_clk(CLK_50M),
	.mgmt_reset(0),
	.mgmt_waitrequest(pixcfg_waitrequest),
	.mgmt_read(0),
	.mgmt_readdata(),
	.mgmt_write(pixcfg_write),
	.mgmt_address(pixcfg_address),
	.mgmt_writedata(pixcfg_data),
	.reconfig_to_pll(reconfig_to_pll),
	.reconfig_from_pll(reconfig_from_pll)
);

// C0: {[22:18] counter 0, [17] odd, [16] bypass, [15:8] high, [7:0] low}
// (sys/pll_cfg/altera_pll_reconfig_core.v)
reg   [3:0] monitor_id = 4'h6;
wire [31:0] pix_c0 = (monitor_id == 4'h2) ? 32'h00021716 :   // /45 = 15.664 MHz
                                            32'h00000E0E;    // /28 = 25.175 MHz
reg pix_quiet = 1'b0;
always @(posedge CLK_50M) begin : pix_reconfig
	reg [21:0] settle = 22'd0;
	reg [31:0] c0_cur = 32'h00000E0E;
	reg [31:0] c0_s1, c0_s2;
	reg  [2:0] state = 0;
	c0_s1 <= pix_c0;
	c0_s2 <= c0_s1;
	if (c0_s2 == c0_s1 && c0_s2 != c0_cur) begin
		settle    <= 22'h3FFFFF;
		pix_quiet <= 1'b1;
	end else if (settle != 0) begin
		settle    <= settle - 1'd1;
	end else begin
		pix_quiet <= 1'b0;
	end
	if (!pixcfg_waitrequest) begin
		pixcfg_write <= 0;
		if (pll_video_locked) begin
			if (state) state <= state + 1'd1;
			case (state)
				0: if (c0_s2 == c0_s1 && c0_s2 != c0_cur) begin
						c0_cur <= c0_s2;
						state  <= 1;
					end
				1: begin pixcfg_address <= 0; pixcfg_data <= 0;      pixcfg_write <= 1; end // polled mode
				3: begin pixcfg_address <= 5; pixcfg_data <= c0_cur; pixcfg_write <= 1; end // C0 counter
				5: begin pixcfg_address <= 2; pixcfg_data <= 0;      pixcfg_write <= 1; end // start
			endcase
		end
	end
end

///////////////////////   RESET   ////////////////////////////////
// Held from configuration until boot0.rom has been streamed, while any
// download runs, until the SDRAM's power-up ladder is done, until the saved
// PRAM is in (pram's ready), and on the framework's, the OSD's and the
// user button's reset.  The CPU's RESET instruction resets the peripherals
// only (lcii_machine's reset_out_n).

reg machine_reset_n = 0;
reg rom_loaded = 0;
always @(posedge clk_sys) if (ioctl_download && ioctl_index[7:0] == 8'h00) rom_loaded <= 1'b1;

wire        sdram_ready, pram_ready, pram_restart;
reg  [15:0] rst_cnt = '1;
always @(posedge clk_sys) begin
	if (!lock_s[1] || !rom_loaded || !sdram_ready || status[0] || buttons[1] || RESET || ioctl_download ||
	    !pram_ready || pram_restart) begin
		rst_cnt <= '1;
		machine_reset_n <= 0;
	end else if (rst_cnt != 0) rst_cnt <= rst_cnt - 1'd1;
	else machine_reset_n <= 1;
end

// Memory and monitor change only while the machine is held (a power-off
// job on the real board); the OSD shows them pending until then.
// Memory: the 4 MB on the board plus no SIMMs, a 2 MB pair, or an 8 MB pair
// (the ROM then maps only 2 MB of the board).
reg [1:0] simm_size = 0;
reg [2:0] cfg_latched = 0;
always @(posedge clk_sys) if (!machine_reset_n) begin
	simm_size   <= (status[3:2] == 2'd1) ? 2'd1 : (status[3:2] == 2'd2) ? 2'd3 : 2'd0;
	monitor_id  <= status[10] ? 4'h2 : 4'h6;   // 12" RGB : 640x480
	cfg_latched <= {status[10], status[3:2]};
end
assign menumask[0] = cfg_latched != {status[10], status[3:2]};

// The programmer's switch: the OSD's "Interrupt" holds NMI for ~2 ms
// (IPL 7 is edge-triggered on the 68030).
reg        nmi_q = 0;
reg [15:0] nmi_cnt = 0;
always @(posedge clk_sys) begin
	nmi_q <= status[5];
	if (status[5] && !nmi_q) nmi_cnt <= '1;
	else if (nmi_cnt != 0)   nmi_cnt <= nmi_cnt - 1'd1;
end

// "Swap Alt/Win keys": Alt gives Option and the Windows keys Command (the
// Mac labelling) instead of the positional default.
wire  [8:0] key_sc = ps2_key[8:0];
wire [10:0] ps2_key_m = {ps2_key[10:9], !status[14] ? key_sc :
                         key_sc == 9'h011 ? 9'h11F : key_sc == 9'h111 ? 9'h127 :
                         key_sc == 9'h11F ? 9'h011 : key_sc == 9'h127 ? 9'h111 : key_sc};

///////////////////////   PERSISTENT PRAM   //////////////////////
// Egret's 256 bytes in one sector of the SC2 image: loaded when the image
// mounts, saved ~2 s after the Mac's last PRAM write and when the OSD opens,
// wiped from the OSD.

wire        pram_h_we, pram_wr;
wire  [7:0] pram_h_addr, pram_h_wdata, pram_h_raddr, pram_h_rdata;

pram pram (
	.clk(clk_sys), .reset(!lock_s[1]),
	.osd_open(OSD_STATUS), .wipe(status[6]),
	.img_mounted(img_mounted[VD_PRAM]), .img_present(img_size != 64'd0),
	.sd_rd(pram_sd_rd), .sd_wr(pram_sd_wr), .sd_ack(sd_ack[VD_PRAM]), .sd_buff_addr(sd_buff_addr[7:0]),
	.sd_buff_dout(sd_buff_dout), .sd_buff_wr(sd_buff_wr), .sd_buff_din(pram_sd_din),
	.h_we(pram_h_we), .h_addr(pram_h_addr), .h_wdata(pram_h_wdata), .h_raddr(pram_h_raddr),
	.h_rdata(pram_h_rdata), .pram_wr(pram_wr),
	.ready(pram_ready), .restart(pram_restart), .dbg());

///////////////////////   ROM DOWNLOAD   /////////////////////////
// boot0.rom (or the OSD's Load ROM), the 512 KB LC II ROM, into the SDRAM's
// ROM region (24 MB, where the V8 reads it) as big-endian words.  Each word
// holds the HPS (ioctl_wait) until the memory has taken it.

reg         dl_req = 0;
reg  [23:0] dl_addr;
reg  [15:0] dl_data;
wire        dl_ack;
assign ioctl_wait = dl_req;

always @(posedge clk_sys) begin
	if (ioctl_wr && ioctl_download && ioctl_index[7:0] == 8'h00) begin
		dl_req  <= 1;
		dl_addr <= 24'hC00000 + ioctl_addr[19:1];
		dl_data <= {ioctl_dout[7:0], ioctl_dout[15:8]};   // byte 0 is the low half of the HPS word
	end else if (dl_req && dl_ack) dl_req <= 0;
end

///////////////////////   THE FLOPPY   ///////////////////////////
// The internal drive's disk: the loader streams the mounted image into
// SDRAM at word $800000 and says when a whole disk is in; the encoder lays
// the head's cylinder out, a bit a cell, into the track buffers the drive
// plays; the decoder and SD writer take written cylinders back to the
// image.  They run on the PLL's lock: a reset keeps the disk in.

wire        flp_reset_n = lock_s[1];
wire        disk_in, img_ds, img_800k, img_tags, img_mfm, img_hd, flp_readonly, flp_loading, disk_eject;
wire  [6:0] disk_cyl, trk_cyl;
wire        trk_valid, trk_side, trk_bit;
wire [17:0] trk_addr;
wire        ld_req, ld_ack, en_req, en_ack;
wire [23:0] ld_addr, en_addr;
wire [15:0] ld_wdata, en_rdata;
wire        dk_req, dk_we, dk_ack;
wire [23:0] dk_addr;
wire [15:0] dk_wdata, dk_rdata;
wire        disk_wprot = flp_readonly;
wire        trk_we, trk_wbit, arc_done, arc_side, arc_whole;
wire [17:0] trk_cells, arc_start, arc_end;
wire        enc_hold, enc_idle, dec_bit, ds_eff, flp_dc42;
wire [18:0] dec_addr;
wire  [5:0] hdr_addr;
wire [15:0] hdr_data;
wire [12:0] flp_blks;
wire        de_req, de_ack, wr_req, wr_ack, cm_done, cm_ready;
wire [23:0] de_addr, wr_addr;
wire [15:0] de_wdata, wr_rdata;
wire [11:0] cm_blk;

flp_loader flp_loader
(
	.clk(clk_sys), .reset_n(flp_reset_n),
	.img_mounted(img_mounted[VD_FLOPPY]), .img_size(img_size), .img_readonly(img_readonly),
	.sd_lba(flp_sd_lba), .sd_rd(flp_sd_rd), .sd_ack(sd_ack[VD_FLOPPY]),
	.sd_buff_addr(sd_buff_addr[7:0]), .sd_buff_dout(sd_buff_dout), .sd_buff_wr(sd_buff_wr),
	.mem_req(ld_req), .mem_addr(ld_addr), .mem_wdata(ld_wdata), .mem_ack(ld_ack),
	.eject(disk_eject), .mac_reset_n(machine_reset_n),
	.disk_in(disk_in), .img_ds(img_ds), .img_800k(img_800k), .img_tags(img_tags),
	.img_mfm(img_mfm), .img_hd(img_hd),
	.readonly(flp_readonly), .loading(flp_loading),
	.hdr_addr(hdr_addr), .hdr_data(hdr_data), .is_dc42(flp_dc42), .file_blks(flp_blks),
	.dbg()
);

flp_encoder flp_encoder
(
	.clk(clk_sys), .reset_n(flp_reset_n),
	.disk_in(disk_in), .img_ds(ds_eff), .img_tags(img_tags), .img_800k(img_800k),
	.img_mfm(img_mfm), .img_hd(img_hd),
	.cyl(disk_cyl), .trk_cyl(trk_cyl), .trk_valid(trk_valid),
	.trk_addr(trk_addr), .trk_side(trk_side), .trk_bit(trk_bit),
	.trk_we(trk_we), .trk_wbit(trk_wbit), .hold(enc_hold), .dec_addr(dec_addr), .dec_bit(dec_bit), .enc_idle(enc_idle),
	.mem_req(en_req), .mem_addr(en_addr), .mem_rdata(en_rdata), .mem_ack(en_ack),
	.dbg()
);

flp_decoder flp_decoder
(
	.clk(clk_sys), .reset_n(flp_reset_n),
	.disk_in(disk_in), .loading(flp_loading), .write_ok(!disk_wprot),
	.img_ds(img_ds), .img_800k(img_800k), .img_tags(img_tags), .img_mfm(img_mfm), .img_hd(img_hd), .ds_eff(ds_eff),
	.arc_done(arc_done), .arc_side(arc_side), .arc_start(arc_start), .arc_end(arc_end),
	.arc_whole(arc_whole), .trk_cells(trk_cells), .cyl(disk_cyl),
	.dec_addr(dec_addr), .dec_bit(dec_bit), .enc_idle(enc_idle), .hold(enc_hold),
	.mem_req(de_req), .mem_addr(de_addr), .mem_wdata(de_wdata), .mem_ack(de_ack),
	.cm_done(cm_done), .cm_blk(cm_blk), .cm_ready(cm_ready),
	.dbg()
);

flp_sdwriter flp_sdwriter
(
	.clk(clk_sys), .reset_n(flp_reset_n),
	.img_mounted(img_mounted[VD_FLOPPY]), .loading(flp_loading), .write_ok(!disk_wprot),
	.dc42(flp_dc42), .img_tags(img_tags), .img_800k(img_800k), .file_blks(flp_blks),
	.cm_done(cm_done), .cm_blk(cm_blk), .cm_ready(cm_ready),
	.flush_req(disk_eject),
	.hdr_addr(hdr_addr), .hdr_data(hdr_data),
	.mem_req(wr_req), .mem_addr(wr_addr), .mem_rdata(wr_rdata), .mem_ack(wr_ack),
	.sd_lba(flp_wr_lba), .sd_wr(flp_sd_wr), .sd_ack(sd_ack[VD_FLOPPY]),
	.sd_buff_addr(sd_buff_addr[7:0]), .sd_buff_din(flp_sd_din),
	.busy(), .dbg()
);

// one drive: the second drive's ports idle
flp_dkmux flp_dkmux
(
	.clk(clk_sys), .reset_n(flp_reset_n),
	.ld0_req(ld_req), .ld0_addr(ld_addr), .ld0_wdata(ld_wdata), .ld0_ack(ld_ack),
	.en0_req(en_req), .en0_addr(en_addr), .en0_rdata(en_rdata), .en0_ack(en_ack),
	.ld1_req(1'b0), .ld1_addr(24'd0), .ld1_wdata(16'd0), .ld1_ack(),
	.en1_req(1'b0), .en1_addr(24'd0), .en1_rdata(), .en1_ack(),
	.de0_req(de_req), .de0_addr(de_addr), .de0_wdata(de_wdata), .de0_ack(de_ack),
	.wr0_req(wr_req), .wr0_addr(wr_addr), .wr0_rdata(wr_rdata), .wr0_ack(wr_ack),
	.de1_req(1'b0), .de1_addr(24'd0), .de1_wdata(16'd0), .de1_ack(),
	.wr1_req(1'b0), .wr1_addr(24'd0), .wr1_rdata(), .wr1_ack(),
	.dk_req(dk_req), .dk_we(dk_we), .dk_addr(dk_addr), .dk_wdata(dk_wdata), .dk_rdata(dk_rdata), .dk_ack(dk_ack)
);

///////////////////////   SDRAM   ////////////////////////////////
// rtl/sdram.v.  Its reset is the PLL's lock alone: the ladder is
// content-preserving, so the ROM stays in SDRAM across resets.

wire        mem_start, mem_req, mem_we, mem_ack;
wire [24:0] mem_addr;
wire  [3:0] mem_be;
wire [31:0] mem_wdata, mem_rdata;
wire [1:0] cap_ok;
wire cpu_released, cpu_halted, ariel_written, visible_write;
wire [2:0] cpu_fc;

// Download and training survive an OSD reset. Both training passes run at A.
reg rom_last = 0;
always @(posedge clk_sys) begin
	if (ioctl_wr && ioctl_download && ioctl_index[7:0] == 0 && ioctl_addr == 0)
		rom_last <= 0;
	else if (dl_req && dl_ack && dl_addr == 24'hC3FFFF)
		rom_last <= 1;
end

// Observe the same acknowledged longwords as V8. Register the sample
// before comparing so the comparators stay off the memory clock crossing.
reg [1:0] vector_read;
reg [31:0] vector_data;
reg header_ok, pc_ok, rom_read, post_read, vram_seen, audio_seen, halt_seen;
always @(posedge clk_sys) begin
	vector_data <= mem_rdata;
	if (!machine_reset_n) begin
		vector_read <= 0;
		header_ok <= 0;
		pc_ok <= 0;
		rom_read <= 0;
		post_read <= 0;
		vram_seen <= 0;
		audio_seen <= 0;
		halt_seen <= 0;
	end else begin
		vector_read <= 0;
		if (phi1 && cpu_released && mem_req && mem_ack && !mem_we && mem_addr[24:17] == 8'h30) begin
			rom_read <= 1;
			// Count program fetches at ROM offset $3E10 on the normal
			// post-chime path. Exclude data reads during the ROM checksum.
			if (cpu_fc[1:0] == 2'b10 && mem_addr == 25'h600F84) post_read <= 1;
			vector_read <= {mem_addr == 25'h600001, mem_addr == 25'h600000};
		end
		if (vector_read[0] && vector_data == 32'h35C28F5F) header_ok <= 1;
		if (vector_read[1] && vector_data == 32'h0000002A) pc_ok <= 1;
		if (visible_write) vram_seen <= 1;
		if (|asc_audio) audio_seen <= 1;
		if (cpu_released && cpu_halted) halt_seen <= 1;
	end
end
assign menumask[15:1] = {post_read, audio_seen, halt_seen, ariel_written, vram_seen, pc_ok, header_ok,
	rom_read, cpu_released, machine_reset_n, pram_ready, sdram_ready && (&cap_ok),
	sdram_ready, rom_last, rom_loaded};

`ifdef MACLCII_IIE
wire        iie_req, iie_we, iie_ack;
wire [22:0] iie_addr;
wire  [3:0] iie_be;
wire [31:0] iie_wdata, iie_rdata;
`endif

sdram sdram
(
	// Keep the training workload but run every pass at the same phase.
	.clk(clk_mem), .clk_sdc(clk_sdc), .clk_cap(clk_cap), .cap_ready(1'b1), .phi(phi), .reset_n(pll_locked),
	.ready(sdram_ready), .cap_sel(), .cap_ok(cap_ok), .cap_fail_a(), .cap_fail_b(),
	.c1_ok(), .c1_fail(),
	.cpu_start(mem_start), .cpu_req(mem_req), .cpu_we(mem_we), .cpu_addr(mem_addr),
	.cpu_be(mem_be), .cpu_wdata(mem_wdata), .cpu_rdata(mem_rdata), .cpu_ack(mem_ack),
	.dl_req(dl_req), .dl_addr(dl_addr), .dl_data(dl_data), .dl_ack(dl_ack),
	.dk_req(dk_req), .dk_we(dk_we), .dk_addr(dk_addr), .dk_wdata(dk_wdata), .dk_rdata(dk_rdata), .dk_ack(dk_ack),
`ifdef MACLCII_IIE
	.vr_req(iie_req), .vr_we(iie_we), .vr_addr(iie_addr), .vr_be(iie_be),
	.vr_wdata(iie_wdata), .vr_rdata(iie_rdata), .vr_ack(iie_ack),
`else
	.vr_req(1'b0), .vr_we(1'b0), .vr_addr(23'd0), .vr_be(4'd0), .vr_wdata(32'd0), .vr_rdata(), .vr_ack(),
`endif
	.raw_req(1'b0), .raw_ctl(64'd0), .raw_addr(24'd0), .raw_chip(1'b0), .raw_ack(),
	.dbg_dqm_force(1'b0), .dbg_wr(),
	.sd_clk(SDRAM_CLK), .sd_cke(SDRAM_CKE), .sd_addr(SDRAM_A), .sd_ba(SDRAM_BA), .sd_dq(SDRAM_DQ),
	.sd_dqm({SDRAM_DQMH, SDRAM_DQML}), .sd_cs_n(SDRAM_nCS), .sd_ras_n(SDRAM_nRAS),
	.sd_cas_n(SDRAM_nCAS), .sd_we_n(SDRAM_nWE)
);

///////////////////////   THE MACHINE   //////////////////////////

wire       hsync, vsync, hblank, vblank, de, ce_pix;
wire [7:0] vga_r, vga_g, vga_b;

assign DDRAM_CLK = clk_mem;

// The scaler has a separate port. Default to the dual-clock M10K copy.
`ifdef LCII_DDR3_VIDEO
localparam bit ONCHIP_VIDEO = 1'b0;
`else
localparam bit ONCHIP_VIDEO = 1'b1;
`endif

`ifdef LCII_DISABLE_VRAM_DDR3
localparam bit VRAM_DDR3_ENABLED = 1'b0;
`else
localparam bit VRAM_DDR3_ENABLED = !ONCHIP_VIDEO;
`endif

wire vram_ddr_read, vram_ddr_write;
assign DDRAM_RD = VRAM_DDR3_ENABLED && vram_ddr_read;
assign DDRAM_WE = VRAM_DDR3_ENABLED && vram_ddr_write;

lcii_machine #(.CDROM_EN(CDROM_EN), .ONCHIP_VIDEO(ONCHIP_VIDEO)) machine
(
	.clk(clk_sys), .clk_k(1'b0), .phi1(phi1), .phi2(phi2), .reset_n(machine_reset_n), .simm_size(simm_size),
	.mem_start(mem_start), .mem_req(mem_req), .mem_we(mem_we), .mem_addr(mem_addr),
	.mem_be(mem_be), .mem_wdata(mem_wdata), .mem_rdata(mem_rdata), .mem_ack(mem_ack),
`ifdef MACLCII_IIE
	.iie_ready(lock_s[1] && sdram_ready), .iie_req(iie_req), .iie_we(iie_we),
	.iie_addr(iie_addr), .iie_be(iie_be), .iie_wdata(iie_wdata), .iie_rdata(iie_rdata), .iie_ack(iie_ack),
`endif
	.nmi_n(nmi_cnt == 0), .pace_en(1'b1), .monitor_id(monitor_id),
	.ps2_key(ps2_key_m), .ps2_mouse(ps2_mouse), .osd_chord(3'b000), .capslock(), .timestamp(TIMESTAMP),
	.pram_h_we(pram_h_we), .pram_h_addr(pram_h_addr), .pram_h_wdata(pram_h_wdata), .pram_h_raddr(pram_h_raddr),
	.pram_h_rdata(pram_h_rdata), .pram_wr(pram_wr),
	.disk_in(disk_in), .disk_eject(disk_eject), .disk_cyl(disk_cyl), .trk_cyl(trk_cyl), .trk_valid(trk_valid),
	.trk_addr(trk_addr), .trk_side(trk_side), .trk_bit(trk_bit),
	.disk_wprot(disk_wprot), .disk_hd(img_hd), .trk_we(trk_we), .trk_wbit(trk_wbit), .trk_cells(trk_cells),
	.arc_done(arc_done), .arc_side(arc_side), .arc_start(arc_start), .arc_end(arc_end), .arc_whole(arc_whole),
	.scsi_img_mounted({img_mounted[VD_CDROM], img_mounted[VD_SCSI1], img_mounted[VD_SCSI0]}),
	.scsi_img_blocks(img_size[40:9]),
	.scsi_io_lba(scsi_io_lba), .scsi_io_rd(scsi_io_rd), .scsi_io_wr(scsi_io_wr), .scsi_io_blk_cnt(scsi_io_blk_cnt),
	.scsi_io_ack({sd_ack[VD_CDROM], sd_ack[VD_SCSI1], sd_ack[VD_SCSI0]}),
	.scsi_sd_buff_addr(sd_buff_addr), .scsi_sd_buff_dout(sd_buff_dout), .scsi_sd_buff_din(scsi_sd_buff_din),
	.scsi_sd_buff_wr(sd_buff_wr),
	.scc_port_in(6'b110_110), .scc_port_out(),   // both serial ports empty
	.dbg_addr(), .dbg_fc(cpu_fc), .dbg_as_n(), .dbg_berr(), .dbg_halted(cpu_halted),
	.dbg_cpu_reset_n(cpu_released), .dbg_ariel_written(ariel_written), .dbg_visible_write(visible_write),
	.video_diag(status[16:15]),
	.audio(asc_audio), .reset_out_n(), .dbg_regs(),
	.clk_pix(clk_vid), .pix_hold(!pll_video_locked || pix_quiet),
	.hsync(hsync), .vsync(vsync), .hblank(hblank), .vblank(vblank), .de(de), .ce_pix(ce_pix),
	.vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b),
	.clk_mem(clk_mem),
	.ddr_address(DDRAM_ADDR), .ddr_burstcount(DDRAM_BURSTCNT), .ddr_writedata(DDRAM_DIN),
	.ddr_byteenable(DDRAM_BE), .ddr_read(vram_ddr_read), .ddr_write(vram_ddr_write),
	.ddr_waitrequest(!VRAM_DDR3_ENABLED || DDRAM_BUSY),
	.ddr_readdatavalid(VRAM_DDR3_ENABLED && DDRAM_DOUT_READY), .ddr_readdata(DDRAM_DOUT)
);

assign LED_DISK = {1'b0, flp_loading | (|sd_ack)};

///////////////////////   VIDEO   ////////////////////////////////
// A pixel every clk_vid clock.  Both monitors are 4:3.

assign CLK_VIDEO = clk_vid;
assign CE_PIXEL  = ce_pix;

wire [1:0] ar = status[8:7];
video_freak video_freak
(
	.*,
	.VGA_DE_IN(de),
	.ARX((!ar) ? 12'd4 : (ar - 1'd1)),
	.ARY((!ar) ? 12'd3 : 12'd0),
	.CROP_SIZE(12'd0),
	.CROP_OFF(5'd0),
	.SCALE({1'b0, status[13:12]})
);

assign VGA_HS = hsync;
assign VGA_VS = vsync;
assign VGA_R  = vga_r;
assign VGA_G  = vga_g;
assign VGA_B  = vga_b;

endmodule
