// -----------------------------------------------------------------------------
// tb_apb2wb.v
// Unit test bridge APB -> Wishbone, tanpa LiteSDCard.
// Wishbone slave tiruan: 16 register, latensi ack bisa diatur, alamat 0xF
// menjawab dengan err.
// Bisa dijalankan di Icarus Verilog maupun Vivado xsim.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module tb_apb2wb;

    reg clk = 1'b0;
    always #5 clk = ~clk;
    reg presetn = 1'b0;

    // APB
    reg         psel = 1'b0, penable = 1'b0, pwrite = 1'b0;
    reg  [11:0] paddr = 12'd0;
    reg  [31:0] pwdata = 32'd0;
    reg  [3:0]  pstrb = 4'hF;
    wire [31:0] prdata;
    wire        pready, pslverr;

    // Wishbone
    wire [29:0] wb_adr;
    wire [31:0] wb_dat_w;
    wire [3:0]  wb_sel;
    wire        wb_cyc, wb_stb, wb_we;
    wire [2:0]  wb_cti;
    wire [1:0]  wb_bte;
    reg  [31:0] wb_dat_r = 32'd0;
    reg         wb_ack = 1'b0, wb_err = 1'b0;

    apb2wb #(.ADDR_W(12)) dut (
        .pclk(clk), .presetn(presetn),
        .psel(psel), .penable(penable), .pwrite(pwrite), .paddr(paddr),
        .pwdata(pwdata), .pstrb(pstrb), .prdata(prdata), .pready(pready),
        .pslverr(pslverr),
        .wb_adr(wb_adr), .wb_dat_w(wb_dat_w), .wb_sel(wb_sel), .wb_cyc(wb_cyc),
        .wb_stb(wb_stb), .wb_we(wb_we), .wb_cti(wb_cti), .wb_bte(wb_bte),
        .wb_dat_r(wb_dat_r), .wb_ack(wb_ack), .wb_err(wb_err)
    );

    // ---------------- Wishbone slave tiruan ----------------
    reg [31:0] mem [0:15];
    integer    latency = 1;          // jumlah clock sebelum ack
    integer    wait_cnt = 0;
    integer    n_wb_access = 0;      // jumlah transaksi Wishbone yang selesai
    integer    i;
    initial for (i = 0; i < 16; i = i + 1) mem[i] = 32'h0;

    always @(posedge clk) begin
        wb_ack <= 1'b0;
        wb_err <= 1'b0;
        if (wb_cyc && wb_stb && !wb_ack && !wb_err) begin
            if (wait_cnt >= latency) begin
                wait_cnt <= 0;
                n_wb_access <= n_wb_access + 1;
                if (wb_adr[3:0] == 4'hF) begin
                    wb_err <= 1'b1;
                end else begin
                    wb_ack <= 1'b1;
                    if (wb_we) begin
                        if (wb_sel[0]) mem[wb_adr[3:0]][7:0]   <= wb_dat_w[7:0];
                        if (wb_sel[1]) mem[wb_adr[3:0]][15:8]  <= wb_dat_w[15:8];
                        if (wb_sel[2]) mem[wb_adr[3:0]][23:16] <= wb_dat_w[23:16];
                        if (wb_sel[3]) mem[wb_adr[3:0]][31:24] <= wb_dat_w[31:24];
                    end else
                        wb_dat_r <= mem[wb_adr[3:0]];
                end
            end else
                wait_cnt <= wait_cnt + 1;
        end else
            wait_cnt <= 0;
    end

    // ---------------- APB master tiruan ----------------
    reg         last_err;
    reg  [31:0] last_rd;

    task apb_write(input [11:0] a, input [31:0] d, input [3:0] s);
        begin
            @(posedge clk);
            psel <= 1'b1; penable <= 1'b0; pwrite <= 1'b1;
            paddr <= a; pwdata <= d; pstrb <= s;
            @(posedge clk);
            penable <= 1'b1;
            @(posedge clk);
            while (!pready) @(posedge clk);
            last_err = pslverr;
            psel <= 1'b0; penable <= 1'b0;
        end
    endtask

    task apb_read(input [11:0] a);
        begin
            @(posedge clk);
            psel <= 1'b1; penable <= 1'b0; pwrite <= 1'b0; paddr <= a;
            @(posedge clk);
            penable <= 1'b1;
            @(posedge clk);
            while (!pready) @(posedge clk);
            last_rd  = prdata;
            last_err = pslverr;
            psel <= 1'b0; penable <= 1'b0;
        end
    endtask

    // Versi back-to-back: fase SETUP transaksi berikut langsung setelah
    // transaksi sebelumnya selesai, tanpa clock diam.
    task apb_read_b2b(input [11:0] a);
        begin
            psel <= 1'b1; penable <= 1'b0; pwrite <= 1'b0; paddr <= a;
            @(posedge clk);
            penable <= 1'b1;
            @(posedge clk);
            while (!pready) @(posedge clk);
            last_rd = prdata;
        end
    endtask

    // ---------------- Pencatat hasil ----------------
    integer n_pass = 0, n_fail = 0;
    task check(input cond, input [8*64-1:0] msg);
        begin
            if (cond) begin n_pass = n_pass + 1; $display("    LULUS : %0s", msg); end
            else      begin n_fail = n_fail + 1; $display("    GAGAL : %0s", msg); end
        end
    endtask

    integer lat, n_before;
    initial begin
        repeat (5) @(posedge clk);
        presetn <= 1'b1;

        for (lat = 0; lat <= 3; lat = lat + 1) begin
            latency = lat;
            $display("\n=== Latensi Wishbone = %0d clock ===", lat);
            n_before = n_wb_access;
            apb_write(12'h004, 32'hA5A5_0000 + lat, 4'hF);
            check(!last_err, "tulis tanpa error");
            check(mem[1] == 32'hA5A5_0000 + lat, "data tertulis di register kata 1 (byte 0x004)");
            apb_read(12'h004);
            check(last_rd == 32'hA5A5_0000 + lat && !last_err, "data terbaca kembali");
            check(n_wb_access == n_before + 2, "tepat 2 transaksi Wishbone (tidak ada akses ganda)");
        end

        $display("\n=== PSTRB: tulis hanya byte 1 ===");
        latency = 1;
        apb_write(12'h008, 32'hFFFF_FFFF, 4'hF);
        apb_write(12'h008, 32'h0000_1200, 4'b0010);
        check(mem[2] == 32'hFFFF_12FF, "hanya byte 1 yang berubah");

        $display("\n=== Wishbone error -> PSLVERR ===");
        apb_read(12'h03C);
        check(last_err == 1'b1, "PSLVERR = 1 saat Wishbone err");
        apb_read(12'h004);
        check(last_err == 1'b0, "transaksi berikutnya normal lagi");

        $display("\n=== Transaksi back-to-back ===");
        mem[3] = 32'h3333_3333; mem[4] = 32'h4444_4444;
        n_before = n_wb_access;
        @(posedge clk);
        apb_read_b2b(12'h00C);
        check(last_rd == 32'h3333_3333, "baca pertama benar");
        apb_read_b2b(12'h010);
        check(last_rd == 32'h4444_4444, "baca kedua benar");
        psel <= 1'b0; penable <= 1'b0;
        repeat (3) @(posedge clk);
        check(n_wb_access == n_before + 2, "tepat 2 transaksi Wishbone");

        $display("\n HASIL: %0d LULUS, %0d GAGAL\n", n_pass, n_fail);
        $finish;
    end

    initial begin #200000; $display("BATAS WAKTU"); $finish; end

endmodule
