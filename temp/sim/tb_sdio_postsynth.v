// -----------------------------------------------------------------------------
// tb_sdio_postsynth.v
// Versi tb_sdio_system untuk POST-SYNTHESIS simulation di Vivado.
// Bedanya hanya satu: testbench ini tidak mengintip sinyal di dalam DUT
// (nama sinyal internal hilang setelah sintesis). "Sedang transfer" diambil
// dari perangkat tiruan (dev.s_busy = kartu sedang mengirim data di DAT).
//
// Testbench sistem untuk sdio_sse200_top:
//
//   CPU tiruan --APB--> [ sdio_sse200_top ] --AHB--> memori AHB tiruan
//                              |
//                        pin SD/SDIO
//                              |
//                     perangkat SDIO tiruan
//
// Yang diuji:
//   1. Inisialisasi kartu SDIO (CMD0, CMD5, CMD3, CMD7)
//   2. Pengaturan lewat CMD52 (CD disable, block size function 1)
//   3. CMD53 BACA byte mode 1-bit  -> DMA block2mem -> memori AHB
//   4. CMD53 TULIS byte mode 1-bit <- DMA mem2block <- memori AHB
//   5. Pindah ke bus 4-bit (CCCR 0x07 + register PHY)
//   6. CMD53 BACA block mode 4-bit (4 blok)
//   7. CMD53 TULIS block mode 4-bit (4 blok)
//   8. CMD53 BACA dengan memori AHB lambat (wait state)
//   9. Protokol AHB selalu benar (HSIZE word, alamat rata 4)
//  10. Register interrupt (IP_ID, enable di kartu dan di host)
//  11. Interrupt DAT1 di bus 4-bit saat idle + rutinitas driver (CMD52)
//  12. Interrupt muncul di tengah transfer 4-bit: ditunda, data tetap benar
//  13. Enable host = 0: status terlihat, irq_sdio tidak menyala
//  14. Enable di kartu (CCCR 0x04) = 0: tidak ada interrupt
//  15. Interrupt di bus 1-bit, langsung terlihat walau sedang transfer
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module tb_sdio_postsynth;

    reg clk = 1'b0;
    reg rstn = 1'b0;
    always #5 clk = ~clk;          // 100 MHz

    // ---------------- Alamat register (offset byte APB) ----------------
    localparam [11:0] B1                  = 12'h800;
    localparam [11:0] PHY_CLOCKER_DIVIDER = B1 + 4*1;
    localparam [11:0] PHY_INIT_INITIALIZE = B1 + 4*2;
    localparam [11:0] PHY_CMDR_TIMEOUT    = B1 + 4*3;
    localparam [11:0] PHY_DATAW_STATUS    = B1 + 4*4;
    localparam [11:0] PHY_DATAR_TIMEOUT   = B1 + 4*5;
    localparam [11:0] PHY_SETTINGS        = B1 + 4*6;
    localparam [11:0] PHY_DATAW_TIMEOUT   = B1 + 4*7;
    localparam [11:0] CORE_CMD_ARGUMENT   = B1 + 4*8;
    localparam [11:0] CORE_CMD_COMMAND    = B1 + 4*9;
    localparam [11:0] CORE_CMD_SEND       = B1 + 4*10;
    localparam [11:0] CORE_CMD_RESPONSE0  = B1 + 4*14;
    localparam [11:0] CORE_CMD_EVENT      = B1 + 4*15;
    localparam [11:0] CORE_DATA_EVENT     = B1 + 4*16;
    localparam [11:0] CORE_BLOCK_LENGTH   = B1 + 4*17;
    localparam [11:0] CORE_BLOCK_COUNT    = B1 + 4*18;
    localparam [11:0] B2M_BASE1           = B1 + 4*19;
    localparam [11:0] B2M_BASE0           = B1 + 4*20;
    localparam [11:0] B2M_LENGTH          = B1 + 4*21;
    localparam [11:0] B2M_ENABLE          = B1 + 4*22;
    localparam [11:0] B2M_DONE            = B1 + 4*23;
    localparam [11:0] M2B_BASE1           = B1 + 4*27;
    localparam [11:0] M2B_BASE0           = B1 + 4*28;
    localparam [11:0] M2B_LENGTH          = B1 + 4*29;
    localparam [11:0] M2B_ENABLE          = B1 + 4*30;
    localparam [11:0] M2B_DONE            = B1 + 4*31;
    localparam [11:0] IRQ_CTRL            = 12'hF00;
    localparam [11:0] IRQ_STATUS          = 12'hF04;
    localparam [11:0] IP_ID               = 12'hF08;

    localparam [1:0] RESP_NONE = 2'd0, RESP_SHORT = 2'd1, RESP_BUSY = 2'd3;
    localparam [1:0] DATA_NONE = 2'd0, DATA_READ  = 2'd1, DATA_WRITE = 2'd2;

    localparam [31:0] MEM_BASE = 32'h2000_0000;

    // ---------------- Sinyal ----------------
    reg         psel = 0, penable = 0, pwrite = 0;
    reg  [11:0] paddr = 0;
    reg  [31:0] pwdata = 0;
    wire [31:0] prdata;
    wire        pready, pslverr;

    wire [31:0] haddr, hwdata, hrdata;
    wire [1:0]  htrans;
    wire        hwrite, hmastlock, hnonsec, hready, hresp;
    wire [2:0]  hsize, hburst;
    wire [3:0]  hprot;

    wire        irq, irq_sdio, sd_clk, sd_cmd_dir, sd_dat0_dir, sd_dat13_dir;
    tri1        sd_cmd;
    tri1 [3:0]  sd_dat;

    sdio_sse200_top dut (
        .clk(clk), .resetn(rstn),
        .psel(psel), .penable(penable), .pwrite(pwrite), .paddr(paddr),
        .pwdata(pwdata), .pstrb(4'hF), .prdata(prdata), .pready(pready), .pslverr(pslverr),
        .haddr(haddr), .htrans(htrans), .hwrite(hwrite), .hsize(hsize), .hburst(hburst),
        .hprot(hprot), .hmastlock(hmastlock), .hnonsec(hnonsec), .hwdata(hwdata),
        .hrdata(hrdata), .hready(hready), .hresp(hresp),
        .irq(irq), .irq_sdio(irq_sdio),
        .sd_cd(1'b0), .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .sd_cmd_dir(sd_cmd_dir), .sd_dat0_dir(sd_dat0_dir), .sd_dat13_dir(sd_dat13_dir)
    );

    ahb_mem_model #(.BASE(MEM_BASE), .DEPTH(1024)) mem (
        .hclk(clk), .hresetn(rstn), .haddr(haddr), .htrans(htrans), .hwrite(hwrite),
        .hsize(hsize), .hwdata(hwdata), .hrdata(hrdata), .hready(hready), .hresp(hresp)
    );

    sdio_device_model #(.NCR(2), .BUSY_CLKS(8)) dev (
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat)
    );

    // ---------------- Pencatat hasil ----------------
    integer n_pass = 0, n_fail = 0;
    task check;
        input cond;
        input [8*90-1:0] msg;
        begin
            if (cond) begin n_pass = n_pass + 1; $display("    LULUS : %0s", msg); end
            else      begin n_fail = n_fail + 1; $display("    GAGAL : %0s", msg); end
        end
    endtask

    // ---------------- Akses APB ----------------
    task apb_write;
        input [11:0] a;
        input [31:0] d;
        integer t;
        begin
            @(posedge clk);
            psel <= 1; penable <= 0; pwrite <= 1; paddr <= a; pwdata <= d;
            @(posedge clk); penable <= 1;
            @(posedge clk);
            t = 0;
            while (!pready && t < 100) begin @(posedge clk); t = t + 1; end
            if (t >= 100 || pslverr) $display("[%0t ns] [TB] APB tulis gagal di 0x%03h", $time, a);
            psel <= 0; penable <= 0; pwrite <= 0;
        end
    endtask

    task apb_read;
        input  [11:0] a;
        output [31:0] d;
        integer t;
        begin
            @(posedge clk);
            psel <= 1; penable <= 0; pwrite <= 0; paddr <= a;
            @(posedge clk); penable <= 1;
            @(posedge clk);
            t = 0;
            while (!pready && t < 100) begin @(posedge clk); t = t + 1; end
            d = prdata;
            if (t >= 100 || pslverr) $display("[%0t ns] [TB] APB baca gagal di 0x%03h", $time, a);
            psel <= 0; penable <= 0;
        end
    endtask

    // ---------------- Kirim perintah ----------------
    reg [31:0] ev, dev_ev, r0, rd;

    task send_cmd_data;
        input [5:0]  index;
        input [31:0] argument;
        input [1:0]  cmd_type;
        input        crc_en;
        input [1:0]  data_type;
        input [9:0]  blk_len;
        input [31:0] blk_cnt;
        integer guard;
        begin
            apb_write(CORE_BLOCK_LENGTH, blk_len);
            apb_write(CORE_BLOCK_COUNT, blk_cnt);
            apb_write(CORE_CMD_ARGUMENT, argument);
            apb_write(CORE_CMD_COMMAND, {18'd0, index, 1'b0, data_type, 2'b00, crc_en, cmd_type});
            apb_write(CORE_CMD_SEND, 32'd1);
            guard = 0; ev = 0;
            repeat (20) @(posedge clk);
            while (ev[0] == 1'b0 && guard < 50000) begin
                apb_read(CORE_CMD_EVENT, ev); guard = guard + 1;
            end
            apb_read(CORE_CMD_RESPONSE0, r0);
            dev_ev = 0;
            if (data_type != DATA_NONE) begin
                guard = 0;
                while (dev_ev[0] == 1'b0 && guard < 200000) begin
                    apb_read(CORE_DATA_EVENT, dev_ev); guard = guard + 1;
                end
            end
            $display("[%0t ns] [TB] CMD%0d selesai: cmd_event=%b data_event=%b resp0=0x%08h",
                     $time, index, ev[3:0], dev_ev[3:0], r0);
        end
    endtask

    task send_cmd;
        input [5:0]  index;
        input [31:0] argument;
        input [1:0]  cmd_type;
        input        crc_en;
        begin
            send_cmd_data(index, argument, cmd_type, crc_en, DATA_NONE, 10'd0, 32'd0);
        end
    endtask

    // CMD52: tulis/baca 1 byte
    function [31:0] cmd52_arg;
        input       wr;
        input [2:0] fn;
        input [16:0] addr;
        input [7:0] data;
        cmd52_arg = {wr, fn, 1'b0, 1'b0, addr, 1'b0, data};
    endfunction

    // CMD53: wr, fn, block mode, op (1 = alamat naik), alamat, count
    function [31:0] cmd53_arg;
        input       wr;
        input [2:0] fn;
        input       blk;
        input       op;
        input [16:0] addr;
        input [8:0] cnt;
        cmd53_arg = {wr, fn, blk, op, addr, cnt};
    endfunction

    // ---------------- Program DMA ----------------
    task setup_b2m;   // kartu -> memori
        input [31:0] base;
        input [31:0] len;
        begin
            apb_write(B2M_ENABLE, 0);
            apb_write(B2M_BASE1, 0);
            apb_write(B2M_BASE0, base);
            apb_write(B2M_LENGTH, len);
            apb_write(B2M_ENABLE, 1);
        end
    endtask

    task setup_m2b;   // memori -> kartu
        input [31:0] base;
        input [31:0] len;
        begin
            apb_write(M2B_ENABLE, 0);
            apb_write(M2B_BASE1, 0);
            apb_write(M2B_BASE0, base);
            apb_write(M2B_LENGTH, len);
            apb_write(M2B_ENABLE, 1);
        end
    endtask

    task wait_dma_done;
        input [11:0] done_reg;
        output [31:0] done;
        integer guard;
        begin
            done = 0; guard = 0;
            while (done[0] == 1'b0 && guard < 5000) begin
                apb_read(done_reg, done); guard = guard + 1;
            end
        end
    endtask

    // ---------------- Pembanding data ----------------
    // Urutan byte little endian: byte ke-n dari kartu ada di alamat memori n.
    function [31:0] dev_word;      // 4 byte function 1 mulai alamat a
        input [16:0] a;
        dev_word = {dev.fn1[a+3], dev.fn1[a+2], dev.fn1[a+1], dev.fn1[a]};
    endfunction

    integer i, bad, bad_be, mem_w0, mem_r0, viol0;
    reg [31:0] w, done;

    task compare_mem_vs_dev;       // memori AHB (kata idx0..) vs kartu (alamat a0..)
        input integer idx0;
        input [16:0] a0;
        input integer nbytes;
        begin
            bad = 0; bad_be = 0;
            for (i = 0; i < nbytes / 4; i = i + 1) begin
                w = dev_word(a0 + 4*i);
                if (mem.mem[idx0 + i] !== w) bad = bad + 1;
                if (mem.mem[idx0 + i] !== {w[7:0], w[15:8], w[23:16], w[31:24]}) bad_be = bad_be + 1;
            end
            if (bad != 0)
                $display("[%0t ns] [TB] %0d kata beda (urutan little endian), %0d kata beda (big endian). Contoh: mem=0x%08h kartu=0x%08h",
                         $time, bad, bad_be, mem.mem[idx0], dev_word(a0));
        end
    endtask

    // ---------------- Pemantau interrupt ----------------
    integer irq_edges = 0;          // berapa kali irq_sdio naik
    integer irq_while_busy = 0;     // clock dengan irq_sdio = 1 saat kartu mengirim data
    integer busy_clks = 0;          // clock kartu sedang mengirim data
    reg     irq_prev = 1'b0;
    always @(posedge clk) begin
        irq_prev <= irq_sdio;
        if (irq_sdio && !irq_prev) irq_edges = irq_edges + 1;
        if (dev.s_busy) begin
            busy_clks = busy_clks + 1;
            if (irq_sdio) irq_while_busy = irq_while_busy + 1;
        end
    end

    task wait_irq;                  // tunggu irq_sdio = nilai, maksimal n clock
        input       val;
        input integer n;
        output integer waited;
        begin
            waited = 0;
            while (irq_sdio !== val && waited < n) begin @(posedge clk); waited = waited + 1; end
            #1;   // beri waktu pemantau menghitung tepi di clock yang sama
        end
    endtask

    integer e0, wt, b0;
    time    t_raise;

    // ---------------- Urutan tes ----------------
    initial begin
        $timeformat(-9, 0, "", 10);
        if ($test$plusargs("vcd")) begin
            $dumpfile("tb_sdio_postsynth.vcd");
            $dumpvars(0, tb_sdio_postsynth);
        end

        repeat (10) @(posedge clk);
        rstn = 1'b1;
        repeat (10) @(posedge clk);

        // ============================================================
        $display("\n=== TES 1: Inisialisasi kartu SDIO ===");
        apb_write(PHY_CLOCKER_DIVIDER, 256);       // 390 kHz saat identifikasi
        apb_write(PHY_CMDR_TIMEOUT,  32'd200000);
        apb_write(PHY_DATAR_TIMEOUT, 32'd2000000);
        apb_write(PHY_DATAW_TIMEOUT, 32'd2000000);
        apb_write(PHY_SETTINGS, 0);                // 1-bit
        apb_write(PHY_INIT_INITIALIZE, 1);
        repeat (80 * 256 + 500) @(posedge clk);

        send_cmd(6'd0, 32'h0, RESP_NONE, 1'b0);
        send_cmd(6'd5, 32'h0, RESP_SHORT, 1'b0);
        check(ev[0] && !ev[1] && r0[31], "CMD5: R4 diterima, kartu siap (C=1)");
        send_cmd(6'd5, {8'h00, 24'hFF8000}, RESP_SHORT, 1'b0);
        send_cmd(6'd3, 32'h0, RESP_SHORT, 1'b1);
        check(ev[0] && !ev[1] && r0[31:16] == 16'h0001, "CMD3: RCA = 0x0001");
        send_cmd(6'd7, {16'h0001, 16'h0}, RESP_BUSY, 1'b1);
        check(ev[0] && !ev[1] && dev.selected, "CMD7: kartu terpilih");

        // naikkan clock SD untuk transfer data: 100 MHz / 8 = 12.5 MHz
        apb_write(PHY_CLOCKER_DIVIDER, 8);

        // ============================================================
        $display("\n=== TES 2: Pengaturan lewat CMD52 ===");
        send_cmd(6'd52, cmd52_arg(1, 0, 17'h07, 8'h80), RESP_SHORT, 1'b1);   // CD disable, 1-bit
        check(ev[0] && !ev[1] && !ev[3] && dev.fn0[7] == 8'h80, "CCCR 0x07 = 0x80 (CD disable, bus 1-bit)");
        send_cmd(6'd52, cmd52_arg(1, 0, 17'h110, 8'h40), RESP_SHORT, 1'b1);  // block size fn1 = 64
        send_cmd(6'd52, cmd52_arg(1, 0, 17'h111, 8'h00), RESP_SHORT, 1'b1);
        check({dev.fn0[9'h111], dev.fn0[9'h110]} == 16'd64, "Block size function 1 = 64 byte (FBR 0x110-0x111)");

        // ============================================================
        $display("\n=== TES 3: CMD53 BACA byte mode, 64 byte, bus 1-bit ===");
        mem_w0 = mem.n_write;
        setup_b2m(MEM_BASE + 32'h000, 64);
        send_cmd_data(6'd53, cmd53_arg(0, 1, 0, 1, 17'h000, 9'd64), RESP_SHORT, 1'b1,
                      DATA_READ, 10'd64, 32'd1);
        wait_dma_done(B2M_DONE, done);
        check(ev[0] && !ev[1] && !ev[3], "CMD53 baca: response R5 benar");
        check(dev_ev[0] && !dev_ev[1] && !dev_ev[3], "Data baca: selesai tanpa timeout / error CRC");
        check(done[0], "DMA block2mem selesai");
        check(mem.n_write - mem_w0 == 16, "16 kata ditulis ke memori lewat AHB");
        compare_mem_vs_dev(0, 17'h000, 64);
        check(bad == 0, "Isi memori AHB = isi function 1 kartu (64 byte)");

        // ============================================================
        $display("\n=== TES 4: CMD53 TULIS byte mode, 64 byte, bus 1-bit ===");
        for (i = 0; i < 16; i = i + 1)
            mem.mem[256 + i] = 32'hA000_0000 | (i * 32'h0101_0101);
        mem_r0 = mem.n_read;
        setup_m2b(MEM_BASE + 32'h400, 64);
        send_cmd_data(6'd53, cmd53_arg(1, 1, 0, 1, 17'h200, 9'd64), RESP_SHORT, 1'b1,
                      DATA_WRITE, 10'd64, 32'd1);
        wait_dma_done(M2B_DONE, done);
        check(ev[0] && !ev[1] && !ev[3], "CMD53 tulis: response R5 benar");
        check(dev_ev[0] && !dev_ev[1] && !dev_ev[3], "Data tulis: selesai, token CRC diterima host");
        check(dev.blk_rx_count == 1 && dev.dcrc_err_count == 0, "Perangkat menerima 1 blok, CRC16 benar");
        check(mem.n_read - mem_r0 >= 16, "Minimal 16 kata dibaca dari memori lewat AHB");
        compare_mem_vs_dev(256, 17'h200, 64);
        check(bad == 0, "Isi function 1 kartu = isi memori AHB (64 byte)");

        // ============================================================
        $display("\n=== TES 5: Pindah ke bus 4-bit ===");
        send_cmd(6'd52, cmd52_arg(1, 0, 17'h07, 8'h82), RESP_SHORT, 1'b1);
        apb_write(PHY_SETTINGS, 1);                // PHY 4-bit
        check(ev[0] && dev.wide, "CCCR 0x07 = 0x82, perangkat dan PHY memakai 4-bit");

        // ============================================================
        $display("\n=== TES 6: CMD53 BACA block mode, 4 blok x 64 byte, bus 4-bit ===");
        for (i = 0; i < 256; i = i + 1) dev.fn1[12'h400 + i] = (i * 7 + 3) & 8'hFF;
        mem_w0 = mem.n_write;
        setup_b2m(MEM_BASE + 32'h800, 256);
        send_cmd_data(6'd53, cmd53_arg(0, 1, 1, 1, 17'h400, 9'd4), RESP_SHORT, 1'b1,
                      DATA_READ, 10'd64, 32'd4);
        wait_dma_done(B2M_DONE, done);
        check(ev[0] && !ev[1] && !ev[3], "CMD53 baca blok: response R5 benar");
        check(dev_ev[0] && !dev_ev[1] && !dev_ev[3], "Data 4 blok selesai tanpa error");
        check(done[0] && (mem.n_write - mem_w0 == 64), "DMA menulis 64 kata ke memori");
        compare_mem_vs_dev(512, 17'h400, 256);
        check(bad == 0, "Isi memori = isi kartu (256 byte, 4-bit)");

        // ============================================================
        $display("\n=== TES 7: CMD53 TULIS block mode, 4 blok x 64 byte, bus 4-bit ===");
        for (i = 0; i < 64; i = i + 1)
            mem.mem[768 + i] = {i[7:0] ^ 8'hC3, i[7:0], 8'h3C, ~i[7:0]};
        setup_m2b(MEM_BASE + 32'hC00, 256);
        send_cmd_data(6'd53, cmd53_arg(1, 1, 1, 1, 17'h600, 9'd4), RESP_SHORT, 1'b1,
                      DATA_WRITE, 10'd64, 32'd4);
        wait_dma_done(M2B_DONE, done);
        check(ev[0] && !ev[1] && !ev[3], "CMD53 tulis blok: response R5 benar");
        check(dev_ev[0] && !dev_ev[1] && !dev_ev[3], "Data tulis 4 blok selesai");
        check(dev.blk_rx_count == 5 && dev.dcrc_err_count == 0, "Perangkat menerima 4 blok baru, semua CRC16 benar");
        compare_mem_vs_dev(768, 17'h600, 256);
        check(bad == 0, "Isi kartu = isi memori (256 byte, 4-bit)");

        // ============================================================
        $display("\n=== TES 8: CMD53 BACA dengan memori AHB lambat (3 wait state) ===");
        mem.wait_states = 3;
        for (i = 0; i < 16; i = i + 1) mem.mem[i] = 32'h0;
        setup_b2m(MEM_BASE + 32'h000, 64);
        send_cmd_data(6'd53, cmd53_arg(0, 1, 0, 1, 17'h040, 9'd64), RESP_SHORT, 1'b1,
                      DATA_READ, 10'd64, 32'd1);
        wait_dma_done(B2M_DONE, done);
        mem.wait_states = 0;
        compare_mem_vs_dev(0, 17'h040, 64);
        check(dev_ev[0] && !dev_ev[1] && !dev_ev[3] && done[0] && bad == 0,
              "Transfer tetap benar walau memori lambat");

        // ============================================================
        $display("\n=== TES 9: Protokol AHB ===");
        check(mem.n_violation == 0, "Tidak ada pelanggaran HSIZE / perataan alamat");
        check(mem.n_err == 0, "Tidak ada respons ERROR dari memori");
        check(hnonsec == 1'b0 && hburst == 3'b000 && hmastlock == 1'b0,
              "HNONSEC = 0, HBURST = SINGLE, HMASTLOCK = 0");

        // ============================================================
        $display("\n=== TES 10: Register interrupt ===");
        apb_read(IP_ID, rd);
        check(rd == 32'h5D10_0100, "IP_ID = 0x5D100100 (register lokal di 0xF08 terbaca)");
        send_cmd(6'd52, cmd52_arg(1, 0, 17'h04, 8'h03), RESP_SHORT, 1'b1);   // IENM + IEN1
        check(dev.fn0[4] == 8'h03, "CCCR 0x04 = 0x03 (interrupt function 1 di kartu aktif)");
        apb_write(IRQ_CTRL, 1);
        apb_read(IRQ_CTRL, rd);
        check(rd[0] == 1'b1 && irq_sdio == 1'b0, "IRQ_CTRL enable = 1, belum ada interrupt");

        // ============================================================
        $display("\n=== TES 11: Interrupt di bus 4-bit saat idle + rutinitas driver ===");
        e0 = irq_edges;
        dev.int_pend1 = 1'b1;
        wait_irq(1'b1, 1000, wt);
        $display("[%0t ns] [TB] irq_sdio naik %0d clock setelah kartu menarik DAT1", $time, wt);
        check(irq_sdio == 1'b1 && wt < 100, "irq_sdio menyala cepat (< 100 clock)");
        apb_read(IRQ_STATUS, rd);
        check(rd[0] == 1'b1 && rd[1] == 1'b0 && rd[3] == 1'b1, "IRQ_STATUS: card_int = 1, DAT1 = 0, bus 4-bit");
        // driver: baca CCCR 0x05 untuk tahu function mana
        send_cmd(6'd52, cmd52_arg(0, 0, 17'h05, 8'h00), RESP_SHORT, 1'b1);
        check(r0[1] == 1'b1, "CMD52 baca CCCR 0x05: bit1 = 1 (sumber = function 1)");
        check(irq_sdio == 1'b1 && irq_edges == e0 + 1, "irq_sdio tidak berkedip selama CMD52 (tetap 1, naik 1 kali)");
        // driver: bersihkan sumber interrupt di function 1
        send_cmd(6'd52, cmd52_arg(1, 1, 17'h7F0, 8'h01), RESP_SHORT, 1'b1);
        wait_irq(1'b0, 1000, wt);
        check(irq_sdio == 1'b0 && dev.int_pend1 == 1'b0, "Setelah dibersihkan, irq_sdio padam");
        check(irq_edges == e0 + 1, "Tepat satu interrupt tercatat");

        // ============================================================
        $display("\n=== TES 12: Interrupt muncul di tengah transfer 4-bit ===");
        for (i = 0; i < 256; i = i + 1) dev.fn1[12'h100 + i] = (i * 13 + 1) & 8'hFF;
        for (i = 0; i < 64; i = i + 1) mem.mem[512 + i] = 32'h0;
        e0 = irq_edges; irq_while_busy = 0; b0 = busy_clks;
        setup_b2m(MEM_BASE + 32'h800, 256);
        fork
            send_cmd_data(6'd53, cmd53_arg(0, 1, 1, 1, 17'h100, 9'd4), RESP_SHORT, 1'b1,
                          DATA_READ, 10'd64, 32'd4);
            begin
                wait (dev.s_busy == 1'b1);
                repeat (400) @(posedge clk);        // di tengah blok data
                dev.int_pend1 = 1'b1;
                t_raise = $time;
                $display("[%0t ns] [TB] kartu menyalakan interrupt di tengah transfer", $time);
            end
        join
        wait_dma_done(B2M_DONE, done);
        compare_mem_vs_dev(512, 17'h100, 256);
        check(dev_ev[0] && !dev_ev[1] && !dev_ev[3] && bad == 0, "Transfer 4 blok tetap benar (DAT1 tidak rusak)");
        check(irq_while_busy == 0 && (busy_clks - b0) > 1000, "irq_sdio tidak menyala selama transfer (DAT1 = data)");
        wait_irq(1'b1, 2000, wt);
        check(irq_sdio == 1'b1 && irq_edges == e0 + 1, "Interrupt terdeteksi setelah transfer selesai");
        send_cmd(6'd52, cmd52_arg(1, 1, 17'h7F0, 8'h01), RESP_SHORT, 1'b1);
        wait_irq(1'b0, 1000, wt);
        check(irq_sdio == 1'b0, "Interrupt dibersihkan");

        // ============================================================
        $display("\n=== TES 13: Enable host = 0 ===");
        apb_write(IRQ_CTRL, 0);
        dev.int_pend1 = 1'b1;
        repeat (200) @(posedge clk);
        apb_read(IRQ_STATUS, rd);
        check(rd[0] == 1'b1 && irq_sdio == 1'b0, "Status card_int = 1, tetapi irq_sdio tetap 0");
        apb_write(IRQ_CTRL, 1);
        @(posedge clk);
        check(irq_sdio == 1'b1, "Begitu enable = 1, irq_sdio langsung menyala (level)");
        send_cmd(6'd52, cmd52_arg(1, 1, 17'h7F0, 8'h01), RESP_SHORT, 1'b1);
        wait_irq(1'b0, 1000, wt);

        // ============================================================
        $display("\n=== TES 14: Enable di kartu (CCCR 0x04) = 0 ===");
        send_cmd(6'd52, cmd52_arg(1, 0, 17'h04, 8'h00), RESP_SHORT, 1'b1);
        dev.int_pend1 = 1'b1;
        repeat (200) @(posedge clk);
        apb_read(IRQ_STATUS, rd);
        check(rd[0] == 1'b0 && irq_sdio == 1'b0, "Kartu tidak menarik DAT1, tidak ada interrupt");
        dev.int_pend1 = 1'b0;
        send_cmd(6'd52, cmd52_arg(1, 0, 17'h04, 8'h03), RESP_SHORT, 1'b1);

        // ============================================================
        $display("\n=== TES 15: Interrupt di bus 1-bit (langsung, walau sedang transfer) ===");
        send_cmd(6'd52, cmd52_arg(1, 0, 17'h07, 8'h80), RESP_SHORT, 1'b1);
        apb_write(PHY_SETTINGS, 0);
        for (i = 0; i < 16; i = i + 1) mem.mem[i] = 32'h0;
        e0 = irq_edges;
        setup_b2m(MEM_BASE + 32'h000, 64);
        fork
            send_cmd_data(6'd53, cmd53_arg(0, 1, 0, 1, 17'h080, 9'd64), RESP_SHORT, 1'b1,
                          DATA_READ, 10'd64, 32'd1);
            begin
                wait (dev.s_busy == 1'b1);
                repeat (400) @(posedge clk);
                dev.int_pend1 = 1'b1;
                wait_irq(1'b1, 200, wt);
                $display("[%0t ns] [TB] irq_sdio naik %0d clock setelah DAT1 turun (kartu mengirim data = %0d)",
                         $time, wt, dev.s_busy);
                check(irq_sdio == 1'b1 && dev.s_busy && wt < 100,
                      "Bus 1-bit: interrupt terlihat walau sedang transfer");
            end
        join
        wait_dma_done(B2M_DONE, done);
        compare_mem_vs_dev(0, 17'h080, 64);
        check(dev_ev[0] && !dev_ev[3] && bad == 0, "Data 1-bit tetap benar");
        send_cmd(6'd52, cmd52_arg(1, 1, 17'h7F0, 8'h01), RESP_SHORT, 1'b1);
        wait_irq(1'b0, 1000, wt);
        check(irq_sdio == 1'b0 && irq_edges == e0 + 1, "Interrupt dibersihkan, tepat 1 kali");

        $display("\n==============================================");
        $display(" HASIL: %0d LULUS, %0d GAGAL", n_pass, n_fail);
        $display("==============================================");
        $finish;
    end

    // pengaman agar simulasi tidak menggantung
    initial begin
        #200_000_000;
        $display("[TB] WAKTU HABIS, simulasi dihentikan");
        $display(" HASIL: %0d LULUS, %0d GAGAL (tidak selesai)", n_pass, n_fail + 1);
        $finish;
    end

endmodule
