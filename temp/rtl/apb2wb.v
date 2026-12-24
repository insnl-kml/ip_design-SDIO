// -----------------------------------------------------------------------------
// apb2wb.v
// Bridge APB slave (APB3/APB4) -> Wishbone classic master.
// Dipakai untuk menyambungkan bus APB SSE200 ke port register wb_ctrl
// milik LiteSDCard.
//
// Cara kerja:
//   - Transaksi Wishbone dimulai pada fase ACCESS APB (PSEL & PENABLE).
//   - Saat Wishbone menjawab (ack atau err), hasilnya disimpan di register,
//     lalu PREADY dinaikkan pada clock berikutnya.
//   - Jadi setiap transaksi APB punya minimal 1 wait state. Ini disengaja
//     supaya semua output APB berasal dari register (aman untuk timing dan
//     untuk simulator berbasis event seperti Vivado xsim).
//
// Alamat:
//   PADDR adalah alamat BYTE. Wishbone LiteX memakai alamat KATA (32 bit),
//   jadi wb_adr = PADDR >> 2.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module apb2wb #(
    parameter integer ADDR_W = 12          // lebar PADDR (12 bit = 4 KB)
)(
    input  wire              pclk,
    input  wire              presetn,      // reset aktif rendah

    // ---- APB slave ----
    input  wire              psel,
    input  wire              penable,
    input  wire              pwrite,
    input  wire [ADDR_W-1:0] paddr,
    input  wire [31:0]       pwdata,
    input  wire [3:0]        pstrb,        // APB4. Untuk APB3, sambungkan ke 4'hF
    output reg  [31:0]       prdata,
    output reg               pready,
    output reg               pslverr,

    // ---- Wishbone master (ke wb_ctrl LiteSDCard) ----
    output wire [29:0]       wb_adr,
    output wire [31:0]       wb_dat_w,
    output wire [3:0]        wb_sel,
    output wire              wb_cyc,
    output wire              wb_stb,
    output wire              wb_we,
    output wire [2:0]        wb_cti,
    output wire [1:0]        wb_bte,
    input  wire [31:0]       wb_dat_r,
    input  wire              wb_ack,
    input  wire              wb_err
);

    // Permintaan aktif selama fase ACCESS dan jawaban belum disimpan
    wire req = psel & penable & ~pready;

    assign wb_cyc   = req;
    assign wb_stb   = req;
    assign wb_we    = pwrite;
    assign wb_adr   = {{(32-ADDR_W){1'b0}}, paddr[ADDR_W-1:2]};
    assign wb_dat_w = pwdata;
    assign wb_sel   = pwrite ? pstrb : 4'hF;   // baca selalu 4 byte
    assign wb_cti   = 3'b000;                  // classic cycle
    assign wb_bte   = 2'b00;

    always @(posedge pclk) begin
        if (!presetn) begin
            pready  <= 1'b0;
            pslverr <= 1'b0;
            prdata  <= 32'd0;
        end else begin
            if (req && (wb_ack || wb_err)) begin
                pready  <= 1'b1;
                pslverr <= wb_err;
                prdata  <= wb_dat_r;
            end else begin
                pready  <= 1'b0;
                pslverr <= 1'b0;
            end
        end
    end

endmodule
