// ============================================================================
//  File    : rtl/hdmi_out.sv
//  Purpose : Shows the GPU's W x H colour buffer on a monitor at 640x480 @ 60 Hz
//            (each framebuffer pixel drawn as a 2x2 block when W x H = 320x240).
//
//  Two clock domains, both from the SAME MMCM (so they are phase-related):
//    clk     100 MHz  GPU clock. Scan counters + framebuffer reads live here;
//                     they advance once every 4 clocks (= one 25 MHz pixel).
//    pix_clk  25 MHz  TMDS encoders. They sample values that were held stable
//                     for 4 GPU clocks, so the crossing is a plain synchronous
//                     path (Vivado times it as 100 MHz -> 25 MHz, 10 ns).
//
//  Framebuffer access: drives fb_x / fb_y; gpu_core returns fb_data (RGB444 in
//  bits [11:0]) two clocks later through the readback port. While the ARM is
//  doing a READ, the port belongs to the readback and the monitor may glitch
//  for that frame only.
//
//  Output: three 10-bit TMDS symbols per pixel clock (sym_r, sym_g, sym_b);
//  rtl/tmds_phy.sv serialises them to the HDMI pins.
// ============================================================================
module hdmi_out #(
    parameter int W = 320,
    parameter int H = 240
) (
    input  logic                  clk,
    input  logic                  rst_n,
    output logic [$clog2(W)-1:0]  fb_x,
    output logic [$clog2(H)-1:0]  fb_y,
    input  logic [15:0]           fb_data,

    input  logic                  pix_clk,
    output logic [9:0]            sym_b,      // channel 0 (carries hsync/vsync)
    output logic [9:0]            sym_g,      // channel 1
    output logic [9:0]            sym_r       // channel 2
);
    // 640x480 @ 60 Hz (25 MHz pixel clock; 25.175 is nominal, 25.0 works)
    localparam int HA = 640, HF = 16, HS = 96, HB = 48, HT = HA + HF + HS + HB;   // 800
    localparam int VA = 480, VF = 10, VS = 2,  VB = 33, VT = VA + VF + VS + VB;   // 525
    localparam int SX = (W >= 640) ? 0 : $clog2(640 / W);   // 1 for 320 (2x), 2 for 160 (4x)
    localparam int SY = (H >= 480) ? 0 : $clog2(480 / H);

    // ---------------- GPU clock domain --------------------------------------
    logic [1:0] ph;                     // 0..3, one pixel = 4 GPU clocks
    logic [9:0] h, v;                   // position being FETCHED (shown next period)
    logic       f_de, f_hs, f_vs;       // sync/enable for the fetched position
    logic       o_de, o_hs, o_vs;       // for the position being SHOWN now
    logic [11:0] o_rgb;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ph <= '0;  h <= '0;  v <= '0;
            fb_x <= '0;  fb_y <= '0;
            f_de <= 1'b0;  f_hs <= 1'b1;  f_vs <= 1'b1;
            o_de <= 1'b0;  o_hs <= 1'b1;  o_vs <= 1'b1;  o_rgb <= '0;
        end else begin
            ph <= ph + 2'd1;
            if (ph == 2'd3) begin
                // 1) the read issued 4 clocks ago is back: move it to the output
                o_de  <= f_de;
                o_hs  <= f_hs;
                o_vs  <= f_vs;
                o_rgb <= f_de ? fb_data[11:0] : 12'h000;
                // 2) start fetching (h, v)
                f_de <= (h < 10'(HA)) && (v < 10'(VA));
                f_hs <= ~((h >= 10'(HA + HF)) && (h < 10'(HA + HF + HS)));   // active low
                f_vs <= ~((v >= 10'(VA + VF)) && (v < 10'(VA + VF + VS)));   // active low
                fb_x <= (h < 10'(HA)) ? ($clog2(W))'(h >> SX) : '0;
                fb_y <= (v < 10'(VA)) ? ($clog2(H))'(v >> SY) : '0;
                // 3) next position
                if (h == 10'(HT - 1)) begin
                    h <= '0;
                    v <= (v == 10'(VT - 1)) ? '0 : v + 10'd1;
                end else begin
                    h <= h + 10'd1;
                end
            end
        end
    end

    // ---------------- pixel clock domain ------------------------------------
    logic        p_de, p_hs, p_vs;
    logic [23:0] p_rgb;
    logic [1:0]  p_rst_sync;
    logic        p_rst;
    always_ff @(posedge pix_clk or negedge rst_n) begin
        if (!rst_n) p_rst_sync <= 2'b11;
        else        p_rst_sync <= {p_rst_sync[0], 1'b0};
    end
    assign p_rst = p_rst_sync[1];

    always_ff @(posedge pix_clk) begin
        p_de  <= o_de;
        p_hs  <= o_hs;
        p_vs  <= o_vs;
        // RGB444 -> RGB888 by repeating each nibble (0xA -> 0xAA)
        p_rgb <= {o_rgb[11:8], o_rgb[11:8], o_rgb[7:4], o_rgb[7:4], o_rgb[3:0], o_rgb[3:0]};
    end

    tmds_encoder u_b (.clk(pix_clk), .rst(p_rst), .d(p_rgb[7:0]),   .c0(p_hs), .c1(p_vs), .de(p_de), .q(sym_b));
    tmds_encoder u_g (.clk(pix_clk), .rst(p_rst), .d(p_rgb[15:8]),  .c0(1'b0), .c1(1'b0), .de(p_de), .q(sym_g));
    tmds_encoder u_r (.clk(pix_clk), .rst(p_rst), .d(p_rgb[23:16]), .c0(1'b0), .c1(1'b0), .de(p_de), .q(sym_r));

    logic unused;
    assign unused = ^fb_data[15:12];
endmodule
