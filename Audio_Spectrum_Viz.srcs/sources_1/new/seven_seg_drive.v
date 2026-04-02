`timescale 1ns / 1ps

module seven_seg_drive(
    input wire clk,           // 100MHz
    input wire [31:0] number, // The 8-digit number to show
    output reg [7:0] seg,     // Segments A-G + DP
    output reg [7:0] an       // Anodes (which digit is on)
);
    reg [19:0] refresh_counter; 
    wire [2:0] active_digit = refresh_counter[19:17];
    reg [3:0] hex_digit;

    always @(posedge clk) refresh_counter <= refresh_counter + 1;

    always @(*) begin
        case(active_digit)
            3'd0: begin an = 8'b11111110; hex_digit = number[3:0];   end
            3'd1: begin an = 8'b11111101; hex_digit = number[7:4];   end
            3'd2: begin an = 8'b11111011; hex_digit = number[11:8];  end
            3'd3: begin an = 8'b11110111; hex_digit = number[15:12]; end
            3'd4: begin an = 8'b11101111; hex_digit = number[19:16]; end
            3'd5: begin an = 8'b11011111; hex_digit = number[23:20]; end
            3'd6: begin an = 8'b10111111; hex_digit = number[27:24]; end
            3'd7: begin an = 8'b01111111; hex_digit = number[31:28]; end
            default: begin an = 8'b11111111; hex_digit = 4'h0; end
        endcase
    end

    always @(*) begin
        case(hex_digit)
            4'h0: seg = 8'b11000000; 4'h1: seg = 8'b11111001;
            4'h2: seg = 8'b10100100; 4'h3: seg = 8'b10110000;
            4'h4: seg = 8'b10011001; 4'h5: seg = 8'b10010010;
            4'h6: seg = 8'b10000010; 4'h7: seg = 8'b11111000;
            4'h8: seg = 8'b10000000; 4'h9: seg = 8'b10010000;
            default: seg = 8'b11111111;
        endcase
    end
endmodule