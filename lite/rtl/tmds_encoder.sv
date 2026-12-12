// ============================================================================
//  File    : rtl/tmds_encoder.sv
//  Purpose : DVI/HDMI TMDS 8b/10b encoder for one colour channel (DVI 1.0 spec).
//            de = 1: encode 8-bit pixel data (with DC balance).
//            de = 0: send one of the 4 control tokens selected by {c1, c0}.
//            Output is registered; bit 0 is transmitted first.
// ============================================================================
module tmds_encoder (
    input  logic       clk,          // pixel clock
    input  logic       rst,          // synchronous, active high
    input  logic [7:0] d,
    input  logic       c0,
    input  logic       c1,
    input  logic       de,
    output logic [9:0] q
);
    function automatic logic [3:0] ones8(input logic [7:0] x);
        logic [3:0] n;
        n = '0;
        for (int i = 0; i < 8; i++) n = n + 4'(x[i]);
        return n;
    endfunction

    // stage 1: transition-minimised 9-bit word q_m
    function automatic logic [8:0] minimise(input logic [7:0] x, input logic xn);
        logic [8:0] t;
        t[0] = x[0];
        for (int i = 1; i < 8; i++) t[i] = xn ? ~(t[i-1] ^ x[i]) : (t[i-1] ^ x[i]);
        t[8] = ~xn;
        return t;
    endfunction
    logic [3:0] n1d;
    logic       use_xnor;
    logic [8:0] q_m;
    assign n1d      = ones8(d);
    assign use_xnor = (n1d > 4'd4) || (n1d == 4'd4 && d[0] == 1'b0);
    assign q_m      = minimise(d, use_xnor);

    // stage 2: DC balance using the running disparity cnt
    logic signed [4:0] n1q, n0q, cnt, cnt_nx;
    logic [9:0]        q_nx;
    always_comb begin
        n1q = 5'(ones8(q_m[7:0]));
        n0q = 5'sd8 - n1q;
        if (cnt == 0 || n1q == n0q) begin
            q_nx   = {~q_m[8], q_m[8], q_m[8] ? q_m[7:0] : ~q_m[7:0]};
            cnt_nx = q_m[8] ? cnt + (n1q - n0q) : cnt + (n0q - n1q);
        end else if ((cnt > 0 && n1q > n0q) || (cnt < 0 && n0q > n1q)) begin
            q_nx   = {1'b1, q_m[8], ~q_m[7:0]};
            cnt_nx = cnt + (q_m[8] ? 5'sd2 : 5'sd0) + (n0q - n1q);
        end else begin
            q_nx   = {1'b0, q_m[8], q_m[7:0]};
            cnt_nx = cnt - (q_m[8] ? 5'sd0 : 5'sd2) + (n1q - n0q);
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            q   <= 10'b1101010100;
            cnt <= '0;
        end else if (de) begin
            q   <= q_nx;
            cnt <= cnt_nx;
        end else begin
            cnt <= '0;
            case ({c1, c0})
                2'b00:   q <= 10'b1101010100;
                2'b01:   q <= 10'b0010101011;
                2'b10:   q <= 10'b0101010100;
                default: q <= 10'b1010101011;
            endcase
        end
    end
endmodule
