// -----------------------------------------------------------------------------
// sdio_sse200_top.v
// Top-level IP SDIO host untuk SSE-200.
//
//   APB slave  --apb2wb-->  wb_ctrl  [ litesdcard_core ]  wb_dma --wb2ahb--> AHB master
//                                         |       |
//                                        irq   pin SD (CLK, CMD, DAT[3:0])
//
// Asumsi:
//   - Satu domain clock: PCLK = HCLK = clock core (sambungkan ke clk).
//     Kalau PCLK dan HCLK di SSE-200 berbeda, perlu sinkronisasi (CDC).
//   - Reset aktif rendah (resetn), sinkron.
//   - Ruang register APB 4 KB (PADDR[11:0]):
//       0x000-0x894 : register LiteSDCard (lihat peta register)
//       0xF00-0xF08 : register interrupt kartu SDIO (sdio_card_irq)
//   - Pin dua arah memakai IOBUF Xilinx di dalam litesdcard_core.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module sdio_sse200_top #(
    parameter [3:0] AHB_HPROT   = 4'b0011,
    parameter       AHB_HNONSEC = 1'b0
)(
    input  wire        clk,
    input  wire        resetn,

    // ---- APB slave (register) ----
    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [11:0] paddr,
    input  wire [31:0] pwdata,
    input  wire [3:0]  pstrb,       // APB3: sambungkan ke 4'hF
    output wire [31:0] prdata,
    output wire        pready,
    output wire        pslverr,

    // ---- AHB-Lite / AHB5 master (DMA) ----
    output wire [31:0] haddr,
    output wire [1:0]  htrans,
    output wire        hwrite,
    output wire [2:0]  hsize,
    output wire [2:0]  hburst,
    output wire [3:0]  hprot,
    output wire        hmastlock,
    output wire        hnonsec,
    output wire [31:0] hwdata,
    input  wire [31:0] hrdata,
    input  wire        hready,
    input  wire        hresp,

    // ---- Interrupt ke CPU (aktif tinggi, level) ----
    output wire        irq,         // event core: cmd/data selesai, card detect
    output wire        irq_sdio,    // interrupt kartu SDIO (DAT1)

    // ---- Pin SD / SDIO ----
    input  wire        sd_cd,
    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,
    output wire        sd_cmd_dir,
    output wire        sd_dat0_dir,
    output wire        sd_dat13_dir
);

    // ---------------- APB -> Wishbone (register) ----------------
    wire [29:0] ctrl_adr;
    wire [31:0] ctrl_dat_w, ctrl_dat_r;
    wire [3:0]  ctrl_sel;
    wire [2:0]  ctrl_cti;
    wire [1:0]  ctrl_bte;
    wire        ctrl_cyc, ctrl_stb, ctrl_we, ctrl_ack, ctrl_err;

    // ---------------- Dekode APB ----------------
    wire        sel_irq = (paddr[11:8] == 4'hF);
    wire [31:0] core_prdata, irq_prdata;
    wire        core_pready, core_pslverr, irq_pready, irq_pslverr;
    assign prdata  = sel_irq ? irq_prdata  : core_prdata;
    assign pready  = sel_irq ? irq_pready  : core_pready;
    assign pslverr = sel_irq ? irq_pslverr : core_pslverr;

    apb2wb #(.ADDR_W(12)) u_apb2wb (
        .pclk     (clk),
        .presetn  (resetn),
        .psel     (psel & ~sel_irq),
        .penable  (penable),
        .pwrite   (pwrite),
        .paddr    (paddr),
        .pwdata   (pwdata),
        .pstrb    (pstrb),
        .prdata   (core_prdata),
        .pready   (core_pready),
        .pslverr  (core_pslverr),
        .wb_adr   (ctrl_adr),
        .wb_dat_w (ctrl_dat_w),
        .wb_sel   (ctrl_sel),
        .wb_cyc   (ctrl_cyc),
        .wb_stb   (ctrl_stb),
        .wb_we    (ctrl_we),
        .wb_cti   (ctrl_cti),
        .wb_bte   (ctrl_bte),
        .wb_dat_r (ctrl_dat_r),
        .wb_ack   (ctrl_ack),
        .wb_err   (ctrl_err)
    );

    // ---------------- Core LiteSDCard (tidak diubah) ----------------
    wire [29:0] dma_adr;
    wire [31:0] dma_dat_w, dma_dat_r;
    wire [3:0]  dma_sel;
    wire [2:0]  dma_cti;
    wire [1:0]  dma_bte;
    wire        dma_cyc, dma_stb, dma_we, dma_ack, dma_err;
    wire        dat1_i, core_busy, core_wide;

    litesdcard_core u_core (
        .clk              (clk),
        .rst              (~resetn),
        .irq              (irq),
        .sdio_dat1_i      (dat1_i),
        .sdio_busy        (core_busy),
        .sdio_wide        (core_wide),
        .sdcard_cd        (sd_cd),
        .sdcard_clk       (sd_clk),
        .sdcard_cmd       (sd_cmd),
        .sdcard_cmd_dir   (sd_cmd_dir),
        .sdcard_dat0_dir  (sd_dat0_dir),
        .sdcard_dat13_dir (sd_dat13_dir),
        .sdcard_data      (sd_dat),
        .wb_ctrl_ack      (ctrl_ack),
        .wb_ctrl_adr      (ctrl_adr),
        .wb_ctrl_bte      (ctrl_bte),
        .wb_ctrl_cti      (ctrl_cti),
        .wb_ctrl_cyc      (ctrl_cyc),
        .wb_ctrl_dat_r    (ctrl_dat_r),
        .wb_ctrl_dat_w    (ctrl_dat_w),
        .wb_ctrl_err      (ctrl_err),
        .wb_ctrl_sel      (ctrl_sel),
        .wb_ctrl_stb      (ctrl_stb),
        .wb_ctrl_we       (ctrl_we),
        .wb_dma_ack       (dma_ack),
        .wb_dma_adr       (dma_adr),
        .wb_dma_bte       (dma_bte),
        .wb_dma_cti       (dma_cti),
        .wb_dma_cyc       (dma_cyc),
        .wb_dma_dat_r     (dma_dat_r),
        .wb_dma_dat_w     (dma_dat_w),
        .wb_dma_err       (dma_err),
        .wb_dma_sel       (dma_sel),
        .wb_dma_stb       (dma_stb),
        .wb_dma_we        (dma_we)
    );

    // ---------------- Interrupt kartu SDIO (DAT1) ----------------
    sdio_card_irq u_card_irq (
        .clk      (clk),
        .resetn   (resetn),
        .dat1_i   (dat1_i),
        .busy     (core_busy),
        .wide     (core_wide),
        .psel     (psel & sel_irq),
        .penable  (penable),
        .pwrite   (pwrite),
        .paddr    (paddr[7:0]),
        .pwdata   (pwdata),
        .prdata   (irq_prdata),
        .pready   (irq_pready),
        .pslverr  (irq_pslverr),
        .irq_sdio (irq_sdio)
    );

    // ---------------- Wishbone -> AHB (DMA) ----------------
    wb2ahb #(.HPROT_VAL(AHB_HPROT), .HNONSEC_VAL(AHB_HNONSEC)) u_wb2ahb (
        .hclk      (clk),
        .hresetn   (resetn),
        .wb_adr    (dma_adr),
        .wb_dat_w  (dma_dat_w),
        .wb_sel    (dma_sel),
        .wb_cyc    (dma_cyc),
        .wb_stb    (dma_stb),
        .wb_we     (dma_we),
        .wb_cti    (dma_cti),
        .wb_bte    (dma_bte),
        .wb_dat_r  (dma_dat_r),
        .wb_ack    (dma_ack),
        .wb_err    (dma_err),
        .haddr     (haddr),
        .htrans    (htrans),
        .hwrite    (hwrite),
        .hsize     (hsize),
        .hburst    (hburst),
        .hprot     (hprot),
        .hmastlock (hmastlock),
        .hnonsec   (hnonsec),
        .hwdata    (hwdata),
        .hrdata    (hrdata),
        .hready    (hready),
        .hresp     (hresp)
    );

endmodule
