`timescale 1ns/1ps
module lcii_iie_binding (
    input wire clk, memory_ready, host_reset,
    input wire [31:0] cpu_addr, cpu_dout,
    input wire [2:0] cpu_fc,
    input wire [1:0] cpu_siz,
    input wire cpu_as_n, cpu_ds_n, cpu_rw_n,
    output wire claim, dtack_n, error,
    output wire [15:0] read_data,
    output wire vr_req, vr_we,
    output wire [22:0] vr_addr,
    output wire [3:0] vr_be,
    output wire [31:0] vr_wdata,
    input wire [31:0] vr_rdata,
    input wire vr_ack
);
    reg [1:0] ready = 0;
    always @(posedge clk)
        ready <= {ready[0], memory_ready};

    // Match the V8's 16-bit port. Odd accesses start on D23:16.
    wire [7:0] slot = cpu_addr[31:24] == 8'hFE ? 8'h80 : cpu_addr[31:24];
    wire uds_n = cpu_ds_n || cpu_addr[0];
    wire lds_n = cpu_ds_n || (!cpu_addr[0] && cpu_siz == 2'b01);

    // The spare SDRAM port takes system-clock requests, high word first.
    wire [23:0] word_addr;
    wire [15:0] write_data;
    assign vr_addr = word_addr[23:1];
    assign vr_be = word_addr[0] ? 4'b0011 : 4'b1100;
    assign vr_wdata = {write_data, write_data};

    card_platform #(.BASE_WORD(24'hB00000), .PACE_CLOCK_HZ(31334400)) platform (
        .clk_sys(clk), .clk_mem(clk), .por_n_sys(ready[1]), .por_n_mem(ready[1]),
        .host_reset(host_reset), .runtime_mode(1'b0),
        .pds_address({slot, cpu_addr[23:1], 1'b0}), .pds_fc(cpu_fc),
        .pds_as_n(cpu_as_n), .pds_uds_n(uds_n), .pds_lds_n(lds_n),
        .pds_rw(cpu_rw_n), .pds_write_data(cpu_dout[31:16]),
        .claim(claim), .dtack_n(dtack_n), .pds_read_data(read_data), .error(error),
        .native_req(vr_req), .native_we(vr_we), .native_addr(word_addr),
        .native_din(write_data), .native_ack(vr_ack),
        .native_dout(word_addr[0] ? vr_rdata[15:0] : vr_rdata[31:16]),
        .floppy_req(1'b0), .floppy_addr(24'd0), .floppy_ack(), .floppy_data(),
        .iwm_control(), .iwm_drive(12'd0),
        .fault(), .boundary(), .card_cpu_address(), .instruction_address(),
        .capture_valid(), .capture_status(), .capture_address(), .capture_data(),
        .capture_count(), .cpu_completed(), .debug_state(), .debug_trace()
    );
endmodule
