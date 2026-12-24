// -----------------------------------------------------------------------------
// tb_apb_sdio.v
// Testbench untuk RTL LiteSDCard ASLI (tanpa modifikasi), memakai model
// perangkat SDIO sederhana. Tujuannya membuktikan bahwa sdcore + PHY bisa
// menjalankan perintah SDIO sebelum RTL dimodifikasi.
//
// Testbench berperan sebagai CPU: menulis/membaca register lewat port
// Wishbone wb_ctrl. Port wb_dma tidak dipakai di tes ini.
//
// Alamat register: alamat KATA (word) Wishbone.
//   Bank 1 dimulai di kata 0x200 (alamat byte 0x800). Register ke-n = 0x200+n.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module tb_apb_sdio;

    // ---------------------------------------------------------------------
    // Clock sistem 100 MHz dan reset
    // ---------------------------------------------------------------------
    reg clk = 1'b0;
    reg rst = 1'b1;
    always #5 clk = ~clk;

    // ---------------------------------------------------------------------
    // Alamat register (kata Wishbone), dari peta register CSR
    // ---------------------------------------------------------------------
    localparam [29:0] B1                  = 30'h200;
    localparam [29:0] PHY_CLOCKER_DIVIDER = B1 + 1;
    localparam [29:0] PHY_INIT_INITIALIZE = B1 + 2;
    localparam [29:0] PHY_CMDR_TIMEOUT    = B1 + 3;
    localparam [29:0] PHY_SETTINGS        = B1 + 6;
    localparam [29:0] CORE_CMD_ARGUMENT   = B1 + 8;
    localparam [29:0] CORE_CMD_COMMAND    = B1 + 9;
    localparam [29:0] CORE_CMD_SEND       = B1 + 10;
    localparam [29:0] CORE_CMD_RESPONSE3  = B1 + 11;
    localparam [29:0] CORE_CMD_RESPONSE2  = B1 + 12;
    localparam [29:0] CORE_CMD_RESPONSE1  = B1 + 13;
    localparam [29:0] CORE_CMD_RESPONSE0  = B1 + 14;
    localparam [29:0] CORE_CMD_EVENT      = B1 + 15;
    localparam [29:0] CORE_BLOCK_LENGTH   = B1 + 17;
    localparam [29:0] CORE_BLOCK_COUNT    = B1 + 18;
    localparam [29:0] EV_STATUS           = B1 + 35;
    localparam [29:0] EV_PENDING          = B1 + 36;
    localparam [29:0] EV_ENABLE           = B1 + 37;

    // cmd_type (bit [1:0] cmd_command)
    localparam [1:0] RESP_NONE  = 2'd0;
    localparam [1:0] RESP_SHORT = 2'd1;
    localparam [1:0] RESP_LONG  = 2'd2;
    localparam [1:0] RESP_BUSY  = 2'd3;

    // ---------------------------------------------------------------------
    // Sinyal ke DUT
    // ---------------------------------------------------------------------
    // APB (CPU tiruan) -> apb2wb -> Wishbone wb_ctrl
    reg         psel    = 1'b0;
    reg         penable = 1'b0;
    reg         pwrite  = 1'b0;
    reg  [11:0] paddr   = 12'd0;
    reg  [31:0] pwdata  = 32'd0;
    wire [31:0] prdata;
    wire        pready, pslverr;

    wire [29:0] wb_adr;
    wire [31:0] wb_dat_w, wb_dat_r;
    wire [3:0]  wb_sel;
    wire [2:0]  wb_cti;
    wire [1:0]  wb_bte;
    wire        wb_cyc, wb_stb, wb_we, wb_ack, wb_err;

    apb2wb #(.ADDR_W(12)) u_apb2wb (
        .pclk(clk), .presetn(~rst),
        .psel(psel), .penable(penable), .pwrite(pwrite), .paddr(paddr),
        .pwdata(pwdata), .pstrb(4'hF), .prdata(prdata), .pready(pready),
        .pslverr(pslverr),
        .wb_adr(wb_adr), .wb_dat_w(wb_dat_w), .wb_sel(wb_sel), .wb_cyc(wb_cyc),
        .wb_stb(wb_stb), .wb_we(wb_we), .wb_cti(wb_cti), .wb_bte(wb_bte),
        .wb_dat_r(wb_dat_r), .wb_ack(wb_ack), .wb_err(wb_err)
    );

    wire        irq;
    wire        sd_clk;
    wire        sd_cmd_dir, sd_dat0_dir, sd_dat13_dir;
    tri1        sd_cmd;          // tri1 = ada pull-up, seperti di board
    tri1 [3:0]  sd_dat;

    wire [29:0] dma_adr;
    wire [31:0] dma_dat_w;
    wire [3:0]  dma_sel;
    wire [1:0]  dma_bte;
    wire [2:0]  dma_cti;
    wire        dma_cyc, dma_stb, dma_we;

    litesdcard_core dut (
        .clk              (clk),
        .rst              (rst),
        .irq              (irq),
        .sdcard_cd        (1'b0),
        .sdcard_clk       (sd_clk),
        .sdcard_cmd       (sd_cmd),
        .sdcard_cmd_dir   (sd_cmd_dir),
        .sdcard_dat0_dir  (sd_dat0_dir),
        .sdcard_dat13_dir (sd_dat13_dir),
        .sdcard_data      (sd_dat),
        .wb_ctrl_ack      (wb_ack),
        .wb_ctrl_adr      (wb_adr),
        .wb_ctrl_bte      (wb_bte),
        .wb_ctrl_cti      (wb_cti),
        .wb_ctrl_cyc      (wb_cyc),
        .wb_ctrl_dat_r    (wb_dat_r),
        .wb_ctrl_dat_w    (wb_dat_w),
        .wb_ctrl_err      (wb_err),
        .wb_ctrl_sel      (wb_sel),
        .wb_ctrl_stb      (wb_stb),
        .wb_ctrl_we       (wb_we),
        // DMA tidak dipakai di tes ini
        .wb_dma_ack       (1'b0),
        .wb_dma_adr       (dma_adr),
        .wb_dma_bte       (dma_bte),
        .wb_dma_cti       (dma_cti),
        .wb_dma_cyc       (dma_cyc),
        .wb_dma_dat_r     (32'd0),
        .wb_dma_dat_w     (dma_dat_w),
        .wb_dma_err       (1'b0),
        .wb_dma_sel       (dma_sel),
        .wb_dma_stb       (dma_stb),
        .wb_dma_we        (dma_we)
    );

    sdio_device_model #(.NCR(2), .BUSY_CLKS(8)) dev (
        .sd_clk (sd_clk),
        .sd_cmd (sd_cmd),
        .sd_dat (sd_dat)
    );

    // ---------------------------------------------------------------------
    // Pencatat hasil
    // ---------------------------------------------------------------------
    integer n_pass = 0;
    integer n_fail = 0;

    task check;
        input        cond;
        input [8*80-1:0] msg;
        begin
            if (cond) begin
                n_pass = n_pass + 1;
                $display("    LULUS : %0s", msg);
            end else begin
                n_fail = n_fail + 1;
                $display("    GAGAL : %0s", msg);
            end
        end
    endtask

    // ---------------------------------------------------------------------
    // Transaksi Wishbone (berperan sebagai CPU)
    // ---------------------------------------------------------------------
    // Akses register lewat APB. Alamat tetap ditulis sebagai alamat KATA
    // (sama seperti testbench Wishbone), lalu dikali 4 menjadi alamat byte.
    task wb_write;
        input [29:0] adr;
        input [31:0] dat;
        integer t;
        begin
            @(posedge clk);
            psel <= 1'b1; penable <= 1'b0; pwrite <= 1'b1;
            paddr <= {adr[9:0], 2'b00}; pwdata <= dat;
            @(posedge clk);
            penable <= 1'b1;
            @(posedge clk);
            t = 0;
            while (!pready && t < 100) begin @(posedge clk); t = t + 1; end
            if (t >= 100 || pslverr) $display("[%0t ns] [TB] APB tulis gagal di 0x%03h", $time, {adr[9:0], 2'b00});
            psel <= 1'b0; penable <= 1'b0; pwrite <= 1'b0;
        end
    endtask

    task wb_read;
        input  [29:0] adr;
        output [31:0] dat;
        integer t;
        begin
            @(posedge clk);
            psel <= 1'b1; penable <= 1'b0; pwrite <= 1'b0;
            paddr <= {adr[9:0], 2'b00};
            @(posedge clk);
            penable <= 1'b1;
            @(posedge clk);
            t = 0;
            while (!pready && t < 100) begin @(posedge clk); t = t + 1; end
            dat = prdata;
            if (t >= 100 || pslverr) $display("[%0t ns] [TB] APB baca gagal di 0x%03h", $time, {adr[9:0], 2'b00});
            psel <= 1'b0; penable <= 1'b0;
        end
    endtask

    // ---------------------------------------------------------------------
    // Kirim satu perintah SD/SDIO dan tunggu sampai selesai
    //   cmd_command = {cmd[13:8], data_type[6:5], crc_en[2], cmd_type[1:0]}
    // ---------------------------------------------------------------------
    reg [31:0] ev, r0, r1, r2, r3;
    time       t_done;

    task send_cmd;
        input [5:0]  index;
        input [31:0] argument;
        input [1:0]  cmd_type;
        input        crc_en;
        integer guard;
        begin
            wb_write(CORE_BLOCK_COUNT, 32'd0);           // tanpa data
            wb_write(CORE_CMD_ARGUMENT, argument);
            wb_write(CORE_CMD_COMMAND, {18'd0, index, 1'b0, 2'b00, 2'b00, crc_en, cmd_type});
            wb_write(CORE_CMD_SEND, 32'd1);
            // tunggu bit done (bit 0 cmd_event)
            guard = 0;
            ev    = 32'd0;
            repeat (20) @(posedge clk);
            while (ev[0] == 1'b0 && guard < 20000) begin
                wb_read(CORE_CMD_EVENT, ev);
                guard = guard + 1;
            end
            t_done = $time;
            wb_read(CORE_CMD_RESPONSE0, r0);
            wb_read(CORE_CMD_RESPONSE1, r1);
            wb_read(CORE_CMD_RESPONSE2, r2);
            wb_read(CORE_CMD_RESPONSE3, r3);
            $display("[%0t ns] [TB] CMD%0d selesai: event=%b (crc,timeout,error,done)  resp0=0x%08h resp1=0x%08h",
                     $time, index, ev[3:0], r0, r1);
        end
    endtask

    // ---------------------------------------------------------------------
    // Pengukur clock SD saat inisialisasi
    // ---------------------------------------------------------------------
    integer clk_edges   = 0;
    integer clk_bad     = 0;   // ketukan yang CMD/DAT-nya tidak bernilai 1
    reg     count_en    = 1'b0;
    time    t_first = 0, t_second = 0;

    always @(posedge sd_clk) begin
        if (count_en) begin
            clk_edges = clk_edges + 1;
            if (clk_edges == 1) t_first  = $time;
            if (clk_edges == 2) t_second = $time;
            if (sd_cmd !== 1'b1 || sd_dat !== 4'hF) clk_bad = clk_bad + 1;
        end
    end

    // ---------------------------------------------------------------------
    // Batas waktu simulasi
    // ---------------------------------------------------------------------
    initial begin
        $timeformat(-9, 0, "", 0);
        #20_000_000;   // 20 ms
        $display("[TB] BATAS WAKTU SIMULASI TERCAPAI, simulasi dihentikan");
        $display("[TB] Hasil: %0d lulus, %0d gagal", n_pass, n_fail);
        $finish;
    end

    // ---------------------------------------------------------------------
    // Skenario tes
    // ---------------------------------------------------------------------
    reg [31:0] rd;
    reg [15:0] rca_got;
    integer    rx_before;

    initial begin
        // Rekam waveform hanya kalau diminta: vvp tb.vvp +vcd
        if ($test$plusargs("vcd")) begin
            $dumpfile("tb_apb_sdio.vcd");
            $dumpvars(0, tb_apb_sdio);
        end

        repeat (10) @(posedge clk);
        rst = 1'b0;
        repeat (10) @(posedge clk);

        // ---- Tes 1: 80 ketukan pembuka -----------------------------------
        $display("\n=== Tes 1: inisialisasi 80 clock (divider default) ===");
        wb_read(PHY_CLOCKER_DIVIDER, rd);
        check(rd == 32'd256, "nilai reset phy_clocker_divider = 256");
        count_en = 1'b1;
        wb_write(PHY_INIT_INITIALIZE, 32'd1);
        #230_000;                                   // 80 ketukan = 204,8 us, tunggu 230 us
        count_en = 1'b0;
        $display("    ketukan clock SD terhitung = %0d, periode = %0t ns",
                 clk_edges, t_second - t_first);
        check(clk_edges == 80, "tepat 80 ketukan clock SD, lalu clock berhenti");
        check(clk_bad == 0,    "CMD dan DAT[3:0] bernilai 1 selama 80 ketukan");
        check((t_second - t_first) == 2560, "periode clock SD = 2560 ns (100 MHz / 256 = 390,6 kHz)");

        // Supaya simulasi cepat: clock SD dinaikkan ke 12,5 MHz (divider 8).
        // Sekaligus menguji bahwa register divider bisa diubah.
        wb_write(PHY_CLOCKER_DIVIDER, 32'd8);
        wb_read(PHY_CLOCKER_DIVIDER, rd);
        check(rd == 32'd8, "phy_clocker_divider bisa diubah ke 8 (clock SD 12,5 MHz)");
        // Timeout response diperpendek supaya tes timeout tidak lama
        wb_write(PHY_CMDR_TIMEOUT, 32'd20_000);     // 200 us

        // ---- Tes 2: CMD0 --------------------------------------------------
        $display("\n=== Tes 2: CMD0 (tanpa response) ===");
        send_cmd(6'd0, 32'd0, RESP_NONE, 1'b0);
        check(ev[0] == 1'b1 && ev[1] == 1'b0, "CMD0 selesai tanpa error");
        check(dev.last_idx == 6'd0 && dev.crc_err_count == 0,
              "perangkat menerima CMD0 dengan CRC7 benar (CRC7 dari sdcore benar)");

        // ---- Tes 3: CMD5 dengan pemeriksaan CRC MENYALA -----------------
        $display("\n=== Tes 3: CMD5 dengan crc_en = 1 (harus terdeteksi CRC error) ===");
        send_cmd(6'd5, 32'd0, RESP_SHORT, 1'b1);
        check(ev[3] == 1'b1, "R4 dianggap CRC error saat crc_en = 1 (bukti R4 tidak punya CRC valid)");

        // ---- Tes 4: CMD5 dengan pemeriksaan CRC MATI --------------------
        $display("\n=== Tes 4: CMD5 dengan crc_en = 0 ===");
        send_cmd(6'd5, 32'd0, RESP_SHORT, 1'b0);
        check(ev[0] == 1'b1 && ev[3:1] == 3'b000, "CMD5 selesai tanpa error, timeout, atau CRC error");
        // Temuan: byte terakhir (CRC7 + end bit) TIDAK disimpan untuk response
        // pendek. Jadi response0 = isi 32 bit response (bit [39:8] frame).
        check(r0 == 32'h90FF8000,  "response0 = isi 32 bit R4 = 0x90FF8000");
        check(r1[7:0] == 8'h3F,    "response1[7:0] = byte pertama frame (start, dir, 111111) = 0x3F");
        $display("    Isi R4: siap (C) = %b, jumlah function = %0d, memori (MP) = %b, OCR = 0x%06h",
                 r0[31], r0[30:28], r0[27], r0[23:0]);

        // ---- Tes 5: CMD3 -------------------------------------------------
        $display("\n=== Tes 5: CMD3 (minta alamat RCA) ===");
        send_cmd(6'd3, 32'd0, RESP_SHORT, 1'b1);
        rca_got = r0[31:16];                        // R6: RCA di response0[31:16]
        check(ev[0] == 1'b1 && ev[3:1] == 3'b000, "CMD3 selesai tanpa error");
        check(rca_got == 16'h0001, "RCA terbaca = 0x0001");

        // ---- Tes 6: CMD7 dengan busy -------------------------------------
        $display("\n=== Tes 6: CMD7 (R1b, perangkat busy di DAT0) ===");
        send_cmd(6'd7, {rca_got, 16'h0000}, RESP_BUSY, 1'b1);
        check(ev[0] == 1'b1 && ev[3:1] == 3'b000, "CMD7 selesai tanpa error");
        check(dev.busy_count == 1, "perangkat menjalankan busy satu kali");
        check(t_done >= dev.busy_release_time, "host baru selesai SETELAH busy dilepas");
        check(dev.selected == 1'b1, "perangkat terpilih");

        // ---- Tes 7: CMD52 tulis ------------------------------------------
        $display("\n=== Tes 7: CMD52 tulis CCCR 0x02 = 0x02 (nyalakan function 1) ===");
        send_cmd(6'd52, {1'b1, 3'd0, 1'b0, 1'b0, 17'h00002, 1'b0, 8'h02}, RESP_SHORT, 1'b1);
        check(ev[0] == 1'b1 && ev[3:1] == 3'b000, "CMD52 tulis selesai tanpa error");
        check(dev.fn0[2] == 8'h02, "register CCCR 0x02 di perangkat berisi 0x02");
        check(r0[15:8] == 8'h10, "flag R5 ada di response0[15:8] (= 0x10, state CMD)");
        check(r0[7:0]  == 8'h02, "data R5 ada di response0[7:0] (= 0x02)");

        // ---- Tes 8: CMD52 baca -------------------------------------------
        $display("\n=== Tes 8: CMD52 baca CCCR 0x00 dan 0x02 ===");
        send_cmd(6'd52, {1'b0, 3'd0, 1'b0, 1'b0, 17'h00000, 1'b0, 8'h00}, RESP_SHORT, 1'b1);
        check(ev[0] == 1'b1 && ev[3:1] == 3'b000 && r0[7:0] == 8'h43,
              "CMD52 baca CCCR 0x00 = 0x43");
        send_cmd(6'd52, {1'b0, 3'd0, 1'b0, 1'b0, 17'h00002, 1'b0, 8'h00}, RESP_SHORT, 1'b1);
        check(ev[0] == 1'b1 && ev[3:1] == 3'b000 && r0[7:0] == 8'h02,
              "CMD52 baca kembali CCCR 0x02 = 0x02");

        // ---- Tes 9: apakah cmd_event terhapus saat dibaca? ----------------
        $display("\n=== Tes 9: perilaku register cmd_event saat dibaca ===");
        wb_read(CORE_CMD_EVENT, rd);
        wb_read(CORE_CMD_EVENT, ev);
        $display("    baca pertama = %b, baca kedua = %b", rd[3:0], ev[3:0]);
        check(rd[3:0] == ev[3:0] && ev[0] == 1'b1,
              "cmd_event TIDAK terhapus saat dibaca (nilainya tetap)");

        // ---- Tes 10: timeout ---------------------------------------------
        $display("\n=== Tes 10: perintah yang tidak dijawab (CMD8) -> timeout ===");
        rx_before = dev.cmd_rx_count;
        send_cmd(6'd8, 32'h0000_01AA, RESP_SHORT, 1'b1);
        check(dev.cmd_rx_count == rx_before + 1, "perangkat menerima CMD8 (tapi tidak menjawab)");
        check(ev[0] == 1'b1 && ev[2] == 1'b1 && ev[1] == 1'b1, "host melaporkan done + timeout + error");

        // ---- Tes 11: interrupt dari event cmd_done ----------------------
        // Temuan dari RTL: cmd_done adalah EventSourceLevel (pending = done).
        // Artinya irq menyala selama core diam dengan done = 1, dan TIDAK bisa
        // dibersihkan dengan menulis ev_pending. irq turun saat perintah baru
        // dimulai, atau saat bit ev_enable dimatikan.
        $display("\n=== Tes 11: interrupt dari event cmd_done (bit 4, tipe level) ===");
        wb_write(EV_ENABLE, 32'h00);
        repeat (5) @(posedge clk);
        check(irq == 1'b0, "irq = 0 saat ev_enable = 0");
        wb_write(EV_ENABLE, 32'h10);
        repeat (5) @(posedge clk);
        check(irq == 1'b1, "irq langsung 1 saat ev_enable bit 4 dinyalakan (done = 1 karena core diam)");
        wb_write(EV_PENDING, 32'h10);
        repeat (5) @(posedge clk);
        check(irq == 1'b1, "menulis 1 ke ev_pending bit 4 TIDAK mematikan irq (sumber level)");
        // mulai perintah, cek irq turun selama perintah berjalan
        wb_write(CORE_BLOCK_COUNT, 32'd0);
        wb_write(CORE_CMD_ARGUMENT, 32'd0);
        wb_write(CORE_CMD_COMMAND, {18'd0, 6'd52, 1'b0, 2'b00, 2'b00, 1'b1, RESP_SHORT});
        wb_write(CORE_CMD_SEND, 32'd1);
        repeat (10) @(posedge clk);
        check(irq == 1'b0, "irq = 0 selama perintah berjalan (done dihapus saat cmd_send)");
        ev = 32'd0;
        while (ev[0] == 1'b0) wb_read(CORE_CMD_EVENT, ev);
        repeat (5) @(posedge clk);
        check(irq == 1'b1, "irq = 1 lagi setelah perintah selesai");
        wb_write(EV_ENABLE, 32'h00);
        repeat (5) @(posedge clk);
        check(irq == 1'b0, "irq = 0 setelah ev_enable bit 4 dimatikan");

        // ---- Ringkasan ----------------------------------------------------
        $display("\n==================================================");
        $display(" HASIL: %0d LULUS, %0d GAGAL", n_pass, n_fail);
        $display(" Perintah diterima perangkat: %0d, CRC salah: %0d",
                 dev.cmd_rx_count, dev.crc_err_count);
        $display("==================================================\n");
        $finish;
    end

endmodule
