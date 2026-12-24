// -----------------------------------------------------------------------------
// tb_cosim.v
// Top ko-simulasi: program C (sdio_tests.c + driver) <-> RTL.
// Port APB dikendalikan dari C++ (cosim_main.cpp). Memori AHB dan kartu SDIO
// memakai model yang sama dengan testbench Verilog.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module tb_cosim (
    input  wire        clk,
    input  wire        rstn,
    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [11:0] paddr,
    input  wire [31:0] pwdata,
    output wire [31:0] prdata,
    output wire        pready,
    output wire        pslverr,
    output wire        irq,
    output wire        irq_sdio
);
    wire [31:0] haddr, hwdata, hrdata;
    wire [1:0]  htrans;
    wire        hwrite, hmastlock, hnonsec, hready, hresp;
    wire [2:0]  hsize, hburst;
    wire [3:0]  hprot;
    wire        sd_clk, sd_cmd_dir, sd_dat0_dir, sd_dat13_dir;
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

    ahb_mem_model #(.BASE(32'h2000_0000), .DEPTH(1024)) mem (
        .hclk(clk), .hresetn(rstn), .haddr(haddr), .htrans(htrans), .hwrite(hwrite),
        .hsize(hsize), .hwdata(hwdata), .hrdata(hrdata), .hready(hready), .hresp(hresp)
    );

    sdio_device_model #(.NCR(2), .BUSY_CLKS(8)) dev (
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat)
    );

    // ---- Akses dari C (seperti CPU membaca/menulis SRAM) ----
    export "DPI-C" function cosim_mem_rd;
    export "DPI-C" function cosim_mem_wr;
    export "DPI-C" function cosim_card_irq;
    export "DPI-C" function cosim_ahb_stats;

    function int cosim_mem_rd(input int idx);
        cosim_mem_rd = mem.mem[idx];
    endfunction

    function void cosim_mem_wr(input int idx, input int val);
        mem.mem[idx] = val;
    endfunction

    // "Kejadian di perangkat": sumber interrupt function 1 menyala
    function void cosim_card_irq(input int v);
        dev.int_pend1 = v[0];
    endfunction

    function void cosim_ahb_stats(output int nw, output int nr, output int nerr, output int nviol);
        nw = mem.n_write; nr = mem.n_read; nerr = mem.n_err; nviol = mem.n_violation;
    endfunction
endmodule
