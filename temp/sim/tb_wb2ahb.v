// -----------------------------------------------------------------------------
// tb_wb2ahb.v
// Unit test bridge Wishbone -> AHB-Lite, tanpa LiteSDCard.
// Bisa dijalankan di Icarus Verilog maupun Vivado xsim.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module tb_wb2ahb;
    reg clk = 1'b0;
    always #5 clk = ~clk;
    reg rstn = 1'b0;

    reg  [29:0] wb_adr = 30'd0;
    reg  [31:0] wb_dat_w = 32'd0;
    reg         wb_cyc = 1'b0, wb_stb = 1'b0, wb_we = 1'b0;
    wire [31:0] wb_dat_r;
    wire        wb_ack, wb_err;

    wire [31:0] haddr, hwdata, hrdata;
    wire [1:0]  htrans;
    wire [2:0]  hsize, hburst;
    wire [3:0]  hprot;
    wire        hwrite, hmastlock, hnonsec, hready, hresp;

    wb2ahb dut (
        .hclk(clk), .hresetn(rstn),
        .wb_adr(wb_adr), .wb_dat_w(wb_dat_w), .wb_sel(4'hF), .wb_cyc(wb_cyc),
        .wb_stb(wb_stb), .wb_we(wb_we), .wb_cti(3'b000), .wb_bte(2'b00),
        .wb_dat_r(wb_dat_r), .wb_ack(wb_ack), .wb_err(wb_err),
        .haddr(haddr), .htrans(htrans), .hwrite(hwrite), .hsize(hsize),
        .hburst(hburst), .hprot(hprot), .hmastlock(hmastlock), .hnonsec(hnonsec),
        .hwdata(hwdata), .hrdata(hrdata), .hready(hready), .hresp(hresp)
    );

    ahb_mem_model #(.BASE(32'h2000_0000), .DEPTH(256), .ERR_ADDR(32'h2000_0300)) mem (
        .hclk(clk), .hresetn(rstn), .haddr(haddr), .htrans(htrans), .hwrite(hwrite),
        .hsize(hsize), .hwdata(hwdata), .hrdata(hrdata), .hready(hready), .hresp(hresp)
    );

    // Pemeriksa aturan AHB: selama fase alamat ditahan (HREADY = 0),
    // HADDR, HTRANS dan HWRITE tidak boleh berubah.
    reg [31:0] p_addr; reg [1:0] p_trans; reg p_write; reg p_hold = 1'b0;
    integer n_rule = 0;
    always @(posedge clk) begin
        if (p_hold && (haddr !== p_addr || htrans !== p_trans || hwrite !== p_write))
            n_rule = n_rule + 1;
        p_hold  <= htrans[1] && !hready;
        p_addr  <= haddr; p_trans <= htrans; p_write <= hwrite;
    end

    reg [31:0] rd; reg err;
    task wb_xfer(input we, input [31:0] byte_addr, input [31:0] wd);
        begin
            @(posedge clk);
            wb_adr <= byte_addr[31:2]; wb_dat_w <= wd; wb_we <= we;
            wb_cyc <= 1'b1; wb_stb <= 1'b1;
            @(posedge clk);
            while (!(wb_ack || wb_err)) @(posedge clk);
            rd = wb_dat_r; err = wb_err;
            wb_cyc <= 1'b0; wb_stb <= 1'b0; wb_we <= 1'b0;
        end
    endtask

    // Gaya master LiteX: stb tetap 1 dan langsung ganti alamat setelah ack
    task wb_burst_like(input [31:0] base, input integer n);
        integer k;
        begin
            @(posedge clk);
            wb_cyc <= 1'b1; wb_stb <= 1'b1; wb_we <= 1'b1;
            wb_adr <= base[31:2]; wb_dat_w <= 32'hC0DE_0000;
            for (k = 0; k < n; k = k + 1) begin
                @(posedge clk);
                while (!wb_ack) @(posedge clk);
                wb_adr   <= base[31:2] + k + 1;
                wb_dat_w <= 32'hC0DE_0000 + k + 1;
            end
            wb_cyc <= 1'b0; wb_stb <= 1'b0; wb_we <= 1'b0;
        end
    endtask

    integer n_pass = 0, n_fail = 0;
    task check(input cond, input [8*64-1:0] msg);
        begin
            if (cond) begin n_pass = n_pass + 1; $display("    LULUS : %0s", msg); end
            else      begin n_fail = n_fail + 1; $display("    GAGAL : %0s", msg); end
        end
    endtask

    integer ws, k, ok, w0;
    initial begin
        repeat (5) @(posedge clk);
        rstn <= 1'b1;
        for (ws = 0; ws <= 3; ws = ws + 1) begin
            mem.wait_states = ws;
            $display("\n=== Wait state AHB = %0d ===", ws);
            wb_xfer(1'b1, 32'h2000_0010 + 4*ws, 32'h1234_5600 + ws);
            check(!err && mem.mem[4 + ws] == 32'h1234_5600 + ws, "tulis sampai ke memori");
            wb_xfer(1'b0, 32'h2000_0010 + 4*ws, 32'h0);
            check(!err && rd == 32'h1234_5600 + ws, "baca kembali benar");
        end

        $display("\n=== Area error -> wb_err ===");
        mem.wait_states = 0;
        wb_xfer(1'b0, 32'h2000_0300, 32'h0);
        check(err == 1'b1, "HRESP = ERROR diteruskan sebagai wb_err");
        wb_xfer(1'b0, 32'h2000_0010, 32'h0);
        check(!err, "transaksi berikutnya normal lagi");

        $display("\n=== Transfer beruntun gaya DMA LiteX (16 kata, wait state 1) ===");
        mem.wait_states = 1;
        w0 = mem.n_write;
        wb_burst_like(32'h2000_0100, 16);
        repeat (5) @(posedge clk);
        ok = 1;
        for (k = 0; k < 16; k = k + 1) if (mem.mem[64 + k] !== 32'hC0DE_0000 + k) ok = 0;
        check(ok, "16 kata tertulis berurutan dan benar");
        check(mem.n_write - w0 == 16, "tepat 16 transfer AHB (tidak ada tulis ganda)");

        $display("\n=== Aturan protokol ===");
        check(n_rule == 0, "HADDR/HTRANS/HWRITE stabil saat HREADY = 0");
        check(mem.n_violation == 0, "HSIZE = word dan alamat sejajar 4 byte");
        check(hburst == 3'b000 && hmastlock == 1'b0, "HBURST = SINGLE, HMASTLOCK = 0");

        $display("\n HASIL: %0d LULUS, %0d GAGAL\n", n_pass, n_fail);
        $finish;
    end
    initial begin #200000; $display("BATAS WAKTU"); $finish; end
endmodule
