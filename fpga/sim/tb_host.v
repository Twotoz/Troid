// Troid: host_link.v: cell writes, settings, relay to the C5s and the status reply
`timescale 1ns/1ps
module tb_host;
    parameter real SKEW = 1.015;
    reg clk = 0, rst = 1; always #18.5185 clk = ~clk;
    localparam real BIT = 1.0e9 / 460800;
    reg rx = 1; wire tx, we; wire [10:0] wa; wire [11:0] wd; wire [6:0] set;
    host_link u (.clk(clk), .rst(rst), .rx(rx), .tx(tx), .we(we), .waddr(wa), .wdata(wd), .set(set), .st_flags(8'h5b), .st_q(6'h30), .st_w(24'h332211));
    reg [11:0] cells [0:2047]; always @(posedge clk) if (we) cells[wa] <= wd;
    task send(input [7:0] b); integer i; begin rx = 0; #(BIT * SKEW); for (i = 0; i < 8; i = i + 1) begin rx = b[i]; #(BIT * SKEW); end rx = 1; #(BIT * SKEW); end endtask
    task w16(input [15:0] v); begin send(v[15:8]); send(v[7:0]); end endtask
    reg [7:0] got [0:63]; integer ng = 0; reg [7:0] r; integer j;
    always begin @(negedge tx); if (!rst) begin #(BIT * 1.5); for (j = 0; j < 8; j = j + 1) begin r[j] = tx; #BIT; end if (tx !== 1) begin $display("framing"); $fatal; end got[ng] = r; ng = ng + 1; end end
    task chk(input ok, input [8*24-1:0] what); if (!ok) begin $display("FAIL %0s", what); $fatal; end endtask
    integer k;
    initial begin
        #1000 rst = 0; #5000;
        chk(set == 7'b0001110, "default settings");
        w16({5'd0, 11'd1319}); w16(16'h4abc); w16(16'h4123); w16({5'd0, 11'd5}); w16(16'h4fff);
        chk(cells[1319] == 12'habc && cells[1320] == 12'h123 && cells[5] == 12'hfff, "cells");
        w16(16'h8071); chk(set == 7'h71, "settings");
        w16(16'hc004); send(8'hC5); send(8'h43); send(8'h08); send(8'h79 ^ 8'h08); w16(16'h8006); #(BIT * 14);
        chk(ng == 4 && got[0] == 8'hC5 && got[1] == 8'h43 && got[2] == 8'h08 && got[3] == 8'h71 && set == 7'h06, "relay");
        send(8'h40); #2500000; w16(16'h8015); chk(set == 7'h15, "resync after a lost byte");
        // 28 bytes back to back at this baud skew
        ng = 0; w16(16'hc01c); for (k = 0; k < 28; k = k + 1) send(8'h37 * k); #(BIT * 24);
        chk(ng == 28, "relay count"); for (k = 0; k < 28; k = k + 1) chk(got[k] == ((8'h37 * k) & 255), "relay data");
        ng = 0; w16(16'he0a7); #(BIT * 100);
        chk(ng == 8 && got[0] == 8'hC6 && got[1] == 8'ha7 && got[2] == 8'h5b && got[3] == 8'h70 && got[4] == 8'h11 && got[5] == 8'h22 && got[6] == 8'h33
            && got[7] == (8'ha7 ^ 8'h5b ^ 8'h70 ^ 8'h11 ^ 8'h22 ^ 8'h33), "status");
        $display("PASS"); $finish;
    end
endmodule
