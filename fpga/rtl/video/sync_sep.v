// Troid: sync separation, levels and gain on the demodulated composite codes
// (40 MHz domain of C5 A). Cut down from Triversity's vid_sync.v: this board's
// output is composite, so nothing here decodes colour or stores lines.
//  - sync slicer halfway between the measured sync tip and back porch, on a
//    low-passed luma (tau 0.4 us)
//  - H flywheel: a line counter that a qualified sync edge pulls in a +-1 us
//    window, snaps to after losing lock, and free-runs without one
//  - V: broad pulses qualify on the trusted field grid or form a serrated pulse
//    train for acquisition; a missed field advances the flywheel, a format
//    change needs three alternate intervals
//  - levels only from lines with a real sync; the gain only after a trusted field
`default_nettype none
module sync_sep (
    input  wire        clk,
    input  wire        rst,
    input  wire [5:0]  code,          // 40 MS/s demodulator codes
    input  wire        keep_lock,     // hold "locked" through sync dropouts (~0.5 s)
    input  wire        adapt,         // steadier line phase once locked (e/8 instead of e/4)
    output reg  [11:0] hc,            // clocks since the line start (12 after the sync edge)
    output reg  [9:0]  vline,         // lines since the field's first broad pulse
    output reg  [9:0]  field_lines,   // length of the last field
    output reg         field_parity,  // the field started mid-line
    output reg         pal,
    output reg         locked,
    output wire        solid,         // the last lines all had their sync edge where expected
    output reg  [8:0]  porch,         // blanking level, 8 x code
    output reg  [15:0] k8,            // gain: 26112 / (porch - tip)
    output reg  [10:0] sync_q         // in-window sync edges in the last 1536 lines (~98 ms)
);
    // ---- luma -------------------------------------------------------------
    reg [5:0] c [0:7];
    reg [8:0] y = 9'd0;
    integer i;
    initial for (i = 0; i < 8; i = i + 1) c[i] = 6'd0;
    always @(posedge clk) begin
        c[0] <= code;
        for (i = 1; i < 8; i = i + 1) c[i] <= c[i-1];
        y <= y + code - c[7];
        // the running sum and its window are cleared together: on the board the IQ
        // clock runs during the reset and the combiner holds code 25 there, so a
        // cleared y with a full window left y ~200 low for good (9 bits: wrapped) and
        // the sync slicer never saw a pulse
        if (rst) begin y <= 9'd0; for (i = 0; i < 8; i = i + 1) c[i] <= 6'd0; end
    end
    // ---- line counter -------------------------------------------------------
    wire [11:0] HT = pal ? 12'd2560 : 12'd2542;
    reg  [3:0]  lock;
    reg  [12:0] khold;                       // keep lock: lines left
    wire coast = khold >= 13'd7800;          // the last 200 lines after a loss: noise may not snap the flywheel
    assign solid = lock == 4'd15;
    // ---- levels (per line, smoothed) ------------------------------------------
    reg [15:0] acc;                         // sum of 64 samples of the tip, then of 128 of the porch
    reg [8:0]  tip_line;
    reg [8:0]  tip;                         // smoothed sync tip (porch: the output; y units)
    reg [12:0] tip_f, porch_f;              // x16 IIR state
    reg  [8:0] linemin, minprev;
    reg  [4:0] lev_n;                       // level updates so far (slicer on measured levels at 16)
    // Level qualification (#12): a line updates tip / porch only with an
    // in-window sync edge, the whole tip window below the slicer, the whole
    // porch window above it and a plausible depth. During a fade the noise
    // pulls the measured porch - tip toward zero; those lines are skipped, so
    // the levels (and the gain derived from them) hold their last good values.
    reg        tip_all_low, porch_all_high;
    reg  [6:0] lev_miss;                    // consecutive otherwise good lines with a shallow depth
    reg  [8:0] lev_cnt, lev_field;          // qualified lines in this / the previous field
    reg        fld_trusted;                 // the previous field event was an accepted vertical sync
    // The two 9-bit levels can sum to more than 511 before averaging.
    wire [9:0] level_sum = {1'b0, tip} + {1'b0, porch};
    wire [9:0] slice = lev_n[4] ? {1'b0, level_sum[9:1]} : {1'b0, minprev} + 10'd16;
    // sync detection on a low-passed luma (one pole, tau 16 clocks = 0.4 us,
    // on top of y's 8-sample sum): FM clicks at low C/N no longer cut a sync
    // pulse short or pull the line minimum (the slicer before the first lock)
    // below the sync tip. Its edge comes ~12 clocks late, so hc = 0 is 12
    // clocks after the true sync edge: HSTART is 12 earlier (the level, burst
    // and CGMS / WSS windows take the 0.3 us in their stride).
    reg  [12:0] ysa = 13'd0;
    wire [8:0]  yf = ysa[12:4];
    reg        seen;                        // an in-window edge this line
    // ---- edge qualification ------------------------------------------------------
    reg        low;
    reg [11:0] low_len, hc_cross;
    reg        qual_pend;
    // A pulse ends only after HI_HOLD samples in a row above the slicer: a
    // click or noise spike inside a broad vertical pulse (zubon2003's weak-signal
    // failure, #14 / #15) no longer cuts it short of the 17.5 us a broad pulse
    // needs. Serrations (4.7 us) and line syncs end as before, 0.8 us later.
    localparam [5:0] HI_HOLD = 6'd32;
    reg  [5:0] hi_run;
    // ---- field ----------------------------------------------------------------------
    // Track the accepted field grid independently of vline, which is also
    // used to generate pictures during holdover. Periods are at 40 MS/s.
    localparam [19:0] NTSC_PERIOD = 20'd667333, PAL_PERIOD = 20'd800000;
    localparam [19:0] V_FORMAT_WINDOW = 20'd6000;  // allow wider uncertainty during format detection
    localparam [19:0] V_TRACK_WINDOW = 20'd384;    // narrower than the spacing of the vertical serrations
    reg [19:0] field_age, raw_age;
    reg signed [8:0] field_rate;           // measured correction to the nominal field period
    reg [11:0] broad_gap;
    reg [4:0] missed_fields;
    reg [1:0] other_count;
    reg field_armed;
    wire [19:0] period = pal ? PAL_PERIOD : NTSC_PERIOD;
    wire [19:0] tracked_period = period + {{11{field_rate[8]}}, field_rate};
    // The full difference serves both edges of the tracking window. Its
    // low ten bits are the same wrapped phase error used by the rate loop.
    wire signed [20:0] field_delta = $signed({1'b0, field_age}) - $signed({1'b0, tracked_period});
    wire signed [9:0] field_error = field_delta[9:0];
    wire signed [9:0] next_rate = $signed({field_rate[8], field_rate}) + (field_error >>> 3);
    wire [11:0] half_ht = HT >> 1;
    wire half_edge = hc_cross >= half_ht - 12'd128 && hc_cross <= half_ht + 12'd128;
    wire line_edge = hc_cross <= 12'd128 || hc_cross >= HT - 12'd128;
    wire broad = low && low_len == 12'd700;
    wire v_candidate = broad && (line_edge || half_edge) && (lock >= 4'd8 || khold >= 13'd7980);
    // Acquisition is independent of the old H line period: two broad
    // pulses at half-line spacing identify a serrated vertical train.
    wire serrated = broad && broad_gap >= 12'd1100 && broad_gap <= 12'd1440;
    wire raw_start = serrated && raw_age >= 20'd500000;
    wire ntsc_interval = raw_age >= NTSC_PERIOD - V_FORMAT_WINDOW && raw_age <= NTSC_PERIOD + V_FORMAT_WINDOW;
    wire pal_interval = raw_age >= PAL_PERIOD - V_FORMAT_WINDOW && raw_age <= PAL_PERIOD + V_FORMAT_WINDOW;
    wire other_interval = raw_start && (pal ? ntsc_interval : pal_interval);
    wire standard_change = other_interval && other_count == 2'd2;
    localparam signed [20:0] TRACK_LIMIT = {1'b0, V_TRACK_WINDOW};
    wire in_field = field_delta >= -TRACK_LIMIT && field_delta <= TRACK_LIMIT;
    // An off-grid candidate can establish a fresh anchor after a long loss
    // without itself changing the video standard.
    wire same_interval = pal ? pal_interval : ntsc_interval;
    wire reanchor = standard_change || (raw_start && (!field_armed || (missed_fields == 5'd31 && same_interval)));
    wire field_accept = (field_armed && in_field && (v_candidate || raw_start)) || reanchor;
    // If the expected serration is lost, keep the same picture origin. The
    // following serrations must not move the top of the displayed field.
    wire field_coast = field_delta >= TRACK_LIMIT && !field_accept;
    wire field_event = field_accept || field_coast;
    always @(posedge clk) begin
        if (rst) begin
            field_age <= 0; raw_age <= 20'hfffff; broad_gap <= 12'hfff; missed_fields <= 0;
            other_count <= 0; field_armed <= 0; field_parity <= 0; pal <= 0; field_rate <= 0;
        end else begin
            if (broad) broad_gap <= 0;
            else if (!(&broad_gap)) broad_gap <= broad_gap + 1'b1;
            if (raw_start) raw_age <= 0;
            else if (!(&raw_age)) raw_age <= raw_age + 1'b1;
            if (raw_start) other_count <= other_interval && !standard_change ? other_count + 1'b1 : 2'd0;
            if (standard_change) pal <= ~pal;
            if (field_accept) begin
                field_age <= 0; field_armed <= 1'b1; missed_fields <= 0; field_parity <= half_edge;
                if (reanchor) field_rate <= 0;
                else if (missed_fields == 0)
                    field_rate <= next_rate > 10'sd255 ? 9'sd255 : next_rate < -10'sd256 ? 9'sh100 : next_rate[8:0];
            end else if (field_coast) begin
                field_age <= V_TRACK_WINDOW + 1'b1;
                if (!(&missed_fields)) missed_fields <= missed_fields + 1'b1;
                field_parity <= ~field_parity;
            end else field_age <= field_age + 1'b1;
        end
    end
    // gain only from a field on the trusted grid with mostly qualified lines
    wire        gain_ok = lev_n[4] && fld_trusted && lev_field >= 9'd128;
    reg  [15:0] dv_q; reg [9:0] dv_rem; reg [8:0] dv_den; reg [4:0] dv_n; reg dv_run;
    // ---- quality window ---------------------------------------------------------------
    reg  [10:0] qtim; reg [10:0] qcnt;
    wire        dv_bit = (16'd26112 >> (dv_n - 5'd1)) & 16'd1;
    wire [9:0]  dividend = {dv_rem[8:0], dv_bit};
    wire [10:0] div_diff = {1'b0, dividend} - {2'b0, dv_den};
    wire        div_bit = !div_diff[10];

    wire signed [12:0] e = (hc_cross > (HT >> 1)) ? $signed({1'b0, hc_cross}) - $signed({1'b0, HT}) : $signed({1'b0, hc_cross});
    wire inwin = e >= -13'sd40 && e <= 13'sd40;
    // this line's levels: averages of the two windows (y units)
    wire [8:0]  porch_line = acc[15:7];
    wire [9:0]  depth_line = {1'b0, porch_line} - {1'b0, tip_line};   // [9]: porch below tip
    wire [9:0]  depth_cur  = {1'b0, porch} - {1'b0, tip};
    wire        lev_shape_ok = seen && tip_all_low && porch_all_high && !depth_line[9] && depth_line >= 10'd16;
    // at least half the smoothed depth once the levels are acquired
    wire        lev_deep = !lev_n[4] || depth_cur[9] || {depth_line, 1'b0} >= depth_cur;
    wire        lev_line_ok = lev_shape_ok && (lev_deep || lev_miss == 7'd96);
    always @(posedge clk) begin
        if (rst) begin
            hc <= 12'd0; lock <= 4'd0; low <= 1'b0; low_len <= 12'd0; qual_pend <= 1'b0; hi_run <= 6'd0;
            tip <= 9'd120; porch <= 9'd168; tip_f <= 13'd1920; porch_f <= 13'd2688; lev_n <= 5'd0; seen <= 1'b0;
            linemin <= 9'h1ff; minprev <= 9'd100;
            vline <= 10'd0; field_lines <= 10'd0; locked <= 1'b0; khold <= 13'd0;
            k8 <= 16'd580; dv_q <= 16'd580; dv_run <= 1'b0;
            tip_all_low <= 1'b0; porch_all_high <= 1'b0; lev_miss <= 7'd0; lev_cnt <= 9'd0; lev_field <= 9'd0; fld_trusted <= 1'b0; qtim <= 11'd0; qcnt <= 11'd0; sync_q <= 11'd0;
        end else begin
            // line counter, with the flywheel correction below
            hc <= (hc >= HT - 12'd1) ? 12'd0 : hc + 12'd1;
            // ---- sync edges ----
            ysa <= ysa + {4'd0, y} - {4'd0, yf};
            if (!low && yf < slice) begin low <= 1'b1; low_len <= 12'd0; hc_cross <= hc; hi_run <= 6'd0; end
            else if (low && yf >= slice + 10'd4 && hi_run == HI_HOLD) begin low <= 1'b0; qual_pend <= 1'b0; end
            else if (low) begin
                hi_run <= yf >= slice + 10'd4 ? hi_run + 6'd1 : 6'd0;
                if (low_len != 12'hfff) low_len <= low_len + 12'd1;
            end
            if (low && low_len == 12'd80) begin                      // a sync pulse (>= 2 us)
                if ((lock != 4'd0 || coast) && inwin) begin
                    // pull in by e/4 (e/8 with adaptive sync once the lock is full: less jitter)
                    hc <= hc + 12'd1 - (adapt && lock == 4'd15 ? {{2{e[12]}}, e[12:3]} : {e[12], e[12:2]});
                    seen <= 1'b1;
                    qcnt <= qcnt + 11'd1;
                end else if (lock == 4'd0 && !coast) begin
                    hc <= low_len + 12'd1;                            // snap: the edge was hc = 0
                    lock <= 4'd1; seen <= 1'b1;
                end
            end
            // ---- levels: tip 40..103 and porch 220..347 clocks after the line start ----
            if (hc == 12'd40 || hc == 12'd220) acc <= y;
            else if ((hc > 12'd40 && hc < 12'd104) || (hc > 12'd220 && hc < 12'd348)) acc <= acc + y;
            if (hc == 12'd110) tip_line <= acc[14:6];
            if (hc == 12'd40) tip_all_low <= yf < slice; else if (hc > 12'd40 && hc < 12'd104 && yf >= slice) tip_all_low <= 1'b0;
            // (both windows on the comparator itself: low ends HI_HOLD samples after a pulse)
            if (hc == 12'd220) porch_all_high <= yf >= slice; else if (hc > 12'd220 && hc < 12'd348 && yf < slice) porch_all_high <= 1'b0;
            if (yf < linemin) linemin <= yf;
            if (lock == 4'd0) lev_n <= 5'd0;
            else if (hc == 12'd400 && lock >= 4'd8) begin
                if (lev_line_ok) begin
                    if (!lev_n[4]) lev_n <= lev_n + 5'd1;
                    if (lev_cnt != 9'h1ff) lev_cnt <= lev_cnt + 9'd1;
                    tip_f   <= tip_f - (tip_f >> 3) + {3'b0, tip_line, 1'b0};
                    porch_f <= porch_f - (porch_f >> 3) + {3'b0, porch_line, 1'b0};
                    tip <= tip_f[12:4]; porch <= porch_f[12:4];
                end
                // a real drop of the depth (lower deviation) is taken after 96
                // good-looking lines in a row (~6 ms) at full lock
                if (lev_shape_ok && !lev_deep && lock == 4'd15) begin
                    if (lev_miss != 7'd96) lev_miss <= lev_miss + 7'd1;
                end else lev_miss <= 7'd0;
            end
            // ---- line start ----
            if (hc == 12'd0) begin
                if (seen) begin if (lock != 4'd15) lock <= lock + 4'd1; end
                else if (lock != 4'd0) lock <= lock - 4'd1;
                seen <= 1'b0;
                if (&qtim[10:9]) begin qtim <= 11'd0; sync_q <= qcnt; qcnt <= 11'd0; end else qtim <= qtim + 11'd1;
                minprev <= linemin; linemin <= 9'h1ff;
                // keep lock: still "locked" for ~0.5 s (8000 lines) after the sync was lost
                if (lock >= 4'd8) khold <= 13'd8000; else if (khold != 13'd0) khold <= khold - 13'd1;
                locked <= lock >= 4'd8 || (keep_lock && khold != 13'd0);
                if (!(&vline)) vline <= vline + 10'd1;
            end
            if (field_event) begin
                field_lines <= vline;
                lev_field <= lev_cnt; lev_cnt <= 9'd0; fld_trusted <= field_accept;
                vline <= 10'd0;
            end
            // ---- gain once per field: k8 = 26112 / max(porch - tip, 8), restoring division ----
            // (only from qualified levels on a trusted field; otherwise k8 holds)
            if (vline == 10'd5 && hc == 12'd0 && gain_ok) begin
                dv_den <= (porch > tip + 9'd8) ? porch - tip : 9'd8;
                dv_q <= 16'd0; dv_rem <= 10'd0; dv_n <= 5'd16; dv_run <= 1'b1;
            end else if (dv_run) begin
                dv_rem <= div_bit ? div_diff[9:0] : dividend;
                dv_q <= {dv_q[14:0], div_bit};
                dv_n <= dv_n - 5'd1;
                if (dv_n == 5'd1) dv_run <= 1'b0;
            end else k8 <= dv_q;
        end
    end
endmodule
`default_nettype wire
