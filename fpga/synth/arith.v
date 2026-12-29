
(* techmap_celltype = "$lt" *)
module _cmpk_lt (A, B, Y);
parameter A_SIGNED = 0; parameter B_SIGNED = 0; parameter A_WIDTH = 1; parameter B_WIDTH = 1; parameter Y_WIDTH = 1;
input [A_WIDTH-1:0] A; input [B_WIDTH-1:0] B; output [Y_WIDTH-1:0] Y;
parameter _TECHMAP_CONSTMSK_A_ = 0; parameter _TECHMAP_CONSTMSK_B_ = 0;
wire _TECHMAP_FAIL_ = !(&_TECHMAP_CONSTMSK_A_ || &_TECHMAP_CONSTMSK_B_);
localparam W = A_WIDTH > B_WIDTH ? A_WIDTH : B_WIDTH;
localparam S = A_SIGNED && B_SIGNED;
wire [W-1:0] ax = {{W{S & A[A_WIDTH-1]}}, A};
wire [W-1:0] bx = {{W{S & B[B_WIDTH-1]}}, B};
wire [W-1:0] m = S ? ({{W-1{1'b0}}, 1'b1} << (W-1)) : {W{1'b0}};
wire [W-1:0] a = ax ^ m, b = bx ^ m;
wire [W:0] l; assign l[0] = 1'b0;            // a < b, from bit 0 up
genvar i; generate for (i = 0; i < W; i = i + 1) begin : g
  assign l[i+1] = (b[i] & ~a[i]) | ((b[i] | ~a[i]) & l[i]);
end endgenerate
assign Y = {{Y_WIDTH-1{1'b0}}, l[W]};
endmodule

(* techmap_celltype = "$ge" *)
module _cmpk_ge (A, B, Y);
parameter A_SIGNED = 0; parameter B_SIGNED = 0; parameter A_WIDTH = 1; parameter B_WIDTH = 1; parameter Y_WIDTH = 1;
input [A_WIDTH-1:0] A; input [B_WIDTH-1:0] B; output [Y_WIDTH-1:0] Y;
parameter _TECHMAP_CONSTMSK_A_ = 0; parameter _TECHMAP_CONSTMSK_B_ = 0;
wire _TECHMAP_FAIL_ = !(&_TECHMAP_CONSTMSK_A_ || &_TECHMAP_CONSTMSK_B_);
localparam W = A_WIDTH > B_WIDTH ? A_WIDTH : B_WIDTH;
localparam S = A_SIGNED && B_SIGNED;
wire [W-1:0] ax = {{W{S & A[A_WIDTH-1]}}, A};
wire [W-1:0] bx = {{W{S & B[B_WIDTH-1]}}, B};
wire [W-1:0] m = S ? ({{W-1{1'b0}}, 1'b1} << (W-1)) : {W{1'b0}};
wire [W-1:0] a = ax ^ m, b = bx ^ m;
wire [W:0] l; assign l[0] = 1'b0;            // a < b, from bit 0 up
genvar i; generate for (i = 0; i < W; i = i + 1) begin : g
  assign l[i+1] = (b[i] & ~a[i]) | ((b[i] | ~a[i]) & l[i]);
end endgenerate
assign Y = {{Y_WIDTH-1{1'b0}}, ~l[W]};
endmodule

(* techmap_celltype = "$gt" *)
module _cmpk_gt (A, B, Y);
parameter A_SIGNED = 0; parameter B_SIGNED = 0; parameter A_WIDTH = 1; parameter B_WIDTH = 1; parameter Y_WIDTH = 1;
input [A_WIDTH-1:0] A; input [B_WIDTH-1:0] B; output [Y_WIDTH-1:0] Y;
parameter _TECHMAP_CONSTMSK_A_ = 0; parameter _TECHMAP_CONSTMSK_B_ = 0;
wire _TECHMAP_FAIL_ = !(&_TECHMAP_CONSTMSK_A_ || &_TECHMAP_CONSTMSK_B_);
localparam W = A_WIDTH > B_WIDTH ? A_WIDTH : B_WIDTH;
localparam S = A_SIGNED && B_SIGNED;
wire [W-1:0] ax = {{W{S & A[A_WIDTH-1]}}, A};
wire [W-1:0] bx = {{W{S & B[B_WIDTH-1]}}, B};
wire [W-1:0] m = S ? ({{W-1{1'b0}}, 1'b1} << (W-1)) : {W{1'b0}};
wire [W-1:0] a = bx ^ m, b = ax ^ m;
wire [W:0] l; assign l[0] = 1'b0;            // a < b, from bit 0 up
genvar i; generate for (i = 0; i < W; i = i + 1) begin : g
  assign l[i+1] = (b[i] & ~a[i]) | ((b[i] | ~a[i]) & l[i]);
end endgenerate
assign Y = {{Y_WIDTH-1{1'b0}}, l[W]};
endmodule

(* techmap_celltype = "$le" *)
module _cmpk_le (A, B, Y);
parameter A_SIGNED = 0; parameter B_SIGNED = 0; parameter A_WIDTH = 1; parameter B_WIDTH = 1; parameter Y_WIDTH = 1;
input [A_WIDTH-1:0] A; input [B_WIDTH-1:0] B; output [Y_WIDTH-1:0] Y;
parameter _TECHMAP_CONSTMSK_A_ = 0; parameter _TECHMAP_CONSTMSK_B_ = 0;
wire _TECHMAP_FAIL_ = !(&_TECHMAP_CONSTMSK_A_ || &_TECHMAP_CONSTMSK_B_);
localparam W = A_WIDTH > B_WIDTH ? A_WIDTH : B_WIDTH;
localparam S = A_SIGNED && B_SIGNED;
wire [W-1:0] ax = {{W{S & A[A_WIDTH-1]}}, A};
wire [W-1:0] bx = {{W{S & B[B_WIDTH-1]}}, B};
wire [W-1:0] m = S ? ({{W-1{1'b0}}, 1'b1} << (W-1)) : {W{1'b0}};
wire [W-1:0] a = bx ^ m, b = ax ^ m;
wire [W:0] l; assign l[0] = 1'b0;            // a < b, from bit 0 up
genvar i; generate for (i = 0; i < W; i = i + 1) begin : g
  assign l[i+1] = (b[i] & ~a[i]) | ((b[i] | ~a[i]) & l[i]);
end endgenerate
assign Y = {{Y_WIDTH-1{1'b0}}, ~l[W]};
endmodule

// one carry chain per + or -: alumacc would merge a + b - c into a carry-save adder (two LUTs a bit) and a chain
(* techmap_celltype = "$add" *)
module _chain_add (A, B, Y);
parameter A_SIGNED = 0; parameter B_SIGNED = 0; parameter A_WIDTH = 1; parameter B_WIDTH = 1; parameter Y_WIDTH = 1;
input [A_WIDTH-1:0] A; input [B_WIDTH-1:0] B; output [Y_WIDTH-1:0] Y;
wire [Y_WIDTH-1:0] x, co;
\$alu #(.A_SIGNED(A_SIGNED && B_SIGNED), .B_SIGNED(A_SIGNED && B_SIGNED), .A_WIDTH(A_WIDTH), .B_WIDTH(B_WIDTH), .Y_WIDTH(Y_WIDTH))
  _TECHMAP_REPLACE_ (.A(A), .B(B), .CI(1'b0), .BI(1'b0), .Y(Y), .X(x), .CO(co));
endmodule

// one carry chain per + or -: alumacc would merge a + b - c into a carry-save adder (two LUTs a bit) and a chain
(* techmap_celltype = "$sub" *)
module _chain_sub (A, B, Y);
parameter A_SIGNED = 0; parameter B_SIGNED = 0; parameter A_WIDTH = 1; parameter B_WIDTH = 1; parameter Y_WIDTH = 1;
input [A_WIDTH-1:0] A; input [B_WIDTH-1:0] B; output [Y_WIDTH-1:0] Y;
wire [Y_WIDTH-1:0] x, co;
\$alu #(.A_SIGNED(A_SIGNED && B_SIGNED), .B_SIGNED(A_SIGNED && B_SIGNED), .A_WIDTH(A_WIDTH), .B_WIDTH(B_WIDTH), .Y_WIDTH(Y_WIDTH))
  _TECHMAP_REPLACE_ (.A(A), .B(B), .CI(1'b1), .BI(1'b1), .Y(Y), .X(x), .CO(co));
endmodule
