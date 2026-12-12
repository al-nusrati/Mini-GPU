// ============================================================================
//  File    : sim/tb_hdmi.sv
//  Purpose : gpu_core + hdmi_out together. Draws a scene exactly like
//            tb_gpu.sv (display reads run the whole time), then records the
//            TMDS symbols of 2 full video frames for pc/check_hdmi.py, which
//            decodes them and compares the picture with the golden image.
//
//  Plusargs : +SCENE=scenes/teapot.hex  +OUT=results/teapot_sim.hex
//             +TMDS=results/teapot_tmds.txt
// ============================================================================
`timescale 1ns/1ps
module tb_hdmi;
    localparam int MAXB = 65536;

    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;                         // 100 MHz

    logic       in_valid, in_ready, out_valid, out_ready, busy, overflow;
    logic [7:0] in_data, out_data;
    logic [11:0] tri_count;

    gpu_core #(.W(320), .H(240), .MAX_TRIS(2048)) dut (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .in_data(in_data), .in_ready(in_ready),
        .out_valid(out_valid), .out_data(out_data), .out_ready(out_ready),
        .busy(busy), .overflow(overflow), .tri_count(tri_count),
        .disp_x(disp_x), .disp_y(disp_y), .disp_data(disp_data));

    // 25 MHz pixel clock, rising on every 4th rising edge of clk (same MMCM on the board)
    logic       pix_clk = 0;
    logic [1:0] pdiv = 0;
    always @(posedge clk) begin pdiv <= pdiv + 2'd1; pix_clk <= (pdiv == 2'd1); end

    logic [8:0]  disp_x;
    logic [7:0]  disp_y;
    logic [15:0] disp_data;
    logic [9:0]  sym_b, sym_g, sym_r;
    hdmi_out #(.W(320), .H(240)) u_hdmi (
        .clk(clk), .rst_n(rst_n),
        .fb_x(disp_x), .fb_y(disp_y), .fb_data(disp_data),
        .pix_clk(pix_clk), .sym_b(sym_b), .sym_g(sym_g), .sym_r(sym_r));

    // TMDS recorder (pixel clock domain)
    int  tfd = 0, nsym = 0;
    bit  rec = 0;
    string tmds_path;
    always @(posedge pix_clk) if (rec) begin
        $fwrite(tfd, "%03x %03x %03x\n", sym_b, sym_g, sym_r);
        nsym++;
    end

    logic [7:0] scene [MAXB];
    string scene_path, out_path;
    int len, fd, sent, received, idle;
    int unsigned seed;

    // simple LCG so xsim and Verilator give the same pattern
    function automatic bit coin(input int pct);
        seed = seed * 1664525 + 1013904223;
        return (seed[31:24] % 100) < pct;
    endfunction

    initial begin
        if (!$value$plusargs("SCENE=%s", scene_path)) scene_path = "scenes/cube.hex";
        if (!$value$plusargs("OUT=%s",   out_path))   out_path   = "results/cube_sim.hex";
        // file layout: 4 length bytes (little-endian), then the scene bytes
        $readmemh(scene_path, scene);
        len = {scene[3], scene[2], scene[1], scene[0]};
        $display("tb: %s, %0d bytes", scene_path, len);
        fd = $fopen(out_path, "w");
        if (fd == 0) begin $display("tb: cannot open %s", out_path); $finish; end

        seed = 32'd12345;  sent = 0;  received = 0;  idle = 0;
        in_valid = 0;  in_data = 0;  out_ready = 0;
        repeat (5) @(posedge clk);
        rst_n = 1;

        // main loop: one iteration per clock
        while (1) begin
            @(posedge clk);
            // transfers that happened on this edge
            if (in_valid && in_ready) sent++;
            if (out_valid && out_ready) begin
                $fwrite(fd, "%02x\n", out_data);
                received++;
            end

            // drive next cycle's inputs (after the edge)
            #1;
            in_valid = (sent < len) && coin(80);
            in_data  = (sent < len) ? scene[sent + 4] : 8'h00;
            out_ready = coin(70);

            if (sent >= len && !busy && !out_valid) idle++; else idle = 0;
            if (idle > 200) break;
        end

        $fclose(fd);
        $display("tb: sent %0d bytes, received %0d bytes -> %s", sent, received, out_path);
        // skip one frame (the READ may have disturbed it), then record two
        if (!$value$plusargs("TMDS=%s", tmds_path)) tmds_path = "results/tmds.txt";
        tfd = $fopen(tmds_path, "w");
        repeat (800 * 525 * 4) @(posedge clk);
        rec = 1;
        repeat (2 * 800 * 525 * 4) @(posedge clk);
        rec = 0;
        @(posedge clk);
        $fclose(tfd);
        $display("tb: recorded %0d TMDS symbols -> %s", nsym, tmds_path);
        if (overflow) $display("tb: WARNING triangle overflow");
        $finish;
    end

    // safety timeout (200 ms of simulated time)
    initial begin
        #200_000_000;
        $display("tb: TIMEOUT");
        $finish;
    end
endmodule
