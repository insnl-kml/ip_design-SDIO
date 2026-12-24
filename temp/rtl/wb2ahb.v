// -----------------------------------------------------------------------------
// wb2ahb.v
// Bridge Wishbone classic slave -> AHB-Lite master (kompatibel AHB5).
// Dipakai untuk menyambungkan port DMA wb_dma LiteSDCard ke AHB5 slave
// expansion SSE-200.
//
// Batasan (sesuai perilaku DMA LiteSDCard):
//   - Hanya transfer tunggal 32 bit (HSIZE = word, HBURST = SINGLE).
//   - Wishbone sel selalu 4'hF. Kalau sel bukan 4'hF, transaksi tetap
//     dikerjakan sebagai 32 bit (DMA LiteSDCard tidak pernah melakukannya).
//   - Tidak ada burst dan tidak ada pipelining: satu transaksi selesai dulu
//     sebelum transaksi berikutnya dimulai.
//
// Urutan satu transaksi:
//   IDLE  : tunggu wb_cyc & wb_stb, simpan alamat/data/arah
//   ADDR  : fase alamat AHB (HTRANS = NONSEQ), tunggu HREADY
//   DATA  : fase data AHB (HTRANS = IDLE), tunggu HREADY
//   RESP  : wb_ack (atau wb_err kalau HRESP = 1) selama 1 clock
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module wb2ahb #(
    parameter [3:0] HPROT_VAL   = 4'b0011,  // data, privileged, non-bufferable, non-cacheable
    parameter       HNONSEC_VAL = 1'b0      // AHB5: TrustZone dimatikan. Konfirmasi ke mentor
)(
    input  wire        hclk,
    input  wire        hresetn,           // reset aktif rendah

    // ---- Wishbone slave (dari wb_dma LiteSDCard) ----
    input  wire [29:0] wb_adr,            // alamat KATA
    input  wire [31:0] wb_dat_w,
    input  wire [3:0]  wb_sel,
    input  wire        wb_cyc,
    input  wire        wb_stb,
    input  wire        wb_we,
    input  wire [2:0]  wb_cti,
    input  wire [1:0]  wb_bte,
    output reg  [31:0] wb_dat_r,
    output reg         wb_ack,
    output reg         wb_err,

    // ---- AHB-Lite master ----
    output reg  [31:0] haddr,
    output reg  [1:0]  htrans,
    output reg         hwrite,
    output wire [2:0]  hsize,
    output wire [2:0]  hburst,
    output wire [3:0]  hprot,
    output wire        hmastlock,
    output wire        hnonsec,
    output reg  [31:0] hwdata,
    input  wire [31:0] hrdata,
    input  wire        hready,
    input  wire        hresp
);

    localparam [1:0] HTRANS_IDLE   = 2'b00;
    localparam [1:0] HTRANS_NONSEQ = 2'b10;

    localparam [1:0] S_IDLE = 2'd0;
    localparam [1:0] S_ADDR = 2'd1;
    localparam [1:0] S_DATA = 2'd2;
    localparam [1:0] S_RESP = 2'd3;

    reg [1:0]  state;
    reg [31:0] wdata_q;

    assign hsize     = 3'b010;            // 32 bit
    assign hburst    = 3'b000;            // SINGLE
    assign hprot     = HPROT_VAL;
    assign hmastlock = 1'b0;
    assign hnonsec   = HNONSEC_VAL;

    always @(posedge hclk) begin
        if (!hresetn) begin
            state    <= S_IDLE;
            haddr    <= 32'd0;
            htrans   <= HTRANS_IDLE;
            hwrite   <= 1'b0;
            hwdata   <= 32'd0;
            wdata_q  <= 32'd0;
            wb_dat_r <= 32'd0;
            wb_ack   <= 1'b0;
            wb_err   <= 1'b0;
        end else begin
            wb_ack <= 1'b0;
            wb_err <= 1'b0;

            case (state)
                S_IDLE: begin
                    htrans <= HTRANS_IDLE;
                    if (wb_cyc && wb_stb) begin
                        haddr   <= {wb_adr, 2'b00};
                        hwrite  <= wb_we;
                        wdata_q <= wb_dat_w;
                        htrans  <= HTRANS_NONSEQ;
                        state   <= S_ADDR;
                    end
                end

                S_ADDR: begin
                    // Fase alamat selesai saat HREADY = 1
                    if (hready) begin
                        htrans <= HTRANS_IDLE;
                        hwdata <= wdata_q;   // data tulis di fase data
                        state  <= S_DATA;
                    end
                end

                S_DATA: begin
                    // Fase data selesai saat HREADY = 1
                    if (hready) begin
                        wb_dat_r <= hrdata;
                        if (hresp) wb_err <= 1'b1;
                        else       wb_ack <= 1'b1;
                        state <= S_RESP;
                    end
                end

                S_RESP: begin
                    // wb_ack/wb_err menyala di clock ini. Master Wishbone
                    // menurunkan stb atau memberi permintaan baru setelahnya.
                    state <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
