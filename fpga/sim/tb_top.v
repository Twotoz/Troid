// Troid: the whole FPGA, three receivers' pads in, DAC out (run_top_tb.py)
`timescale 1ns/1ps
module BUFG (input wire I, output wire O); assign O = I; endmodule
module IDDR (input wire D, CLK, output reg Q0, Q1);
    reg a, b; always @(posedge CLK) a <= D; always @(negedge CLK) b <= D; always @(posedge CLK) begin Q0 <= a; Q1 <= b; end
endmodule
module tb_top;
    reg [17:0] mem [0:2000000]; integer n, f, ka = 0, kb = 0, kc = 0, k;
    reg xtal = 0, ca = 0, cb = 0, cc = 0; reg [5:0] wa = 0, wb = 0, wc = 0;
    always #18.5185 xtal = ~xtal;
    initial forever #12.5 ca = ~ca;
    initial begin #4.1 forever #12.5 cb = ~cb; end
    initial begin #17.3 forever #12.5 cc = ~cc; end
    // the pads change some ns after the rising edge, by receiver
    always @(posedge ca) begin ka <= ka + 1; #3 wa = mem[ka][5:0]; end
    always @(posedge cb) begin kb <= kb + 1; #3 wb = mem[kb][11:6]; end
    always @(posedge cc) begin kc <= kc + 1; #8 wc = mem[kc][17:12]; end
    // {I sign, I2, I1, Q sign, Q2, Q1} -> RX_D1..6 = Q sign, Q2, I sign, I2, I1, Q1
    function [6:1] pads; input [5:0] w; pads = {w[0], w[3], w[4], w[5], w[1], w[2]}; endfunction
    reg rx = 1; wire tx; wire [7:0] dac;
    troid_top u (.xtal(xtal), .a_clk(ca), .b_clk(cb), .c_clk(cc), .a_d(pads(wa)), .b_d(pads(wb)), .c_d(pads(wc)), .host_rx(rx), .link_tx(tx), .dac(dac));
    // PAL: the format is set beforehand; recognising it takes three fields (run_cvbs_tb.py PAL)
    initial if ($test$plusargs("pal")) begin @(negedge u.u_sync.rst); repeat (4) @(posedge ca); #1 u.u_sync.pal = 1'b1; end
    integer g; initial if ($test$plusargs("trace")) begin g = $fopen("trace.txt", "w"); forever begin repeat (40) @(posedge ca); $fwrite(g, "%0d %0d %0d %0d %0d %0d\n", u.code, u.u_sync.y, u.u_sync.slice, u.u_sync.lock, u.u_sync.low_len, u.rst); end end
    task send(input [7:0] b); integer i; begin rx = 0; #2170; for (i = 0; i < 8; i = i + 1) begin rx = b[i]; #2170; end rx = 1; #4340; end endtask
    reg [7:0] st [0:7]; integer ns = 0, j; reg [7:0] r;
    always begin @(negedge tx); #(2170 * 1.5); for (j = 0; j < 8; j = j + 1) begin r[j] = tx; #2170; end st[ns & 7] = r; ns = ns + 1; end
    initial begin
        if (!$value$plusargs("n=%d", n)) n = 1000;
        $readmemh("in.hex", mem, 0, n - 1); f = $fopen("out.bin", "wb");
        fork
            begin #20000 send(8'h80); send(8'h0e); end
            begin while (ka < n - 40000) @(posedge ca); ns = 0; send(8'he0); send(8'h5a); #250000;
                  $display("STATUS n=%0d %02x %02x %02x %02x %02x %02x %02x %02x", ns, st[0], st[1], st[2], st[3], st[4], st[5], st[6], st[7]); end
            begin while (ka < n - 10) begin @(posedge ca); #1 $fwrite(f, "%c", dac); end end
        join
        $fclose(f); $finish;
    end
endmodule
