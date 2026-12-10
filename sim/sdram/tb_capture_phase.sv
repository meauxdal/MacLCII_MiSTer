`timescale 1ns/1ps

// Compile with rtl/sdram_capture_phase.sv, the pll_cfg, altera_pll_reconfig_top
// and altera_pll_reconfig_core files under sys/pll_cfg, and Quartus's
// altera_std_synchronizer.v and cyclonev_atoms.v. The PLL atom is modeled
// here so this checks the Avalon command sequence and vendor phase FSM.
module tb_capture_phase;
    logic refclk = 0, clk_mem = 0, reset = 1, select_b = 0;
    always #10 refclk = ~refclk;
    always #5.319 clk_mem = ~clk_mem;

    wire ready;
    wire [63:0] to_pll, from_pll;
    sdram_capture_phase dut (
        .refclk(refclk), .clk_mem(clk_mem), .reset(reset), .select_b(select_b),
        .ready(ready), .reconfig_to_pll(to_pll), .reconfig_from_pll(from_pll)
    );

    logic phase_done = 1, previous_enable = 0, locked = 0;
    integer pulses = 0, phase = 0, cooldown = 0;
    assign from_pll = {46'd0, phase_done, locked, 16'd0};

    always @(posedge refclk) begin
        previous_enable <= to_pll[30];
        if (to_pll[30] && !previous_enable) begin
            if (!phase_done || to_pll[36:32] != 3) $fatal(1, "Bad PLL command");
            phase_done <= 0;
            cooldown <= 2;
            phase <= phase + (to_pll[31] ? 1 : -1);
            pulses <= pulses + 1;
        end else if (cooldown != 0) begin
            cooldown <= cooldown - 1;
            if (cooldown == 1) phase_done <= 1;
        end
    end

    task automatic verify_phase(input logic target_b, input integer expected_pulses);
        @(negedge clk_mem) select_b = target_b;
        @(posedge clk_mem);
        if (ready) $fatal(1, "Requested phase reported ready before the shift");
        wait (ready);
        if (phase != (target_b ? 0 : 15) || pulses != expected_pulses)
            $fatal(1, "Unexpected phase %0d after %0d pulses", phase, pulses);
    endtask

    initial begin
        #40 reset = 0;
        #500 locked = 1;
        wait (ready);
        if (phase != 15 || pulses != 15) $fatal(1, "Wrong initial phase");
        verify_phase(1, 30);
        verify_phase(0, 45);
        $display("PASS: PLL IP issued 15 C3 steps per transition");
        $finish;
    end

    initial #100000 $fatal(1, "Timed out waiting for phase completion");
endmodule
