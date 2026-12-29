
(* techmap_celltype = "$alu" *)
module _short_alu (A, B, CI, BI, X, Y, CO);
parameter A_SIGNED = 0; parameter B_SIGNED = 0; parameter A_WIDTH = 1; parameter B_WIDTH = 1; parameter Y_WIDTH = 1;
input [A_WIDTH-1:0] A; input [B_WIDTH-1:0] B; input CI, BI; output [Y_WIDTH-1:0] X, Y, CO;
wire _TECHMAP_FAIL_ = Y_WIDTH > `SHORT;
wire [Y_WIDTH-1:0] a = {{Y_WIDTH{A_SIGNED & A[A_WIDTH-1]}}, A};
wire [Y_WIDTH-1:0] bb = {{Y_WIDTH{B_SIGNED & B[B_WIDTH-1]}}, B}; wire [Y_WIDTH:0] c;
wire [Y_WIDTH-1:0] b = bb ^ {Y_WIDTH{BI}};
assign c[0] = CI; assign X = a ^ b; assign Y = X ^ c[Y_WIDTH-1:0]; assign CO = c[Y_WIDTH:1];
genvar i; generate for (i = 0; i < Y_WIDTH; i = i + 1) begin : g assign c[i+1] = (a[i] & b[i]) | ((a[i] | b[i]) & c[i]); end endgenerate
endmodule
