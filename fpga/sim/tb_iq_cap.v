// Troid: iq_cap.v picks the edge away from the data transition, whichever it is, and keeps it in noise
`timescale 1ns/1ps
module IDDR (input wire D, CLK, output reg Q0, Q1);   // as the GW1N cell: both edges, out together
    reg a; always @(posedge CLK) a <= D; reg b; always @(negedge CLK) b <= D;
    always @(posedge CLK) begin Q0 <= a; Q1 <= b; end
endmodule
module tb_iq_cap;
    reg clk = 0; always #12.5 clk = ~clk;
    reg [5:0] w = 0, d = 0; wire [5:0] q; wire sel; real dly; integer k, n, hops = 0, seed = 1; reg [31:0] r;
    iq_cap u (.clk(clk), .d(d), .q(q), .sel(sel));
    always @(sel) hops = hops + 1;
    task run(input real t, input noise, input integer clocks); begin   // new word t ns after the rising edge, bits up to 4 ns apart
        for (n = 0; n < clocks; n = n + 1) begin
            @(posedge clk); r = $random(seed);
            if (noise) w = r[5:0]; else if (r[7:0] == 0) w = w ^ (r[8] ? 6'b100000 : 6'b000100);
            else if (r[7:6] == 0) w = w ^ 6'b000010;
            fork #(t) d[5:3] = w[5:3]; #(t + 4.0) d[2:0] = w[2:0]; join
        end end endtask
    initial begin
        run(10.5, 1, 40000);                      // transition over the falling edge: rising edge (Q0) is right
        if (sel !== 1'b0) begin $display("FAIL: rising edge"); $fatal; end
        hops = 0; run(4.0, 1, 60000);             // both edges good: no hop
        if (hops != 0) begin $display("FAIL: hop"); $fatal; end
        $display("PASS"); $finish;
    end
endmodule
module tb_iq_cap2;                                 // transition over the rising edge
    reg clk = 0; always #12.5 clk = ~clk; integer seed = 3, n; reg [31:0] r; reg [5:0] d = 0; wire [5:0] q; wire sel;
    iq_cap u (.clk(clk), .d(d), .q(q), .sel(sel));
    initial begin
        #23.0; for (n = 0; n < 60000; n = n + 1) begin r = $random(seed); d[5:3] = r[5:3]; #(1.0 + r[9:8]); d[2:0] = r[2:0]; #(24.0 - r[9:8]); end
        if (sel !== 1'b1) begin $display("FAIL: falling edge"); $fatal; end
        $display("PASS"); $finish;
    end
endmodule
