// ============================================================================
//  File    : rtl/depth_unit.sv
//  Purpose : Banked depth (Z) buffer + color framebuffer + clear engine +
//            readback port. LANES banks; pixel (x, y) lives in
//              bank = x mod LANES,  address = y * (W / LANES) + x / LANES
//            so the LANES pixels of one rasterizer group hit LANES different
//            banks and are all handled in the same clock.
//
//  Fragment pipeline, per bank (2 stages)
//    cycle t   : fragment arrives -> read stored depth at its address
//    cycle t+1 : stored depth ready -> if new depth < stored: write depth + color
//
//  Clear engine: writes depth = 0xFFFF and color = clear_color to every
//  address of every bank, one address per clock (W*H/LANES cycles).
//  Readback: (rb_bank, rb_addr) -> rb_data one cycle later (color only).
// ============================================================================
module depth_unit #(
    parameter int W     = 160,
    parameter int H     = 120,
    parameter int LANES = 1
) (
    input  logic                         clk,
    input  logic                         rst_n,
    // fragments from rasterizer
    input  logic [LANES-1:0]             frag_valid,
    input  logic [$clog2(W*H/LANES)-1:0] frag_addr,
    input  logic [16*LANES-1:0]          frag_depth,
    input  logic [15:0]                  frag_color,
    // clear
    input  logic                         clear_start,
    input  logic [15:0]                  clear_color,
    output logic                         clear_busy,
    // readback
    input  logic [$clog2(W*H/LANES)-1:0] rb_addr,
    input  logic [(LANES > 1 ? $clog2(LANES) : 1)-1:0] rb_bank,
    output logic [15:0]                  rb_data,
    // counter
    input  logic                         count_reset,
    output logic [31:0]                  pix_written
);
    localparam int NB = W * H / LANES;            // words per bank
    localparam int AW = $clog2(NB);
    localparam int CW = $clog2(LANES + 1);

    // ---------------- stage 1 registers (shared address, per-lane data) ----
    logic [LANES-1:0]    s1_valid;
    logic [AW-1:0]       s1_addr;
    logic [16*LANES-1:0] s1_depth;
    logic [15:0]         s1_color;

    // ---------------- clear engine -----------------------------------------
    logic [AW-1:0] clr_addr;
    logic [15:0]   clr_color;

    logic [LANES-1:0] pass;
    logic [15:0]      bank_rb [LANES];
    logic [(LANES > 1 ? $clog2(LANES) : 1)-1:0] rb_bank_q;

    for (genvar b = 0; b < LANES; b++) begin : g_bank
        logic [15:0]   stored_depth;
        logic          we;
        logic [AW-1:0] waddr;
        logic [15:0]   wdepth, wcolor;

        assign pass[b] = s1_valid[b] && (s1_depth[16*b +: 16] < stored_depth);

        always_comb begin
            if (clear_busy) begin
                we = 1'b1;  waddr = clr_addr;  wdepth = 16'hFFFF;  wcolor = clr_color;
            end else begin
                we = pass[b];  waddr = s1_addr;  wdepth = s1_depth[16*b +: 16];  wcolor = s1_color;
            end
        end

        sdp_ram #(.WIDTH(16), .DEPTH(NB)) u_depth (
            .clk(clk), .we(we), .waddr(waddr), .wdata(wdepth),
            .raddr(frag_addr), .rdata(stored_depth));

        sdp_ram #(.WIDTH(16), .DEPTH(NB)) u_color (
            .clk(clk), .we(we), .waddr(waddr), .wdata(wcolor),
            .raddr(rb_addr), .rdata(bank_rb[b]));
    end

    // readback: banks are read in parallel, the wanted one is picked a cycle later
    assign rb_data = bank_rb[rb_bank_q];

    // popcount of the lanes that won the depth test this cycle
    // n_pass_q: one register stage so the BRAM -> compare -> popcount -> 32-bit add
    // chain is split in two (needed for timing at LANES = 8)
    logic [CW-1:0] n_pass, n_pass_q;
    always_comb begin
        n_pass = '0;
        for (int i = 0; i < LANES; i++) n_pass = n_pass + CW'(pass[i]);
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s1_valid <= '0;  clear_busy <= 1'b0;  clr_addr <= '0;  clr_color <= '0;
            pix_written <= '0;  rb_bank_q <= '0;  n_pass_q <= '0;
        end else begin
            s1_valid  <= frag_valid;
            s1_addr   <= frag_addr;
            s1_depth  <= frag_depth;
            s1_color  <= frag_color;
            rb_bank_q <= rb_bank;

            n_pass_q <= count_reset ? '0 : n_pass;
            if (count_reset) pix_written <= '0;
            else             pix_written <= pix_written + 32'(n_pass_q);

            if (clear_start && !clear_busy) begin
                clear_busy <= 1'b1;
                clr_addr   <= '0;
                clr_color  <= clear_color;
            end else if (clear_busy) begin
                if (clr_addr == AW'(NB - 1)) clear_busy <= 1'b0;
                clr_addr <= clr_addr + 1'b1;
            end
        end
    end
endmodule
