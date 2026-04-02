`timescale 1ns / 1ps
// ============================================================
//  spectrum_processor_fixed.v  (32-band version)
//  - Hann window applied to eliminate spectral leakage
//  - 32 frequency bands covering 125 Hz to 4000 Hz
//  - read_band_idx is now 5-bit (0..31)
// ============================================================

module spectrum_processor (
    input wire clk_100mhz,
    input wire reset_n,
    input wire [7:0] mic_sample,
    input wire sample_valid,
    input wire clk_vga,
    input wire [4:0] read_band_idx,   // 5-bit: supports 32 bands
    output wire [7:0] band_height
);

    // =========================================================
    // 1. COLLECT 64-SAMPLE FRAME INTO A BUFFER
    // =========================================================
    reg [7:0] frame_buf [0:63];
    reg [5:0] frame_wr_ptr = 0;
    reg       frame_full   = 0;

    always @(posedge clk_100mhz) begin
        if (!reset_n) begin
            frame_wr_ptr <= 0;
            frame_full   <= 0;
        end else if (sample_valid) begin
            frame_buf[frame_wr_ptr] <= mic_sample;
            if (frame_wr_ptr == 63) begin
                frame_wr_ptr <= 0;
                frame_full   <= 1;
            end else begin
                frame_wr_ptr <= frame_wr_ptr + 1;
            end
        end
    end

    // =========================================================
    // 2. HANN WINDOW LUT  (Q8 fixed-point, 0..255)
    //    w[n] = round(127.5 * (1 - cos(2*pi*n/63))), N=64
    // =========================================================
    reg [7:0] hann_lut [0:63];
    initial begin
        hann_lut[ 0]=8'd0;   hann_lut[ 1]=8'd1;   hann_lut[ 2]=8'd3;
        hann_lut[ 3]=8'd8;   hann_lut[ 4]=8'd13;  hann_lut[ 5]=8'd20;
        hann_lut[ 6]=8'd29;  hann_lut[ 7]=8'd39;  hann_lut[ 8]=8'd50;
        hann_lut[ 9]=8'd63;  hann_lut[10]=8'd76;  hann_lut[11]=8'd91;
        hann_lut[12]=8'd106; hann_lut[13]=8'd121; hann_lut[14]=8'd137;
        hann_lut[15]=8'd152; hann_lut[16]=8'd167; hann_lut[17]=8'd181;
        hann_lut[18]=8'd195; hann_lut[19]=8'd207; hann_lut[20]=8'd219;
        hann_lut[21]=8'd229; hann_lut[22]=8'd237; hann_lut[23]=8'd244;
        hann_lut[24]=8'd249; hann_lut[25]=8'd253; hann_lut[26]=8'd255;
        hann_lut[27]=8'd255; hann_lut[28]=8'd253; hann_lut[29]=8'd249;
        hann_lut[30]=8'd244; hann_lut[31]=8'd237; hann_lut[32]=8'd229;
        hann_lut[33]=8'd219; hann_lut[34]=8'd207; hann_lut[35]=8'd195;
        hann_lut[36]=8'd181; hann_lut[37]=8'd167; hann_lut[38]=8'd152;
        hann_lut[39]=8'd137; hann_lut[40]=8'd121; hann_lut[41]=8'd106;
        hann_lut[42]=8'd91;  hann_lut[43]=8'd76;  hann_lut[44]=8'd63;
        hann_lut[45]=8'd50;  hann_lut[46]=8'd39;  hann_lut[47]=8'd29;
        hann_lut[48]=8'd20;  hann_lut[49]=8'd13;  hann_lut[50]=8'd8;
        hann_lut[51]=8'd3;   hann_lut[52]=8'd1;   hann_lut[53]=8'd0;
        hann_lut[54]=8'd0;   hann_lut[55]=8'd0;   hann_lut[56]=8'd0;
        hann_lut[57]=8'd0;   hann_lut[58]=8'd0;   hann_lut[59]=8'd0;
        hann_lut[60]=8'd0;   hann_lut[61]=8'd0;   hann_lut[62]=8'd0;
        hann_lut[63]=8'd0;
    end

    // =========================================================
    // 3. STREAM WINDOWED FRAME TO FFT
    // =========================================================
    reg [5:0]  feed_ptr       = 0;
    reg        feeding         = 0;
    reg        fft_tvalid      = 0;
    reg        fft_tlast       = 0;
    reg [15:0] windowed_sample = 0;

    // centered  : 9-bit signed  (-125 to +125)
    // hann coef : 8-bit unsigned (0..255)
    // product   : 9 + 8 = 17 bits minimum, declare 24-bit to allow [23:8] Q8 slice
    wire signed [8:0]  centered     = $signed({1'b0, frame_buf[feed_ptr]}) - 9'sd125;
    wire signed [23:0] mult_result  = $signed({{15{centered[8]}}, centered}) * $signed({1'b0, hann_lut[feed_ptr]});
    wire signed [15:0] windowed     = mult_result[23:8];  // Q8 right-shift (divide by 256)

    always @(posedge clk_100mhz) begin
        if (!reset_n) begin
            feed_ptr   <= 0;
            feeding    <= 0;
            fft_tvalid <= 0;
            fft_tlast  <= 0;
        end else begin
            fft_tvalid <= 0;
            fft_tlast  <= 0;

            if (frame_full && !feeding && frame_wr_ptr == 0) begin
                feeding  <= 1;
                feed_ptr <= 0;
            end

            if (feeding) begin
                fft_tvalid      <= 1;
                windowed_sample <= windowed;
                if (feed_ptr == 63) begin
                    fft_tlast <= 1;
                    feeding   <= 0;
                    feed_ptr  <= 0;
                end else begin
                    feed_ptr <= feed_ptr + 1;
                end
            end
        end
    end

    wire [31:0] fft_s_data = {16'b0, windowed_sample};
    wire [7:0]  fft_config = 8'b00000001;
    wire [31:0] fft_m_data;
    wire        fft_m_valid;
    wire        fft_m_last;

    // =========================================================
    // 4. FFT IP INSTANCE
    // =========================================================
    xfft_0 fft_inst (
        .aclk                 (clk_100mhz),
        .aclken               (1'b1),
        .s_axis_config_tdata  (fft_config),
        .s_axis_config_tvalid (1'b1),
        .s_axis_data_tdata    (fft_s_data),
        .s_axis_data_tvalid   (fft_tvalid),
        .s_axis_data_tlast    (fft_tlast),
        .m_axis_data_tdata    (fft_m_data),
        .m_axis_data_tvalid   (fft_m_valid),
        .m_axis_data_tready   (1'b1),
        .m_axis_data_tlast    (fft_m_last)
    );

    // =========================================================
    // 5. BIN COUNTER
    // =========================================================
    reg [5:0] bin_index = 0;
    always @(posedge clk_100mhz) begin
        if (!reset_n) bin_index <= 0;
        else if (fft_m_valid) begin
            if (fft_m_last) bin_index <= 0;
            else            bin_index <= bin_index + 1;
        end
    end

    // =========================================================
    // 6. MAGNITUDE CALCULATION
    // =========================================================
    wire signed [15:0] real_part = fft_m_data[15:0];
    wire signed [15:0] imag_part = fft_m_data[31:16];
    wire        [15:0] abs_real  = real_part[15] ? -real_part : real_part;
    wire        [15:0] abs_imag  = imag_part[15] ? -imag_part : imag_part;
    wire        [15:0] magnitude = abs_real + abs_imag;

    // Compensate for Hann window amplitude loss (~0.5x)
    wire [15:0] magnitude_compensated = (magnitude << 1);
    wire [7:0]  final_magnitude = (magnitude_compensated > 16'd255) ? 8'd255 : magnitude_compensated[7:0];

    // =========================================================
    // 7. DUAL-PORT BRAM  - 32 bands
    //    Bins 1..32  →  bands 0..31  (DC bin 0 skipped)
    //    Covers: 125 Hz to 4000 Hz (full Nyquist range)
    // =========================================================
    reg [7:0] dual_port_ram [0:31];
    always @(posedge clk_100mhz) begin
        if (fft_m_valid && (bin_index >= 1) && (bin_index <= 32))
            dual_port_ram[bin_index[4:0] - 1] <= final_magnitude;
    end

    reg [7:0] read_data_reg;
    always @(posedge clk_vga) read_data_reg <= dual_port_ram[read_band_idx];
    assign band_height = read_data_reg;

endmodule