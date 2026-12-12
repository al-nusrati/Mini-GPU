// ============================================================================
//  File    : rtl/tmds_phy.sv
//  Purpose : Serialises 3 TMDS channels + the TMDS clock to the HDMI pins.
//            Xilinx 7-series OSERDESE2 in 10:1 DDR mode (master + slave),
//            then OBUFDS with IOSTANDARD TMDS_33 (set in the .xdc).
//            ser_clk must be 5 x pix_clk (125 MHz for 25 MHz) from the same MMCM.
//  Sim     : under Verilator the Xilinx primitives are replaced by a stub
//            (the TMDS symbols are checked directly in sim/tb_hdmi.sv).
// ============================================================================
module tmds_phy (
    input  logic       pix_clk,
    input  logic       ser_clk,
    input  logic       rst_n,
    input  logic [9:0] sym_b,
    input  logic [9:0] sym_g,
    input  logic [9:0] sym_r,
    output logic       hdmi_clk_p,
    output logic       hdmi_clk_n,
    output logic [2:0] hdmi_d_p,
    output logic [2:0] hdmi_d_n
);
    // OSERDESE2 reset: held for a few pix_clk cycles, released synchronously
    logic [3:0] rst_sr;
    always_ff @(posedge pix_clk or negedge rst_n) begin
        if (!rst_n) rst_sr <= 4'hF;
        else        rst_sr <= {rst_sr[2:0], 1'b0};
    end
    logic rst;
    assign rst = rst_sr[3];

    logic [9:0] words [4];
    assign words[0] = sym_b;
    assign words[1] = sym_g;
    assign words[2] = sym_r;
    assign words[3] = 10'b0000011111;        // TMDS clock channel: 5 high, 5 low

    logic [3:0] ser;

`ifdef VERILATOR
    // simulation stub: no serial output
    assign ser = {3'b000, ^{words[0], words[1], words[2], rst, ser_clk}};
    assign hdmi_clk_p = ser[3];   assign hdmi_clk_n = ~ser[3];
    assign hdmi_d_p   = ser[2:0]; assign hdmi_d_n   = ~ser[2:0];
`else
    genvar i;
    generate
        for (i = 0; i < 4; i = i + 1) begin : g_ch
            logic s1, s2;
            OSERDESE2 #(
                .DATA_RATE_OQ("DDR"), .DATA_RATE_TQ("SDR"), .DATA_WIDTH(10),
                .SERDES_MODE("MASTER"), .TRISTATE_WIDTH(1),
                .TBYTE_CTL("FALSE"), .TBYTE_SRC("FALSE"),
                .INIT_OQ(1'b0), .SRVAL_OQ(1'b0)
            ) u_master (
                .OQ(ser[i]), .OFB(), .TQ(), .TFB(), .SHIFTOUT1(), .SHIFTOUT2(), .TBYTEOUT(),
                .CLK(ser_clk), .CLKDIV(pix_clk),
                .D1(words[i][0]), .D2(words[i][1]), .D3(words[i][2]), .D4(words[i][3]),
                .D5(words[i][4]), .D6(words[i][5]), .D7(words[i][6]), .D8(words[i][7]),
                .TCE(1'b0), .OCE(1'b1), .TBYTEIN(1'b0), .RST(rst),
                .SHIFTIN1(s1), .SHIFTIN2(s2),
                .T1(1'b0), .T2(1'b0), .T3(1'b0), .T4(1'b0)
            );
            OSERDESE2 #(
                .DATA_RATE_OQ("DDR"), .DATA_RATE_TQ("SDR"), .DATA_WIDTH(10),
                .SERDES_MODE("SLAVE"), .TRISTATE_WIDTH(1),
                .TBYTE_CTL("FALSE"), .TBYTE_SRC("FALSE"),
                .INIT_OQ(1'b0), .SRVAL_OQ(1'b0)
            ) u_slave (
                .OQ(), .OFB(), .TQ(), .TFB(), .SHIFTOUT1(s1), .SHIFTOUT2(s2), .TBYTEOUT(),
                .CLK(ser_clk), .CLKDIV(pix_clk),
                .D1(1'b0), .D2(1'b0), .D3(words[i][8]), .D4(words[i][9]),
                .D5(1'b0), .D6(1'b0), .D7(1'b0), .D8(1'b0),
                .TCE(1'b0), .OCE(1'b1), .TBYTEIN(1'b0), .RST(rst),
                .SHIFTIN1(1'b0), .SHIFTIN2(1'b0),
                .T1(1'b0), .T2(1'b0), .T3(1'b0), .T4(1'b0)
            );
        end
    endgenerate
    OBUFDS u_clk (.I(ser[3]), .O(hdmi_clk_p), .OB(hdmi_clk_n));
    OBUFDS u_d0  (.I(ser[0]), .O(hdmi_d_p[0]), .OB(hdmi_d_n[0]));
    OBUFDS u_d1  (.I(ser[1]), .O(hdmi_d_p[1]), .OB(hdmi_d_n[1]));
    OBUFDS u_d2  (.I(ser[2]), .O(hdmi_d_p[2]), .OB(hdmi_d_n[2]));
`endif
endmodule
