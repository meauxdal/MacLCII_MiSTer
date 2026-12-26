module sdram_capture_phase (
    input  logic        refclk,
    input  logic        reset,
    input  logic        clk_mem,
    input  logic        select_b,
    output logic        ready,
    output wire [63:0]  reconfig_to_pll,
    input  wire [63:0]  reconfig_from_pll
);

    // Altera AN 661: configure polling, write the C3 phase change, start
    // the operation, and keep reading status until it reports completion.
    enum logic [2:0] {MODE, IDLE, PHASE, ARM, START, STATUS} state = MODE;
    logic select_meta = 0, select_sync = 0;
    logic active_b = 1, target_b = 1, phase_stable = 0;
    logic phase_meta = 1, phase_sync = 1;
    logic stable_meta = 0, stable_sync = 0;

    logic [5:0] address;
    logic [31:0] writedata;
    logic write, read;
    wire waitrequest;
    wire [31:0] readdata;

    pll_cfg cfg (
        .mgmt_clk(refclk), .mgmt_reset(reset),
        .mgmt_waitrequest(waitrequest), .mgmt_readdata(readdata),
        .mgmt_address(address), .mgmt_writedata(writedata),
        .mgmt_write(write), .mgmt_read(read),
        .reconfig_to_pll(reconfig_to_pll), .reconfig_from_pll(reconfig_from_pll)
    );

    always_comb begin
        address = 0;
        writedata = 0;
        read = 0;
        write = 0;
        case (state)
            MODE: begin
                writedata = 32'd1;
                write = 1;
            end
            PHASE: begin
                address = 6'h06;
                writedata = {10'd0, !target_b, 5'd3, 16'd15};
                write = 1;
            end
            START: begin
                address = 6'h02;
                write = 1;
            end
            STATUS: begin
                address = 6'h01;
                read = 1;
            end
            default: ;
        endcase
    end

    always_ff @(posedge refclk) begin
        select_meta <= select_b;
        select_sync <= select_meta;

        if (reset) begin
            state <= MODE;
            active_b <= 1;
            target_b <= 1;
            phase_stable <= 0;
        end else if (!waitrequest) begin
            case (state)
                MODE: begin
                    state <= IDLE;
                    phase_stable <= 1;
                end
                IDLE: if (select_sync != active_b) begin
                    target_b <= select_sync;
                    phase_stable <= 0;
                    state <= PHASE;
                end
                // The Quartus 17 IP registers the phase write before
                // accepting START. Leave a bus cycle between the writes.
                PHASE: state <= ARM;
                ARM: state <= START;
                START: state <= STATUS;
                STATUS: if (readdata[0]) begin
                    active_b <= target_b;
                    phase_stable <= 1;
                    state <= IDLE;
                end
                default: state <= MODE;
            endcase
        end
    end

    always_ff @(posedge clk_mem) begin
        phase_meta <= active_b;
        phase_sync <= phase_meta;
        stable_meta <= phase_stable;
        stable_sync <= stable_meta;
    end

    assign ready = stable_sync && (phase_sync == select_b);

endmodule
