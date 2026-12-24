// -----------------------------------------------------------------------------
// sdio_card_irq.v
// Deteksi interrupt kartu SDIO lewat DAT1 + register kecil di ruang APB.
//
// Aturan (SDIO Simplified Spec, bab interrupt):
//   - Interrupt aktif rendah di DAT1, tipe level: kartu menahan DAT1 = 0
//     sampai sumber interrupt dibersihkan oleh driver (lewat CMD52).
//   - Bus 1-bit : DAT1 tidak dipakai data, interrupt sah kapan saja.
//   - Bus 4-bit : DAT1 dipakai data, interrupt hanya sah saat tidak ada
//                 transfer. Versi sederhana ini: DAT1 diabaikan selama core
//                 sibuk (sdio_busy) + HOLDOFF clock sesudahnya. Selama
//                 diabaikan, nilai terakhir DITAHAN (sample-and-hold), jadi
//                 irq tidak berkedip saat driver mengirim CMD52.
//
// Register (offset byte dari alamat dasar IP):
//   0xF00 IRQ_CTRL   [0] enable interrupt kartu ke irq_sdio            (R/W)
//   0xF04 IRQ_STATUS [0] card_int (interrupt kartu terdeteksi, level)  (R)
//                    [1] level DAT1 saat ini (setelah sinkronisasi)
//                    [2] core sibuk   [3] bus 4-bit   [4] sedang ditahan
//   0xF08 IP_ID      versi IP, 0x5D10_0100                             (R)
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module sdio_card_irq #(
    parameter integer HOLDOFF = 16       // clock sistem DAT1 tetap diabaikan setelah busy
)(
    input  wire        clk,
    input  wire        resetn,

    // dari core
    input  wire        dat1_i,           // sudah 1x register di clk
    input  wire        busy,
    input  wire        wide,

    // APB slave lokal (sudah didekode oleh top: hanya aktif untuk 0xF00-0xFFF)
    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [7:0]  paddr,            // offset di dalam blok 0xF00
    input  wire [31:0] pwdata,
    output reg  [31:0] prdata,
    output wire        pready,
    output wire        pslverr,

    output wire        irq_sdio
);
    localparam [31:0] IP_ID = 32'h5D10_0100;

    // sinkronisasi tambahan (DAT1 datang dari pin asinkron)
    reg dat1_s = 1'b1;
    always @(posedge clk) dat1_s <= dat1_i;

    // jendela "DAT1 boleh dibaca"
    reg [7:0] hold_cnt = 8'd0;
    always @(posedge clk) begin
        if (!resetn)               hold_cnt <= 8'd0;
        else if (busy)             hold_cnt <= HOLDOFF[7:0];
        else if (hold_cnt != 8'd0) hold_cnt <= hold_cnt - 8'd1;
    end
    wire masked = wide && (busy || hold_cnt != 8'd0);

    // card_int: ikut DAT1 saat tidak ditahan, tahan nilai saat ditahan
    reg card_int = 1'b0;
    always @(posedge clk) begin
        if (!resetn)      card_int <= 1'b0;
        else if (!masked) card_int <= ~dat1_s;
    end

    // register
    reg irq_en = 1'b0;
    wire wr = psel & penable & pwrite;
    always @(posedge clk) begin
        if (!resetn) irq_en <= 1'b0;
        else if (wr && paddr == 8'h00) irq_en <= pwdata[0];
    end

    always @(*) begin
        case (paddr)
            8'h00:   prdata = {31'd0, irq_en};
            8'h04:   prdata = {27'd0, masked, wide, busy, dat1_s, card_int};
            8'h08:   prdata = IP_ID;
            default: prdata = 32'd0;
        endcase
    end
    assign pready  = 1'b1;     // tanpa wait state
    assign pslverr = 1'b0;

    assign irq_sdio = irq_en & card_int;
endmodule
