// Troid: composite out. The demodulated signal already is composite video, so
// it goes to the DAC with only the level normalised (sync_sep's porch and
// gain), clean line syncs put back, and the OSD mixed in as luma.
//  - levels: sync tip 3, blanking 60, 100 IRE 203 (1.43 steps an IRE); chroma
//    peaks up to 136 IRE fit
//  - the camera's own syncs pass through while they are good (the flywheel's
//    phase steps would show as jitter). From the first line whose sync is
//    missing, line syncs come from the flywheel, so a fade does not tear the
//    goggles' picture; without lock the vertical interval is generated too
//  - OSD: 66 x 20 cells of 12 x 24 pixels, both fields (12 lines each); a cell
//    is {bg[1:0], fg[2:0], glyph[6:0]}: bg 0 video, 1 dimmed video, 2 grey bar,
//    3 black; fg 0 white, 1 grey, 2..6 light, 7 dark
`default_nettype none
module cvbs_out (
    input  wire        clk,
    input  wire signed [9:0] fine,       // demodulated sample, 10 bits (mrc3_core): 8 code = 0.65625 fine + 201.6
    input  wire [11:0] hc,
    input  wire [9:0]  vline, field_lines,
    input  wire        parity, pal, locked, solid,
    input  wire [8:0]  porch,
    input  wire [15:0] k8,
    input  wire        osd_on,
    output reg  [10:0] cell_addr,        // cell RAM, read registered: cell_q two clocks after hc
    input  wire [11:0] cell_q,
    output reg  [7:0]  dac
);
    localparam [7:0] BLANK = 8'd60, TIP = 8'd3;
    localparam [11:0] SYNC_AT = 12'd18, SYNC_LEN = 12'd188;      // the delayed video's sync edge in hc; 4.7 us
    // ---- video: 32 clocks later (hc runs behind the sync edge), minus the porch, times the gain ----
    (* ram_style = "block" *) reg [9:0] dl [0:31]; reg [4:0] dp = 5'd0; reg signed [9:0] c0, c1;
    integer di; initial for (di = 0; di < 32; di = di + 1) dl[di] = 10'd0;
    wire [4:0] dn = dp + 5'd1;
    always @(posedge clk) begin dp <= dn; dl[dp] <= fine; c0 <= dl[dn]; c1 <= c0; end
    reg  signed [10:0] cs;                                        // two samples: 21 cs / 64 + 201.6 is 8 x code
    wire [35:0] sp;
    mul18 u_scale (.a({{7{cs[10]}}, cs}), .b(18'd21), .y(sp));
    // dv: four fraction bits
    reg  signed [14:0] dv;
    wire [35:0] gp;
    mul18 u_gain (.a({{3{dv[14]}}, dv}), .b({2'b0, k8}), .y(gp));
    wire signed [12:0] g = gp[24:12];                              // 255 = 100 IRE
    wire signed [12:0] v = (g >>> 1) + (g >>> 4) + $signed({5'd0, BLANK});
    reg [7:0] vid;
    always @(posedge clk) begin
        cs <= c0 + c1;
        dv <= $signed(sp[16:2]) + 15'sd3226 - $signed({2'b0, porch, 4'd0});
        vid <= v[12] ? 8'd0 : |v[11:8] ? 8'd255 : v[7:0];
    end
    // ---- syncs from the flywheel ----
    wire [11:0] half = pal ? 12'd1280 : 12'd1271;
    reg [11:0] hd, hh;                                            // position from the sync edge, and within the half line
    reg vbi, broad, syn, act;
    always @(posedge clk) begin
        vbi <= vline < 10'd9 || vline + 10'd4 > field_lines;
        broad <= vline < 10'd3;
        hd <= hc == SYNC_AT ? 12'd0 : hd + 12'd1;
        hh <= hc == SYNC_AT || hh == half - 12'd1 ? 12'd0 : hh + 12'd1;
        syn <= solid ? 1'b0 : locked ? !vbi && hd < SYNC_LEN : broad ? hh < half - SYNC_LEN : hd < SYNC_LEN;
        act <= vline >= 10'd12 && !vbi;
    end
    // ---- OSD: cell and pixel counters ----
    reg [23:0] font [0:4095];
`include "osd_font.vh"
    wire [9:0] top = pal ? 10'd44 : 10'd20;
    reg [2:0] ph; reg [3:0] sx; reg [6:0] cx; reg ing; reg [10:0] rb; reg [4:0] ry; reg [4:0] rows = 5'd0;
    wire step = ph >= 3'd3;                                       // 2 pixels in 5 clocks: 792 in 49.5 us
    always @(posedge clk) begin
        ph <= step ? ph - 3'd3 : ph + 3'd2;
        if (hc == 12'd2) begin
            if (vline == top) begin rb <= 11'd0; ry <= {4'd0, !parity}; rows <= 5'd20; end
            else if (rows != 5'd0) begin
                if (ry >= 5'd22) begin ry <= {4'd0, !parity}; rb <= rb + 11'd66; rows <= rows - 5'd1; end
                else ry <= ry + 5'd2;
            end
        end
        if (hc == 12'd460) begin sx <= 4'd0; cx <= 7'd0; ph <= 3'd0; ing <= osd_on && rows != 5'd0; end
        else if (ing && step) begin
            if (sx == 4'd11) begin sx <= 4'd0; cx <= cx + 7'd1; if (cx == 7'd65) ing <= 1'b0; end
            else sx <= sx + 4'd1;
        end
    end
    // address, cell, glyph row, pixel
    reg [3:0] s1, s2, s3; reg g1, g2, g3; reg [23:0] glyph; reg [4:0] c3;
    reg [1:0] cov, bg; reg [2:0] fg;
    always @(posedge clk) begin
        cell_addr <= rb + {4'd0, cx}; s1 <= sx; g1 <= ing;
        s2 <= s1; g2 <= g1;
        glyph <= font[{cell_q[6:0], ry}]; c3 <= cell_q[11:7]; s3 <= s2; g3 <= g2;
        cov <= g3 ? glyph[{s3, 1'b0} +: 2] : 2'd0; bg <= g3 ? c3[4:3] : 2'd0; fg <= c3[2:0];
    end
    // ---- mix ----
    reg [7:0] bk, ink; reg [1:0] cv; reg s_q;
    always @(posedge clk) begin
        case (bg)
            2'd0: bk <= vid;
            2'd1: bk <= {2'b0, vid[7:2]} + 8'd42;
            2'd2: bk <= 8'd120;
            default: bk <= 8'd64;
        endcase
        ink <= fg == 3'd0 ? 8'd203 : fg == 3'd1 ? 8'd140 : fg == 3'd7 ? 8'd70 : 8'd170;
        cv <= act ? cov : 2'd0; s_q <= syn;
        dac <= s_q ? TIP : cv == 2'd3 ? ink : cv == 2'd0 ? bk : {1'b0, ink[7:1]} + {1'b0, bk[7:1]};
    end
endmodule
`default_nettype wire
