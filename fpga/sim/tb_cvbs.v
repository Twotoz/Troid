// Troid: demodulated samples -> sync_sep, cvbs_out -> DAC (run_cvbs_tb.py)
`timescale 1ns/1ps
module tb_cvbs;
    reg clk = 0, rst = 1; always #12.5 clk = ~clk;
    reg [15:0] mem [0:6000000]; reg [11:0] cells [0:2047]; reg [11:0] cell_q = 0;
    reg signed [9:0] fine = 0; reg [5:0] code = 0; reg osd = 1;
    wire [11:0] hc; wire [9:0] vl, fl; wire par, pal, locked, solid; wire [8:0] porch; wire [15:0] k8; wire [10:0] sq; wire [10:0] ca; wire [7:0] dac;
    sync_sep s (.clk(clk), .rst(rst), .code(code), .keep_lock(1'b1), .adapt(1'b1), .hc(hc), .vline(vl), .field_lines(fl), .field_parity(par),
                .pal(pal), .locked(locked), .solid(solid), .porch(porch), .k8(k8), .sync_q(sq));
    cvbs_out o (.clk(clk), .fine(fine), .hc(hc), .vline(vl), .field_lines(fl), .parity(par), .pal(pal), .locked(locked), .solid(solid), .porch(porch), .k8(k8),
                .osd_on(osd), .cell_addr(ca), .cell_q(cell_q), .dac(dac));
    always @(posedge clk) cell_q <= cells[ca];
    integer n, k, f, from;
    initial begin
        if (!$value$plusargs("n=%d", n)) n = 1000;
        if (!$value$plusargs("from=%d", from)) from = 0;
        $readmemh("in.hex", mem, 0, n - 1); $readmemh("cells.hex", cells);
        f = $fopen("out.bin", "wb");
        repeat (4) @(posedge clk); #1 rst = 0;
        for (k = 0; k < n; k = k + 1) begin
            fine = mem[k][9:0]; code = mem[k][15:10];
            @(posedge clk); #1 if (k >= from) $fwrite(f, "%c%c", dac, {5'd0, 1'b1, pal, locked});
        end
        $fclose(f); $finish;
    end
endmodule
