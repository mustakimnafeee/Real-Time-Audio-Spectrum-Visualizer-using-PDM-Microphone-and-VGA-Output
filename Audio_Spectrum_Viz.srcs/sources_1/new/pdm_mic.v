`timescale 1ns / 1ps

module pdm_mic (
    input wire clk_mic,       // 2 MHz clock from your top module
    input wire reset_n,       // Active low reset
    input wire mic_data,      // 1-bit stream from the physical mic
    output reg [7:0] sample,  // 8-bit audio value (0 to 250)
    output reg sample_valid   // Pulses High for 1 clock tick at 8 kHz
);

    reg [7:0] cycle_count;
    reg [7:0] density_count;

    always @(posedge clk_mic or negedge reset_n) begin
        if (!reset_n) begin
            cycle_count <= 0;
            density_count <= 0;
            sample <= 0;
            sample_valid <= 0;
        end else begin
            // Default state
            sample_valid <= 0;
            cycle_count <= cycle_count + 1;

            // If the microphone data is 1, increment our density tracker
            if (mic_data) begin
                density_count <= density_count + 1;
            end

            // When we hit 250 cycles, we output the result and reset
            // 2 MHz / 250 = 8 kHz sample rate
            if (cycle_count == 249) begin
                sample <= density_count; // Output the counted 1s
                sample_valid <= 1'b1;    // Tell the system the sample is ready
                cycle_count <= 0;        // Reset window
                density_count <= 0;      // Reset counter
            end
        end
    end

endmodule