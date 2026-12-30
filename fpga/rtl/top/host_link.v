// Troid: the link with C5 A, which runs the menu (c5/main/troid_*). One UART
// each way, 460800 8N1. The FPGA's transmit wire goes to all three C5s.
//  from C5 A, two-byte words {h, l}:
//    00000aaa aaaaaaaa  OSD write address
//    01xxcccc cccccccc  OSD cell {bg 2, fg 3, glyph 7}, address + 1
//    10xxxxxx ssssssss  settings: 1..0 mode (0 A, 1 A+B, 2 A+B+C), 2 keep lock,
//                       3 adaptive sync, 4 OSD on, 6..5 demodulator (troid_top.v)
//    110000xx xnnnnnnn  the next n bytes go to all C5s as they come (link frames)
//    111xxxxx nnnnnnnn  send the status with this number: the C5 that gets its own
//                       number back knows that it is the one wired to host_rx
//  A byte that comes more than 2 ms after the last one starts a new word.
//  status, eight bytes: C6, number, flags, {version 2, sync quality 6}, weight A, B, C,
//  xor of the six. Version: TROID_PROTO in c5/main/troid_proto.h, the same number.
`default_nettype none
module host_link #(parameter CLK_HZ = 27000000, parameter BAUD = 460800) (
    input  wire        clk, rst,
    input  wire        rx,
    output reg         tx,
    output reg         we,
    output reg  [10:0] waddr,
    output reg  [11:0] wdata,
    output reg  [6:0]  set,
    input  wire [7:0]  st_flags,           // other clock domain, slow
    input  wire [5:0]  st_q,
    input  wire [23:0] st_w                // {C, B, A}
);
    localparam [1:0] PROTO = 2'd1;
    localparam integer DIV = (CLK_HZ + BAUD / 2) / BAUD;
    // ---- receive ----
    reg [2:0] rs; reg [6:0] rb; reg [3:0] rn; reg [7:0] rd; reg got;
    reg [15:0] idle;
    always @(posedge clk) begin
        rs <= {rs[1:0], rx}; got <= 1'b0;
        if (rst) begin rn <= 4'd0; rb <= 7'd0; end
        else if (rn == 4'd0) begin
            if (!rs[2]) begin rn <= 4'd10; rb <= DIV / 2 - 1; end
        end else if (rb != 7'd0) rb <= rb - 7'd1;
        else begin
            rb <= DIV - 1; rn <= rn - 4'd1;
            if (rn == 4'd10 && rs[2]) rn <= 4'd0;                  // no start bit after all
            if (rn == 4'd1) got <= rs[2]; else rd <= {rs[2], rd[7:1]};
        end
    end
    // ---- words ----
    reg second; reg [7:0] h; reg [6:0] relay; reg ask;
    always @(posedge clk) begin
        we <= 1'b0; ask <= 1'b0;
        if (we) waddr <= waddr + 11'd1;
        idle <= got ? 16'd0 : idle[15] && idle[14] ? idle : idle + 16'd1;   // 1.8 ms
        if (rst) begin second <= 1'b0; relay <= 7'd0; set <= 7'b0001110; end
        else if (idle[15] && idle[14] && !got) begin second <= 1'b0; relay <= 7'd0; end
        else if (got) begin
            if (relay != 7'd0) relay <= relay - 7'd1;
            else if (!second) begin h <= rd; second <= 1'b1; end
            else begin
                second <= 1'b0;
                case (h[7:6])
                    2'd0: waddr <= {h[2:0], rd};
                    2'd1: begin we <= 1'b1; wdata <= {h[3:0], rd}; end
                    2'd2: set <= rd[6:0];
                    default: if (h[5]) begin ask <= 1'b1; num <= rd; end else relay <= rd[6:0];
                endcase
            end
        end
    end
    // ---- transmit: relayed bytes, or the status ----
    reg [6:0] tb; reg [3:0] tn; reg [9:0] ts; reg [3:0] ti; reg [7:0] tx_x; reg [7:0] num; reg hold; reg [7:0] hb;
    reg [7:0] f1, q1; reg [23:0] w1;
    reg [7:0] nb;
    always @(*) case (ti)
        4'd8: nb = 8'hC6; 4'd7: nb = num; 4'd6: nb = f1; 4'd5: nb = q1; 4'd4: nb = w1[7:0]; 4'd3: nb = w1[15:8]; 4'd2: nb = w1[23:16];
        default: nb = tx_x;
    endcase
    always @(posedge clk) begin
        f1 <= st_flags; q1 <= {PROTO, st_q}; w1 <= st_w;
        tx <= ts[0];
        if (rst) begin ts <= 10'h3ff; tn <= 4'd0; tb <= 7'd0; ti <= 4'd0; hold <= 1'b0; end
        else begin
            if (got && relay != 7'd0) begin hold <= 1'b1; hb <= rd; end   // held while the last byte leaves: the two baud rates differ
            if (tb != 7'd0) tb <= tb - 7'd1;
            else if (tn != 4'd0) begin ts <= {1'b1, ts[9:1]}; tn <= tn - 4'd1; tb <= DIV - 1; end
            else if (hold) begin ts <= {1'b1, hb, 1'b0}; tn <= 4'd9; tb <= DIV - 1; if (!(got && relay != 7'd0)) hold <= 1'b0; end
            else if (ti != 4'd0) begin
                ts <= {1'b1, nb, 1'b0}; tn <= 4'd9; tb <= DIV - 1; ti <= ti - 4'd1;
                tx_x <= ti == 4'd8 ? 8'd0 : tx_x ^ nb;
            end
            if (ask) ti <= 4'd8;
        end
    end
endmodule
`default_nettype wire
