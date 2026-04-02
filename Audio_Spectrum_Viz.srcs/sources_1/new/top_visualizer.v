`timescale 1ns / 1ps
// ============================================================
//  top_visualizer_fixed.v  -  1366x768 @ 60 Hz version
//
//  MMCM generates ~85.86 MHz pixel clock from 100 MHz input.
//    VCO = 100 * 10.0 = 1000 MHz  (within 600-1200 MHz range)
//    CLKOUT0 = 1000 / 11.625 ≈ 86.02 MHz  (close enough)
//
//  Resolution: 1366 x 768
//  Bars: 1366 / 32 = ~42px per band (42*32=1344, last band gets 22px)
//        For simplicity we use 40px per band (32*40=1280) with
//        margins on each side - clean and simple.
//        Or use 43px: 43*31 + 43 = 1376 > 1366, so use 42px:
//        32 * 42 = 1344, leaving 22px unused on right edge.
//        We use 42px per band.
// ============================================================

module top_visualizer(
    input  wire        clk_100mhz,
    input  wire        reset_n_pad,
    output wire        mic_clk,
    input  wire        mic_data,
    output wire [3:0]  vgaRed,
    output wire [3:0]  vgaGreen,
    output wire [3:0]  vgaBlue,
    output wire        hsync,
    output wire        vsync,
    output wire [7:0]  seg,
    output wire [7:0]  an
);

    // =========================================================
    // 1. CLOCKS - MMCM for pixel clock + mic clock
    //
    //  MMCM settings for ~85.86 MHz pixel clock:
    //    CLKFBOUT_MULT_F = 10.0   → VCO = 100*10 = 1000 MHz
    //    CLKOUT0_DIVIDE_F = 11.625 → 1000/11.625 ≈ 86.02 MHz
    //
    //  Mic clock: use simple counter divider as before (2 MHz)
    // =========================================================
    wire clk_pix;          // ~86 MHz pixel clock
    wire clk_pix_buf;
    wire mmcm_feedback;
    wire mmcm_locked;

    MMCME2_BASE #(
        .CLKIN1_PERIOD    (10.0),      // 100 MHz input = 10 ns period
        .CLKFBOUT_MULT_F  (10.0),      // VCO = 1000 MHz
        .CLKOUT0_DIVIDE_F (11.625),    // ~86.02 MHz pixel clock
        .CLKOUT1_DIVIDE   (1),         // unused
        .DIVCLK_DIVIDE    (1),
        .BANDWIDTH        ("OPTIMIZED"),
        .CLKOUT0_DUTY_CYCLE(0.5),
        .CLKOUT0_PHASE    (0.0),
        .STARTUP_WAIT     ("FALSE")
    ) mmcm_inst (
        .CLKIN1   (clk_100mhz),
        .CLKFBIN  (mmcm_feedback),
        .CLKFBOUT (mmcm_feedback),
        .CLKOUT0  (clk_pix_buf),
        .LOCKED   (mmcm_locked),
        .PWRDWN   (1'b0),
        .RST      (~reset_n_pad)
    );
    BUFG pix_bufg (.I(clk_pix_buf), .O(clk_pix));

    // Mic clock: 100 MHz / 50 = 2 MHz
    reg [5:0] counter_2m = 0;
    reg       clk_mic_internal = 0;
    always @(posedge clk_100mhz) begin
        if (counter_2m == 24) begin
            counter_2m       <= 0;
            clk_mic_internal <= ~clk_mic_internal;
        end else begin
            counter_2m <= counter_2m + 1;
        end
    end
    assign mic_clk = clk_mic_internal;

    // =========================================================
    // 2. PDM MICROPHONE + EDGE DETECTOR
    // =========================================================
    wire [7:0] audio_sample;
    wire       sample_ready;
    pdm_mic mic_inst (
        .clk_mic     (clk_mic_internal),
        .reset_n     (reset_n_pad),
        .mic_data    (mic_data),
        .sample      (audio_sample),
        .sample_valid(sample_ready)
    );

    reg sample_ready_last = 0;
    always @(posedge clk_100mhz) sample_ready_last <= sample_ready;
    wire sample_valid_100mhz = (sample_ready == 1'b1) && (sample_ready_last == 1'b0);

    // =========================================================
    // 3. SPECTRUM PROCESSOR  (32 bands, 5-bit index)
    //    clk_vga port now receives clk_pix (~86 MHz)
    // =========================================================
    wire [4:0] current_band_idx;
    wire [7:0] current_band_height;
    spectrum_processor dsp_inst (
        .clk_100mhz  (clk_100mhz),
        .reset_n      (reset_n_pad),
        .mic_sample   (audio_sample),
        .sample_valid (sample_valid_100mhz),
        .clk_vga      (clk_pix),           // pixel clock drives BRAM read port
        .read_band_idx(current_band_idx),
        .band_height  (current_band_height)
    );

    // =========================================================
    // 4. VGA DRIVER  (1366x768 @ 60 Hz)
    // =========================================================
    wire [10:0] x;      // 11-bit for 1366
    wire [9:0]  y;
    wire        video_on;
    vga_driver vga_inst (
        .clk_pix (clk_pix),
        .reset_n  (reset_n_pad),
        .hsync    (hsync),
        .vsync    (vsync),
        .x_pos    (x),
        .y_pos    (y),
        .video_on (video_on)
    );

    // =========================================================
    // 5. BAND INDEX + BAR GEOMETRY
    //
    //  1366 px / 32 bands = 42.6 px → use 42 px per band
    //  32 * 42 = 1344 px used, 22 px right margin (blank)
    //
    //  Bar height: band_height (0..255) scaled to screen height 768
    //    display_height = band_height * 3  (max = 765, fits in 768)
    //
    //  Clamp band_idx during blanking (x can reach 1693)
    // =========================================================
    wire [4:0] band_idx_safe = (x < 11'd1344) ? (x / 11'd42) : 5'd31;
    assign current_band_idx  = band_idx_safe;

    wire [10:0] display_height_raw = ({3'b000, current_band_height} * 3);
    wire [10:0] display_height     = (display_height_raw > 11'd768) ? 11'd768 : display_height_raw;
    wire [10:0] bar_top            = 11'd768 - display_height;

    // 2px gap on each side of 42px bar
    wire inside_bar_width  = ((x % 11'd42) > 11'd1) && ((x % 11'd42) < 11'd40);
    wire inside_bar_height = ({1'b0, y} >= bar_top);
    wire draw_pixel        = video_on && inside_bar_width && inside_bar_height
                             && (x < 11'd1344);   // don't draw in right margin

    // Color gradient: red (top) → yellow (mid) → green (bottom)
    wire [11:0] bar_color = (y < 10'd250) ? 12'hF00 :
                            (y < 10'd500) ? 12'hFF0 : 12'h0F0;

    assign vgaRed   = draw_pixel ? bar_color[11:8] : 4'h0;
    assign vgaGreen = draw_pixel ? bar_color[7:4]  : 4'h0;
    assign vgaBlue  = draw_pixel ? bar_color[3:0]  : 4'h0;

    // =========================================================
    // 6. PEAK FREQUENCY TRACKER
    // =========================================================
    reg [4:0] loudest_band_reg = 0;
    reg [7:0] peak_height      = 0;
    reg [4:0] display_band     = 0;

    always @(posedge clk_100mhz) begin
        if (x == 0 && y == 0) begin
            if (peak_height > 15) display_band <= loudest_band_reg;
            peak_height <= 0;
        end else if (current_band_idx > 0 && current_band_height > peak_height) begin
            peak_height      <= current_band_height;
            loudest_band_reg <= current_band_idx;
        end
    end

    // =========================================================
    // 7. FREQUENCY TABLE - BCD ENCODED
    //    125 Hz per bin, 32 bands → 125 Hz to 4000 Hz
    // =========================================================
    reg [31:0] freq_val;
    always @(*) begin
        case (display_band)
            5'd0:  freq_val = 32'h00000125;
            5'd1:  freq_val = 32'h00000250;
            5'd2:  freq_val = 32'h00000375;
            5'd3:  freq_val = 32'h00000500;
            5'd4:  freq_val = 32'h00000625;
            5'd5:  freq_val = 32'h00000750;
            5'd6:  freq_val = 32'h00000875;
            5'd7:  freq_val = 32'h00001000;
            5'd8:  freq_val = 32'h00001125;
            5'd9:  freq_val = 32'h00001250;
            5'd10: freq_val = 32'h00001375;
            5'd11: freq_val = 32'h00001500;
            5'd12: freq_val = 32'h00001625;
            5'd13: freq_val = 32'h00001750;
            5'd14: freq_val = 32'h00001875;
            5'd15: freq_val = 32'h00002000;
            5'd16: freq_val = 32'h00002125;
            5'd17: freq_val = 32'h00002250;
            5'd18: freq_val = 32'h00002375;
            5'd19: freq_val = 32'h00002500;
            5'd20: freq_val = 32'h00002625;
            5'd21: freq_val = 32'h00002750;
            5'd22: freq_val = 32'h00002875;
            5'd23: freq_val = 32'h00003000;
            5'd24: freq_val = 32'h00003125;
            5'd25: freq_val = 32'h00003250;
            5'd26: freq_val = 32'h00003375;
            5'd27: freq_val = 32'h00003500;
            5'd28: freq_val = 32'h00003625;
            5'd29: freq_val = 32'h00003750;
            5'd30: freq_val = 32'h00003875;
            5'd31: freq_val = 32'h00004000;
            default: freq_val = 32'h00000000;
        endcase
    end

    seven_seg_drive seg_inst (
        .clk    (clk_100mhz),
        .number (freq_val),
        .seg    (seg),
        .an     (an)
    );

endmodule