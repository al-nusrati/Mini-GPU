// ============================================================================
//  File    : zynq/gpu_axil.v   (plain Verilog on purpose: Vivado's block design
//            "Add Module" needs a Verilog/VHDL top; the SV files sit under it)
//  Purpose : AXI4-Lite slave that lets the ARM talk to the SAME gpu_core.sv
//            using the SAME byte protocol as the Basys3 UART.
//
//  Registers (32-bit, offsets from the base address Vivado assigns)
//    0x00 W  TX      bits[7:0] = byte to send. Only write when STATUS.in_ready=1
//    0x04 R  STATUS  [0] in_ready [1] out_valid [2] busy [3] overflow
//                    [4] dropped (a TX write was lost) [27:16] triangle count
//    0x08 R  RX      [8] valid, [7:0] byte. Reading it with valid=1 consumes the byte
//    0x0C R  ID      0x47505503 ("GPU" v3: 320x240, 2048 triangles, HDMI)
//
//  HDMI (AX7Z020): pix_clk 25 MHz and ser_clk 125 MHz must come from the SAME
//  Clocking Wizard that makes s_axi_aclk (100 MHz). The picture is the GPU's
//  colour buffer, 640x480 @ 60 Hz (each pixel 2x2). Pins: constraints/ax7z020.xdc
// ============================================================================
module gpu_axil #(
    parameter W        = 320,
    parameter H        = 240,
    parameter MAX_TRIS = 2048
) (
    input  wire        s_axi_aclk,
    input  wire        s_axi_aresetn,
    input  wire [4:0]  s_axi_awaddr,
    input  wire        s_axi_awvalid,
    output reg         s_axi_awready,
    input  wire [31:0] s_axi_wdata,
    input  wire [3:0]  s_axi_wstrb,
    input  wire        s_axi_wvalid,
    output reg         s_axi_wready,
    output reg  [1:0]  s_axi_bresp,
    output reg         s_axi_bvalid,
    input  wire        s_axi_bready,
    input  wire [4:0]  s_axi_araddr,
    input  wire        s_axi_arvalid,
    output reg         s_axi_arready,
    output reg  [31:0] s_axi_rdata,
    output reg  [1:0]  s_axi_rresp,
    output reg         s_axi_rvalid,
    input  wire        s_axi_rready,
    // HDMI (the attributes tell the block design these clock frequencies)
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 pix_clk CLK" *)
    (* X_INTERFACE_PARAMETER = "FREQ_HZ 25000000" *)
    input  wire        pix_clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 ser_clk CLK" *)
    (* X_INTERFACE_PARAMETER = "FREQ_HZ 125000000" *)
    input  wire        ser_clk,
    output wire        hdmi_clk_p,
    output wire        hdmi_clk_n,
    output wire [2:0]  hdmi_d_p,
    output wire [2:0]  hdmi_d_n
);
    wire clk   = s_axi_aclk;
    wire rst_n = s_axi_aresetn;

    // ---------------- gpu core ----------------------------------------------
    reg         in_valid;
    reg  [7:0]  in_data;
    wire        in_ready;
    wire        out_valid;
    wire [7:0]  out_data;
    reg         out_ready;
    wire        busy, overflow;
    wire [11:0] tri_count;
    reg         dropped;

    wire [$clog2(W)-1:0] disp_x;
    wire [$clog2(H)-1:0] disp_y;
    wire [15:0]          disp_data;
    wire [9:0]           sym_b, sym_g, sym_r;

    gpu_core #(.W(W), .H(H), .MAX_TRIS(MAX_TRIS)) u_gpu (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .in_data(in_data), .in_ready(in_ready),
        .out_valid(out_valid), .out_data(out_data), .out_ready(out_ready),
        .busy(busy), .overflow(overflow), .tri_count(tri_count),
        .disp_x(disp_x), .disp_y(disp_y), .disp_data(disp_data));

    // ---------------- HDMI ----------------------------------------------------
    hdmi_out #(.W(W), .H(H)) u_hdmi (
        .clk(clk), .rst_n(rst_n),
        .fb_x(disp_x), .fb_y(disp_y), .fb_data(disp_data),
        .pix_clk(pix_clk), .sym_b(sym_b), .sym_g(sym_g), .sym_r(sym_r));
    tmds_phy u_phy (
        .pix_clk(pix_clk), .ser_clk(ser_clk), .rst_n(rst_n),
        .sym_b(sym_b), .sym_g(sym_g), .sym_r(sym_r),
        .hdmi_clk_p(hdmi_clk_p), .hdmi_clk_n(hdmi_clk_n),
        .hdmi_d_p(hdmi_d_p), .hdmi_d_n(hdmi_d_n));

    // ---------------- write channel ------------------------------------------
    // accept address and data together, one write at a time
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s_axi_awready <= 1'b0;  s_axi_wready <= 1'b0;
            s_axi_bvalid  <= 1'b0;  s_axi_bresp  <= 2'b00;
            in_valid <= 1'b0;  in_data <= 8'h00;  dropped <= 1'b0;
        end else begin
            in_valid      <= 1'b0;
            s_axi_awready <= 1'b0;
            s_axi_wready  <= 1'b0;

            if (s_axi_awvalid && s_axi_wvalid && !s_axi_awready && !s_axi_bvalid) begin
                s_axi_awready <= 1'b1;
                s_axi_wready  <= 1'b1;
                if (s_axi_awaddr[4:2] == 3'd0 && s_axi_wstrb[0]) begin
                    if (in_ready) begin
                        in_valid <= 1'b1;
                        in_data  <= s_axi_wdata[7:0];
                    end else begin
                        dropped  <= 1'b1;
                    end
                end
                s_axi_bvalid <= 1'b1;
                s_axi_bresp  <= 2'b00;
            end else if (s_axi_bvalid && s_axi_bready) begin
                s_axi_bvalid <= 1'b0;
            end
        end
    end

    // ---------------- read channel -------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s_axi_arready <= 1'b0;  s_axi_rvalid <= 1'b0;  s_axi_rdata <= 32'd0;
            s_axi_rresp   <= 2'b00; out_ready    <= 1'b0;
        end else begin
            s_axi_arready <= 1'b0;
            out_ready     <= 1'b0;

            if (s_axi_arvalid && !s_axi_arready && !s_axi_rvalid) begin
                s_axi_arready <= 1'b1;
                s_axi_rvalid  <= 1'b1;
                s_axi_rresp   <= 2'b00;
                case (s_axi_araddr[4:2])
                    3'd1: s_axi_rdata <= {4'd0, tri_count, 11'd0, dropped, overflow, busy, out_valid, in_ready};
                    3'd2: begin
                        s_axi_rdata <= {23'd0, out_valid, out_data};
                        out_ready   <= out_valid;          // pop the byte we just returned
                    end
                    3'd3: s_axi_rdata <= 32'h47505503;
                    default: s_axi_rdata <= 32'd0;
                endcase
            end else if (s_axi_rvalid && s_axi_rready) begin
                s_axi_rvalid <= 1'b0;
            end
        end
    end
endmodule
