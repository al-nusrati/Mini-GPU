// ============================================================================
//  File    : rtl/rasterizer.sv
//  Purpose : The GPU's core. Reads triangles from tri memory one by one and
//            walks each one's bounding box LANES pixels per clock (SIMD),
//            sending every covered pixel ("fragment") to depth_unit.sv.
//
//  Triangle word (208 bits, little-endian byte order as sent by the host)
//    [15:0] x0  [31:16] y0  [47:32] x1  [63:48] y1  [79:64] x2  [95:80] y2
//    [127:96] z0 (Q16.16 depth at v0)  [159:128] dz/dx  [191:160] dz/dy
//    [207:192] color
//    Coordinates are integer pixels, must stay in -2048 .. 2047.
//
//  Math (all integer, same as golden/golden.cpp)
//    edge e(a->b, p) = (px-ax)*(by-ay) - (py-ay)*(bx-ax)
//    e0 = e(v1->v2), e1 = e(v2->v0), e2 = e(v0->v1)
//    area = e2 at p = v2.  area <= 0 -> back-facing or flat -> skipped
//    inside = all of (e_i - bias_i) >= 0   (bias = 0 on top-left edges, else 1)
//    stepping right adds A_i = by-ay, stepping down adds B_i = ax-bx
//    depth z steps the same way with dz/dx, dz/dy (48-bit accumulator)
//
//  Parallel lanes (LANES = 1, 2, 4 or 8)
//    The box is walked in GROUPS of LANES pixels whose x starts at a multiple
//    of LANES: group g covers x = g*LANES + i, lane i = 0..LANES-1.
//    Lane i always lands in memory bank i (bank = x mod LANES), so the lanes
//    never fight over a memory port. Lanes left or right of the box are masked.
//    Lane i's values = group value + i*step (offsets computed once in setup).
//
//  Cycles per triangle:  culled = 5
//                        drawn  = 6 + box_height * groups_per_row
//    groups_per_row = (maxx >> log2(LANES)) - (minx >> log2(LANES)) + 1
//    FETCH -> LATCH -> SETUP1 -> SETUP2 -> [SETUP3 -> WALK ... ] -> NEXT
//
//  Depth hazard: depth_unit needs 2 cycles (read, then write). Inside a
//  triangle every group writes a new address; between triangles the setup
//  takes at least 6 cycles, so the hazard never occurs.
// ============================================================================
module rasterizer #(
    parameter int W        = 320,
    parameter int H        = 240,
    parameter int MAX_TRIS = 2048,
    parameter int LANES    = 1
) (
    input  logic                         clk,
    input  logic                         rst_n,
    input  logic                         start,       // 1-cycle pulse
    input  logic [$clog2(MAX_TRIS):0]    tri_count,
    output logic [$clog2(MAX_TRIS)-1:0]  tri_raddr,
    input  logic [207:0]                 tri_rdata,
    output logic                         busy,
    output logic                         done,        // 1-cycle pulse
    // fragments out (registered): one per lane, all at the same bank address
    output logic [LANES-1:0]             frag_valid,
    output logic [$clog2(W*H/LANES)-1:0] frag_addr,   // address inside each bank
    output logic [16*LANES-1:0]          frag_depth,  // lane i at [16i+15:16i]
    output logic [15:0]                  frag_color,
    // performance counters (cleared on start)
    output logic [31:0]                  pix_tested,
    output logic [31:0]                  pix_inside
);
    localparam int LG  = $clog2(LANES);               // 0, 1, 2, 3
    localparam int BW  = W / LANES;                   // bank row width
    localparam int AW  = $clog2(W * H / LANES);
    localparam int IW  = $clog2(MAX_TRIS);
    localparam int CW  = $clog2(LANES + 1);           // popcount width

    typedef enum logic [3:0] {IDLE, FETCH, LATCH, SETUP1, SETUP2, SETUP3, WALK, NEXT, DONE} state_t;
    state_t state;

    logic [IW:0] idx;
    assign tri_raddr = idx[IW-1:0];
    assign busy      = (state != IDLE);

    // ---------------- latched triangle -------------------------------------
    logic signed [15:0] x0, y0, x1, y1, x2, y2;
    logic signed [31:0] z0, dzdx, dzdy;
    logic        [15:0] color;

    // ---------------- setup results ----------------------------------------
    logic signed [31:0] a0, a1, a2, b0, b1, b2;          // step right / down
    logic        [2:0]  bias;                            // 1 = not top-left
    logic signed [31:0] area;
    logic signed [15:0] minx, maxx, miny, maxy, gx0;     // gx0 = first group x

    logic signed [31:0] p0a, p0b, p1a, p1b, p2a, p2b;
    logic signed [47:0] pzx, pzy;
    logic        [AW-1:0] addr_start;

    // ---------------- walk state -------------------------------------------
    logic signed [15:0] gx, y;                            // group start x, row
    logic signed [31:0] e0, e1, e2, r0, r1, r2;           // at group start / row start
    logic signed [47:0] z, zr;
    logic        [AW-1:0] addr, addr_r;

    // ---------------- helpers -----------------------------------------------
    function automatic logic signed [15:0] min3(input logic signed [15:0] a, b, c);
        logic signed [15:0] m;
        m = (a < b) ? a : b;
        return (m < c) ? m : c;
    endfunction
    function automatic logic signed [15:0] max3(input logic signed [15:0] a, b, c);
        logic signed [15:0] m;
        m = (a > b) ? a : b;
        return (m > c) ? m : c;
    endfunction
    function automatic logic not_top_left(input logic signed [15:0] ax, ay, bx, by);
        logic signed [16:0] dx, dy;
        dx = 17'(bx) - 17'(ax);
        dy = 17'(by) - 17'(ay);
        return !((dy > 0) || (dy == 0 && dx < 0));
    endfunction
    /* verilator lint_off UNUSEDSIGNAL */          // low 16 bits are the fraction
    function automatic logic [15:0] sat_depth(input logic signed [47:0] zz);
        logic signed [31:0] d;
        d = zz[47:16];                             // arithmetic >> 16
        if (d < 0)          return 16'd0;
        else if (d > 65535) return 16'hFFFF;
        else                return d[15:0];
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */
    // x aligned down to a multiple of LANES (works for negative x too)
    function automatic logic signed [15:0] align(input logic signed [15:0] xx);
        return (xx >>> LG) <<< LG;
    endfunction

    logic signed [15:0] bx0, bx1, by0, by1;               // unclamped box
    assign bx0 = min3(x0, x1, x2);
    assign bx1 = max3(x0, x1, x2);
    assign by0 = min3(y0, y1, y2);
    assign by1 = max3(y0, y1, y2);

    // ---------------- per-lane combinational values ------------------------
    logic [LANES-1:0] lane_in_box, lane_inside;
    logic [16*LANES-1:0] lane_depth;
    /* verilator lint_off UNUSEDSIGNAL */            // only the sign bits are used
    always_comb begin
        for (int i = 0; i < LANES; i++) begin
            logic signed [31:0] le0, le1, le2;
            logic signed [47:0] lz;
            logic signed [15:0] lx;
            lx  = gx + 16'(i);
            le0 = e0 + a0 * i;                            // i is a constant per lane
            le1 = e1 + a1 * i;
            le2 = e2 + a2 * i;
            lz  = z + 48'(dzdx) * i;
            lane_in_box[i] = (lx >= minx) && (lx <= maxx);
            lane_inside[i] = lane_in_box[i] && !le0[31] && !le1[31] && !le2[31];
            lane_depth[16*i +: 16] = sat_depth(lz);
        end
    end
    /* verilator lint_on UNUSEDSIGNAL */

    // popcounts for the counters
    logic [CW-1:0] n_box, n_in;
    always_comb begin
        n_box = '0;  n_in = '0;
        for (int i = 0; i < LANES; i++) begin
            n_box = n_box + CW'(lane_in_box[i]);
            n_in  = n_in  + CW'(lane_inside[i]);
        end
    end

    logic last_group;
    assign last_group = (gx + 16'(LANES) > maxx);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;  idx <= '0;  done <= 1'b0;  frag_valid <= '0;
            pix_tested <= '0;  pix_inside <= '0;
        end else begin
            done       <= 1'b0;
            frag_valid <= '0;

            case (state)
            IDLE: if (start) begin
                idx        <= '0;
                pix_tested <= '0;
                pix_inside <= '0;
                state      <= (tri_count == 0) ? DONE : FETCH;
            end

            FETCH: state <= LATCH;                        // RAM read in flight

            LATCH: begin
                x0 <= tri_rdata[15:0];    y0 <= tri_rdata[31:16];
                x1 <= tri_rdata[47:32];   y1 <= tri_rdata[63:48];
                x2 <= tri_rdata[79:64];   y2 <= tri_rdata[95:80];
                z0 <= tri_rdata[127:96];  dzdx <= tri_rdata[159:128];
                dzdy <= tri_rdata[191:160];
                color <= tri_rdata[207:192];
                state <= SETUP1;
            end

            SETUP1: begin
                a0 <= 32'(y2) - 32'(y1);   b0 <= 32'(x1) - 32'(x2);
                a1 <= 32'(y0) - 32'(y2);   b1 <= 32'(x2) - 32'(x0);
                a2 <= 32'(y1) - 32'(y0);   b2 <= 32'(x0) - 32'(x1);
                bias[0] <= not_top_left(x1, y1, x2, y2);
                bias[1] <= not_top_left(x2, y2, x0, y0);
                bias[2] <= not_top_left(x0, y0, x1, y1);
                area <= (32'(x2) - 32'(x0)) * (32'(y1) - 32'(y0))
                      - (32'(y2) - 32'(y0)) * (32'(x1) - 32'(x0));
                minx <= (bx0 < 0)          ? 16'sd0 : bx0;
                maxx <= (bx1 > 16'(W - 1)) ? 16'(W - 1) : bx1;
                miny <= (by0 < 0)          ? 16'sd0 : by0;
                maxy <= (by1 > 16'(H - 1)) ? 16'(H - 1) : by1;
                gx0  <= align((bx0 < 0) ? 16'sd0 : bx0);
                state <= SETUP2;
            end

            SETUP2: begin
                if (area <= 0 || minx > maxx || miny > maxy) begin
                    state <= NEXT;                        // culled
                end else begin
                    // start values at (gx0, miny): the first group's lane 0
                    p0a <= (32'(gx0) - 32'(x1)) * a0;   p0b <= (32'(miny) - 32'(y1)) * b0;
                    p1a <= (32'(gx0) - 32'(x2)) * a1;   p1b <= (32'(miny) - 32'(y2)) * b1;
                    p2a <= (32'(gx0) - 32'(x0)) * a2;   p2b <= (32'(miny) - 32'(y0)) * b2;
                    pzx <= 48'(dzdx) * (48'(gx0) - 48'(x0));
                    pzy <= 48'(dzdy) * (48'(miny) - 48'(y0));
                    addr_start <= AW'(miny) * AW'(BW) + AW'(gx0 >>> LG);
                    state <= SETUP3;
                end
            end

            SETUP3: begin
                e0 <= p0a + p0b - 32'(bias[0]);   r0 <= p0a + p0b - 32'(bias[0]);
                e1 <= p1a + p1b - 32'(bias[1]);   r1 <= p1a + p1b - 32'(bias[1]);
                e2 <= p2a + p2b - 32'(bias[2]);   r2 <= p2a + p2b - 32'(bias[2]);
                z  <= 48'(z0) + pzx + pzy;        zr <= 48'(z0) + pzx + pzy;
                addr <= addr_start;               addr_r <= addr_start;
                gx <= gx0;  y <= miny;
                state <= WALK;
            end

            WALK: begin
                // emit this group of LANES pixels
                pix_tested <= pix_tested + 32'(n_box);
                pix_inside <= pix_inside + 32'(n_in);
                frag_valid <= lane_inside;
                frag_addr  <= addr;
                frag_depth <= lane_depth;
                frag_color <= color;

                // move to the next group
                if (last_group) begin
                    if (y == maxy) begin
                        state <= NEXT;
                    end else begin
                        y  <= y + 1'b1;   gx <= gx0;
                        r0 <= r0 + b0;    e0 <= r0 + b0;
                        r1 <= r1 + b1;    e1 <= r1 + b1;
                        r2 <= r2 + b2;    e2 <= r2 + b2;
                        zr <= zr + 48'(dzdy);  z <= zr + 48'(dzdy);
                        addr_r <= addr_r + AW'(BW);  addr <= addr_r + AW'(BW);
                    end
                end else begin
                    gx <= gx + 16'(LANES);
                    e0 <= e0 + (a0 <<< LG);  e1 <= e1 + (a1 <<< LG);  e2 <= e2 + (a2 <<< LG);
                    z  <= z + (48'(dzdx) <<< LG);
                    addr <= addr + 1'b1;
                end
            end

            NEXT: begin
                idx   <= idx + 1'b1;
                state <= (idx + 1'b1 == tri_count) ? DONE : FETCH;
            end

            DONE: begin
                done  <= 1'b1;
                state <= IDLE;
            end

            default: state <= IDLE;
            endcase
        end
    end
endmodule
