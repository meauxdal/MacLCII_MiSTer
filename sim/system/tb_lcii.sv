// tb_lcii.sv - lcii_machine running the LC II ROM, for comparison against
// MAME's maclc2 (sim/system/run.sh).
//
// Memory is a behavioral model of sdram.v's CPU port: cpu_ack is a level
// raised two clocks into cpu_req and held until cpu_req drops; a write
// lands on the rising acknowledge.  The DDR3 port answers every read with
// zeros at once.  Egret's ROM is loaded from rtl/egret, so run from the
// repo root.
//
// Plusargs
//   +ROM=<file>     512 KB LC II ROM (default releases/boot0.rom)
//   +MS=<n>         simulated milliseconds (default 85, past Egret reset)
//   +TRACE=<file>   one line per instruction: its address, as MAME's trace
//   +ETRACE=<file>  the same for Egret's HC05
//   +SIMM=<n>       simm_size (default 0: 4 MB on board, no SIMM)
//   +SCSI=<file>    raw 512-byte sectors on read-only SCSI ID 0. Finish on the
//                   first verified sector read or fail when +MS expires.

`timescale 1ns/1ps

module tb_lcii;
  // clk_sys 31.3344 MHz; clk_mem 3x, in phase; the dot clock 25.175 MHz
  reg clk = 0, clk_mem = 0, clk_pix = 0;
  always #(31.914/2) clk = !clk;
  initial forever begin
    #(31.914/6) clk_mem = 1;
    #(31.914/6) clk_mem = 0;
  end
  always #(39.722/2) clk_pix = !clk_pix;

  reg phi = 0;
  always @(posedge clk) phi <= !phi;

  reg reset_n = 0;

  wire        mem_start, mem_req, mem_we;
  wire [24:0] mem_addr;
  wire  [3:0] mem_be;
  wire [31:0] mem_wdata;
  reg  [31:0] mem_rdata = 0;
  reg         mem_ack = 0;

  wire [28:0] ddr_address;
  wire  [7:0] ddr_burstcount;
  wire        ddr_read, ddr_write;
  reg         ddr_rvalid = 0;
  reg   [7:0] ddr_left = 0;

  reg   [1:0] simm_size = 0;
  reg         scsi_mount = 0, scsi_ack = 0, scsi_buf_wr = 0;
  reg  [31:0] scsi_blocks = 0;
  reg  [12:0] scsi_buf_addr = 0;
  reg  [15:0] scsi_buf_data = 0;
  wire [95:0] scsi_lba;
  wire  [2:0] scsi_rd, scsi_wr;
  wire [17:0] scsi_blk_cnt;

  lcii_machine #(.CDROM_EN(0)) m (
    .clk(clk), .clk_k(1'b0), .phi1(!phi), .phi2(phi), .reset_n(reset_n), .simm_size(simm_size),
    .mem_start(mem_start), .mem_req(mem_req), .mem_we(mem_we), .mem_addr(mem_addr),
    .mem_be(mem_be), .mem_wdata(mem_wdata), .mem_rdata(mem_rdata), .mem_ack(mem_ack),
    .nmi_n(1'b1), .pace_en(1'b1), .monitor_id(4'h6),
    .ps2_key(11'd0), .ps2_mouse(25'd0), .osd_chord(3'b000), .capslock(), .timestamp(33'd0),
    .pram_h_we(1'b0), .pram_h_addr(8'd0), .pram_h_wdata(8'd0), .pram_h_raddr(8'd0),
    .pram_h_rdata(), .pram_wr(),
    .disk_in(1'b0), .disk_eject(), .disk_cyl(), .trk_cyl(7'd0), .trk_valid(1'b0),
    .trk_addr(), .trk_side(), .trk_bit(1'b0),
    .disk_wprot(1'b1), .disk_hd(1'b0), .trk_we(), .trk_wbit(), .trk_cells(),
    .arc_done(), .arc_side(), .arc_start(), .arc_end(), .arc_whole(),
    .scsi_img_mounted({2'b00, scsi_mount}), .scsi_img_blocks(scsi_blocks),
    .scsi_io_lba(scsi_lba), .scsi_io_rd(scsi_rd), .scsi_io_wr(scsi_wr), .scsi_io_blk_cnt(scsi_blk_cnt),
    .scsi_io_ack({2'b00, scsi_ack}), .scsi_sd_buff_addr(scsi_buf_addr),
    .scsi_sd_buff_dout(scsi_buf_data), .scsi_sd_buff_din(), .scsi_sd_buff_wr(scsi_buf_wr),
    .scc_port_in(6'b110_110), .scc_port_out(),
    .dbg_addr(), .dbg_fc(), .dbg_as_n(), .dbg_berr(), .dbg_halted(),
    .dbg_cpu_reset_n(), .dbg_ariel_written(), .dbg_visible_write(), .video_diag(2'b00),
    .audio(), .reset_out_n(), .dbg_regs(),
    .clk_pix(clk_pix), .pix_hold(1'b0),
    .hsync(), .vsync(), .hblank(), .vblank(), .de(), .ce_pix(),
    .vga_r(), .vga_g(), .vga_b(),
    .clk_mem(clk_mem),
    .ddr_address(ddr_address), .ddr_burstcount(ddr_burstcount), .ddr_writedata(),
    .ddr_byteenable(), .ddr_read(ddr_read), .ddr_write(ddr_write),
    .ddr_waitrequest(1'b0), .ddr_readdatavalid(ddr_rvalid), .ddr_readdata(64'd0)
  );

  // SDRAM: 32 MB as longwords; the ROM at 24 MB
  reg [31:0] ram [0:(1<<23)-1];
  reg  [1:0] req_n = 0;
  always @(posedge clk) begin
    req_n <= mem_req ? (req_n == 2'd3 ? 2'd3 : req_n + 2'd1) : 2'd0;
    if (!mem_req) mem_ack <= 0;
    else if (req_n >= 2'd1 && !mem_ack) begin
      mem_ack <= 1;
      if (mem_we) begin
        if (mem_be[3]) ram[mem_addr[22:0]][31:24] <= mem_wdata[31:24];
        if (mem_be[2]) ram[mem_addr[22:0]][23:16] <= mem_wdata[23:16];
        if (mem_be[1]) ram[mem_addr[22:0]][15:8]  <= mem_wdata[15:8];
        if (mem_be[0]) ram[mem_addr[22:0]][7:0]   <= mem_wdata[7:0];
      end else mem_rdata <= ram[mem_addr[22:0]];
    end
  end

  // DDR3: reads return zeros, one beat a clock
  always @(posedge clk_mem) begin
    ddr_rvalid <= 0;
    if (ddr_left != 0) begin ddr_rvalid <= 1; ddr_left <= ddr_left - 8'd1; end
    else if (ddr_read) ddr_left <= ddr_burstcount;
  end

  // Instruction trace: the kernel's opcode_pc at each decode
  integer tf = 0;
  wire        k_dec  = m.cpu.kernel.decodeopc;
  wire        k_ena  = m.cpu.kernel.clkena_in;
  wire [31:0] k_opc  = m.cpu.kernel.opcode_pc;
  longint     n_insn = 0;
  always @(posedge clk) if (reset_n) begin
    if (k_ena && k_dec) begin
      n_insn <= n_insn + 1;
      if (tf != 0) $fdisplay(tf, "%08X", k_opc);
    end
  end

  // Bus errors, as they're signalled
  reg berr_q = 0;
  always @(posedge clk) begin
    berr_q <= m.dbg_berr;
    if (m.dbg_berr && !berr_q)
      $display("%0t ns: bus error at %08X fc %0d, insn %08X", $time / 1000, m.dbg_addr, m.dbg_fc, k_opc);
  end

  // Egret trace: the HC05's PC at each opcode fetch
  integer ef = 0;
  always @(posedge clk)
    if (ef != 0 && m.egret.cen && m.egret.u_cpu.mainFSM == 4'h2) $fdisplay(ef, "%04X", m.egret.u_cpu.regPC);

  string scsi_file;
  integer scsi_fd = 0;
  bit [7:0] first_sector [512];
  bit read_started = 0, status_good = 0, command_complete = 0;
  reg [31:0] first_lba;
  integer bytes_checked = 0, dma_reads = 0;

  initial begin : scsi_image
    integer size, low_byte, high_byte;
    if ($value$plusargs("SCSI=%s", scsi_file)) begin
      scsi_fd = $fopen(scsi_file, "rb");
      if (scsi_fd == 0) $fatal(1, "cannot open SCSI image %s", scsi_file);
      if ($fseek(scsi_fd, 0, 2) != 0) $fatal(1, "cannot seek in SCSI image");
      size = $ftell(scsi_fd);
      if (size < 512 || size % 512 != 0) $fatal(1, "SCSI image must contain whole 512-byte sectors");
      scsi_blocks = size / 512;
      $display("SCSI ID 0: %s (%0d sectors, read-only)", scsi_file, scsi_blocks);
      wait (reset_n);
      @(negedge clk);
      scsi_mount = 1;
      @(negedge clk);
      scsi_mount = 0;

      forever begin
        wait (scsi_rd[0]);
        @(negedge clk);
        if (scsi_lba[31:0] >= scsi_blocks || scsi_blk_cnt[5:0] != 0)
          $fatal(1, "invalid SCSI block read at LBA %0d, count %0d",
                 scsi_lba[31:0], scsi_blk_cnt[5:0]);
        if ($fseek(scsi_fd, scsi_lba[31:0] * 512, 0) != 0)
          $fatal(1, "cannot seek to SCSI LBA %0d", scsi_lba[31:0]);
        if (!read_started) begin
          first_lba = scsi_lba[31:0];
          $display("%0d ns: SCSI first read at LBA %0d, PC %08X", $time, first_lba, k_opc);
        end
        scsi_ack = 1;
        scsi_buf_wr = 1;
        for (integer word_index = 0; word_index < 256; word_index++) begin
          low_byte = $fgetc(scsi_fd);
          high_byte = $fgetc(scsi_fd);
          if (low_byte < 0 || high_byte < 0) $fatal(1, "short SCSI image read");
          scsi_buf_addr = 13'(word_index);
          scsi_buf_data = {high_byte[7:0], low_byte[7:0]};
          if (!read_started) begin
            first_sector[2 * word_index] = low_byte[7:0];
            first_sector[2 * word_index + 1] = high_byte[7:0];
          end
          @(negedge clk);
        end
        read_started = 1;
        scsi_buf_wr = 0;
        scsi_ack = 0;
      end
    end
  end

  // Check the bytes acknowledged by the ROM's initiator, then require GOOD
  // status and COMMAND COMPLETE before the target frees the bus.
  always @(posedge clk) if (scsi_fd != 0) begin
    if (|scsi_wr) $fatal(1, "write requested on read-only SCSI image");
    if (read_started && m.scsi.t0) begin
      if (m.scsi_stb && m.scsi_dack && m.dev_rw) dma_reads <= dma_reads + 1;
      if (m.scsi.g_disk[0].target.stb_ack) begin
        case ({m.scsi.t_msg_b, m.scsi.t_cd_b, m.scsi.t_io_b})
          3'b001: if (bytes_checked < 512) begin
            if (m.scsi.b_db !== first_sector[bytes_checked])
              $fatal(1, "SCSI LBA %0d byte %0d: got %02X, expected %02X",
                     first_lba, bytes_checked, m.scsi.b_db, first_sector[bytes_checked]);
            bytes_checked <= bytes_checked + 1;
          end
          3'b011: begin
            if (bytes_checked != 512 || m.scsi.b_db !== 8'h00)
              $fatal(1, "SCSI read ended after %0d bytes with status %02X", bytes_checked, m.scsi.b_db);
            status_good <= 1;
          end
          3'b111: begin
            if (!status_good || m.scsi.b_db !== 8'h00)
              $fatal(1, "unexpected SCSI message %02X in sector read", m.scsi.b_db);
            command_complete <= 1;
          end
          default: ;
        endcase
      end
    end else if (read_started) begin
      if (!command_complete) $fatal(1, "SCSI bus released before READ completed");
      $display("PASS: ROM read SCSI LBA %0d (%0d bytes checked, %0d DMA read strobes)",
               first_lba, bytes_checked, dma_reads);
      $fclose(scsi_fd);
      if (tf != 0) $fclose(tf);
      if (ef != 0) $fclose(ef);
      $finish;
    end
  end

  string  rom_file, trace_file;
  integer ms, fd, i, b0, b1, b2, b3;
  initial begin
    if (!$value$plusargs("ROM=%s", rom_file)) rom_file = "releases/boot0.rom";
    if (!$value$plusargs("MS=%d", ms)) ms = 85;
    if (!$value$plusargs("SIMM=%d", simm_size)) simm_size = 0;
    if ($value$plusargs("TRACE=%s", trace_file)) tf = $fopen(trace_file, "w");
    if ($value$plusargs("ETRACE=%s", trace_file)) ef = $fopen(trace_file, "w");
    for (i = 0; i < (1<<23); i = i + 1) ram[i] = 32'd0;
    fd = $fopen(rom_file, "rb");
    if (fd == 0) $fatal(1, "no ROM: %s", rom_file);
    for (i = 0; i < 'h20000; i = i + 1) begin
      b0 = $fgetc(fd); b1 = $fgetc(fd); b2 = $fgetc(fd); b3 = $fgetc(fd);
      ram['h600000 + i] = {b0[7:0], b1[7:0], b2[7:0], b3[7:0]};
    end
    $fclose(fd);
    $display("ROM %s: %08X", rom_file, ram['h600000]);
    #2000 reset_n = 1;
    repeat (ms) begin
      #1000000;
      $display("%0d ms: %0d instructions, pc %08X; egret reset %b port C %02X pc %04X; cpu reset_n %b",
               $time / 1000000, n_insn, k_opc, m.egret_reset_680x0, m.egret.dbg_pc_out,
               m.egret.u_cpu.regPC, m.cpu_reset_n);
    end
    if (tf != 0) $fclose(tf);
    if (ef != 0) $fclose(ef);
    if (scsi_fd != 0) $fatal(1, "no complete SCSI sector read after %0d ms (%0d bytes checked)", ms, bytes_checked);
    $finish;
  end
endmodule
