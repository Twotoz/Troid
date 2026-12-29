// Troid: FPGA top level for Vitroid's three-receiver module, Gowin
// GW1N-LV9LQ100C6/I5. Three ESP32-C5 send the top three bits of I and Q plus
// their 40 MHz sample clock; the FPGA aligns them, combines them before
// demodulation (Triversity's IQ fusion), demodulates once and sends composite
// video with an OSD to an 8-bit DAC. C5 A runs the menu and writes the OSD over
// a UART (host_link.v). Unlike Triversity there are no in-band markers: the IQ
// is never interrupted.
`default_nettype none
module troid_top (
    input  wire       xtal,                   // 27 MHz
    input  wire       a_clk, b_clk, c_clk,
    input  wire [6:1] a_d, b_d, c_d,          // RX_D1..RX_D6
    input  wire       host_rx,                // from C5 A
    output wire       link_tx,                // to all C5s (LINK_RX)
    output wire [7:0] dac
);
    wire ck, b_ck, c_ck;                      // ck: C5 A's sample clock, the video path
    BUFG u_ga (.I(a_clk), .O(ck));
    BUFG u_gb (.I(b_clk), .O(b_ck));
    BUFG u_gc (.I(c_clk), .O(c_ck));
    // pads -> {I sign, I2, I1, Q sign, Q2, Q1} = {D3, D4, D5, D1, D2, D6}
    function [5:0] word; input [6:1] d; word = {d[3], d[4], d[5], d[1], d[2], d[6]}; endfunction
    function [7:0] nib; input [5:0] r; nib = {r[5:3], 1'b0, r[2:0], 1'b0}; endfunction
    wire [5:0] cap_a, cap_b, cap_c; reg [5:0] ra;
    iq_cap u_capa (.clk(ck),   .d(word(a_d)), .q(cap_a), .sel());
    iq_cap u_capb (.clk(b_ck), .d(word(b_d)), .q(cap_b), .sel());
    iq_cap u_capc (.clk(c_ck), .d(word(c_d)), .q(cap_c), .sel());
    always @(posedge ck) ra <= cap_a;
    wire rst; reg [7:0] por = 8'd0; wire rst_u = !por[7];
    iq_clock_reset u_rst (.clk_iq(ck), .clk_ui(xtal), .rst(rst));
    always @(posedge xtal) if (!por[7]) por <= por + 8'd1;
    // ---- fusion ----
    wire [6:0] set; reg [6:0] set1, set2;
    always @(posedge ck) begin set1 <= set; set2 <= set1; end
    wire use_b = set2[1:0] != 2'd0, use_c = set2[1:0] == 2'd2;
    wire [7:0] a_al, b_al, c_al; wire en_b, en_c, b_alive, c_alive, ref_lost, ref_weak;
    align_bc u_al (.clk_b(b_ck), .clk_c(c_ck), .raw_b_in(nib(cap_b)), .raw_c_in(nib(cap_c)), .clk_a(ck), .rst_a(rst),
                   .ref_lost(ref_lost), .ref_weak(ref_weak), .raw_a(nib(ra)), .raw_a_d(a_al), .raw_b(b_al), .raw_c(c_al),
                   .en_b(en_b), .en_c(en_c), .b_alive(b_alive), .c_alive(c_alive), .lag_b(), .lag_c());
    wire [5:0] code; wire signed [9:0] fine, wide; wire [23:0] wts;
    mrc3_core #(.FAILOVER(1)) u_core (.clk(ck), .rst(rst), .raw_a({a_al[7:5], a_al[3:1]}), .raw_b({b_al[7:5], b_al[3:1]}),
                   .raw_c({c_al[7:5], c_al[3:1]}), .en_b(en_b & b_alive & use_b), .en_c(en_c & c_alive & use_c),
                   .avail_b(b_alive & use_b), .avail_c(c_alive & use_c), .va(1'b1), .vb(1'b1), .vc(1'b1),
                   .code(code), .fine(fine), .wide(wide), .ref_lost(ref_lost), .ref_weak(ref_weak), .wts(wts));
    // ---- video ----
    wire [11:0] hc; wire [9:0] vline, field_lines; wire parity, pal, locked, solid; wire [8:0] porch; wire [15:0] k8; wire [10:0] sync_q;
    // sync_sep keeps running sums of the codes: it starts once the combiner's pipeline is flushed
    reg [5:0] flush = 6'd0; reg rst_v = 1'b1;
    always @(posedge ck) begin rst_v <= !flush[5]; if (rst) flush <= 6'd0; else if (!flush[5]) flush <= flush + 6'd1; end
    sync_sep u_sync (.clk(ck), .rst(rst_v), .code(code), .keep_lock(set2[2]), .adapt(set2[3]), .hc(hc), .vline(vline),
                     .field_lines(field_lines), .field_parity(parity), .pal(pal), .locked(locked), .solid(solid), .porch(porch), .k8(k8), .sync_q(sync_q));
    // Which demodulator the picture comes from. The Rescue PLL extends the threshold
    // but rolls off above 2 MHz (colour at 40 %); the plain discriminator keeps
    // detail and colour and is the better one from about 10 dB of C/N after the
    // fusion (three receivers at 5 dB, or one at 10 dB). The sum of the fusion's
    // weights follows that C/N. An up/down counter over the last lines decides, and the
    // demodulator changes only in the line sync, so burst and picture share one phase.
    // The sync separation always runs on the PLL. set[6:5]: 0 auto, 1 plain, 2 PLL.
    localparam [9:0] SHARP = 10'd31;
    reg [9:0] wsum; reg [3:0] vote = 4'd0; wire clean = wsum >= SHARP; reg sharp = 1'b0; reg signed [9:0] demod;
    always @(posedge ck) begin
        wsum <= {2'b0, wts[7:0]} + {2'b0, wts[15:8]} + {2'b0, wts[23:16]};
        if (hc[8:0] == 9'd511) vote <= clean ? vote + {3'b0, !(&vote)} : vote - {3'b0, |vote};   // five votes a line
        if (hc == 12'd60) sharp <= set2[5] || (!set2[6] && (&vote || (sharp && |vote)));
        demod <= sharp ? wide : fine;
    end
    reg [11:0] cells [0:2047]; reg [11:0] cell_q; wire [10:0] cell_addr, waddr; wire [11:0] wdata; wire we;
    always @(posedge xtal) if (we) cells[waddr] <= wdata;
    always @(posedge ck) cell_q <= cells[cell_addr];
    cvbs_out u_out (.clk(ck), .fine(demod), .hc(hc), .vline(vline), .field_lines(field_lines), .parity(parity), .pal(pal),
                    .locked(locked), .solid(solid), .porch(porch), .k8(k8), .osd_on(set2[4]), .cell_addr(cell_addr), .cell_q(cell_q), .dac(dac));
    host_link u_host (.clk(xtal), .rst(rst_u), .rx(host_rx), .tx(link_tx), .we(we), .waddr(waddr), .wdata(wdata), .set(set),
                      .st_flags({sharp, ref_lost, en_c, en_b, c_alive, b_alive, pal, locked}), .st_q({2'b0, sync_q[10:5]}), .st_w(wts));
endmodule
`default_nettype wire
