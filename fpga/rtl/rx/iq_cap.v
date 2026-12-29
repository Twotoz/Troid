// Triversity: capture of one C5's six IQ pads in the I/O cells, both clock edges,
// with the edge picked automatically.
// Each pad goes into an IDDR clocked by that C5's own sample clock, so every bit
// is registered at the pin with the same delay (a fabric flip-flop let the six
// bits take different routes: on the board a part of the samples mixed bits of
// two IQ words). The IDDR gives the pad as seen at both clock edges. A sample
// whose I and Q sign bits both flip is rare in a real FM signal (~1 in 10^4 in a
// C5 snapshot) but common, tens of percent, when the edge falls in a data
// transition. One up/down counter takes the flips that only one edge saw; an
// edge that is 64 worse within 2^11 clocks (3 %) loses. Two good edges see
// the same words, noise included, and cancel, so the choice does not hop.
// (Triversity counts both edges apart; this is a third of the logic.)
`default_nettype none
module iq_cap (
    input  wire       clk,          // the C5's sample clock (pad)
    input  wire [5:0] d,            // word() order: {I sign, I2, I1, Q sign, Q2, Q1}
    output reg  [5:0] q,            // the chosen edge's sample, registered on clk
    output reg        sel           // 0: edge of Q0, 1: edge of Q1
);
    wire [5:0] q0, q1;
    genvar k;
    generate for (k = 0; k < 6; k = k + 1) begin : g
        IDDR u (.D(d[k]), .CLK(clk), .Q0(q0[k]), .Q1(q1[k]));
    end endgenerate
    reg [5:0] r0, r1; reg [1:0] p0, p1; reg f0, f1;
    reg [11:0] win = 12'd0; reg signed [7:0] bal = 8'sd0;        // win[11]: the window is over
    initial sel = 1'b0;
    always @(posedge clk) begin
        r0 <= q0; r1 <= q1; p0 <= {r0[5], r0[2]}; p1 <= {r1[5], r1[2]};
        q <= sel ? r1 : r0;
        f0 <= &(p0 ^ {r0[5], r0[2]}); f1 <= &(p1 ^ {r1[5], r1[2]});
        win <= win[11] ? 12'd0 : win + 12'd1;
        if (win[11]) bal <= 8'sd0;
        else if (f0 != f1 && bal[7] == bal[6]) bal <= bal + (f0 ? 8'sd1 : -8'sd1);
        if (bal[7:6] == 2'b01) sel <= 1'b1; else if (bal[7:6] == 2'b10) sel <= 1'b0;
    end
endmodule
`default_nettype wire
