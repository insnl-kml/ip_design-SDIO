// -----------------------------------------------------------------------------
// ahb_mem_model.v
// Model memori AHB-Lite slave untuk testbench (tidak untuk sintesis).
//   - DEPTH kata 32 bit, alamat byte dimulai dari BASE.
//   - WAIT_STATES: jumlah clock HREADY = 0 di setiap fase data.
//   - Alamat >= ERR_ADDR menjawab dengan HRESP = ERROR (2 clock, sesuai spek).
//   - Mencatat jumlah transfer dan pelanggaran protokol sederhana.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module ahb_mem_model #(
    parameter [31:0] BASE     = 32'h2000_0000,
    parameter integer DEPTH   = 1024,
    parameter [31:0] ERR_ADDR = 32'hFFFF_FFFF
)(
    input  wire        hclk,
    input  wire        hresetn,
    input  wire [31:0] haddr,
    input  wire [1:0]  htrans,
    input  wire        hwrite,
    input  wire [2:0]  hsize,
    input  wire [31:0] hwdata,
    output reg  [31:0] hrdata,
    output reg         hready,
    output reg         hresp
);
    reg [31:0] mem [0:DEPTH-1];
    integer    i;
    integer    wait_states = 0;   // bisa diubah testbench saat simulasi
    integer    n_write = 0, n_read = 0, n_err = 0, n_violation = 0;

    initial begin
        for (i = 0; i < DEPTH; i = i + 1) mem[i] = 32'h0;
        hready = 1'b1; hresp = 1'b0; hrdata = 32'h0;
    end

    // Informasi fase data yang sedang berjalan
    reg        dp_active = 1'b0;
    reg        dp_write  = 1'b0;
    reg        dp_err    = 1'b0;
    reg [31:0] dp_addr   = 32'd0;
    integer    dp_wait   = 0;

    wire [31:0] idx = (dp_addr - BASE) >> 2;

    always @(posedge hclk) begin
        if (!hresetn) begin
            dp_active <= 1'b0; hready <= 1'b1; hresp <= 1'b0;
        end else begin
            // ---- selesaikan fase data ----
            // (HREADY yang terlihat di satu clock adalah nilai yang diisi di
            //  tepi clock sebelumnya)
            if (dp_active) begin
                if (dp_err) begin
                    // clock kedua respons error: HREADY = 1, HRESP = 1
                    hready <= 1'b1; hresp <= 1'b1;
                    dp_active <= 1'b0; n_err <= n_err + 1;
                end else if (dp_wait < wait_states) begin
                    hready <= 1'b0; dp_wait <= dp_wait + 1;
                end else begin
                    hready <= 1'b1; hresp <= 1'b0;
                    if (dp_write) begin
                        mem[idx] <= hwdata; n_write <= n_write + 1;
                    end else begin
                        n_read <= n_read + 1;
                    end
                    dp_active <= 1'b0;
                end
            end else begin
                hready <= 1'b1; hresp <= 1'b0;
            end

            // ---- terima fase alamat baru (saat HREADY = 1) ----
            if (hready && htrans[1]) begin
                if (hsize != 3'b010)     n_violation <= n_violation + 1;
                if (haddr[1:0] != 2'b00) n_violation <= n_violation + 1;
                dp_active <= 1'b1;
                dp_write  <= hwrite;
                dp_addr   <= haddr;
                dp_err    <= (haddr >= ERR_ADDR) || (haddr < BASE) || (((haddr - BASE) >> 2) >= DEPTH);
                if ((haddr >= ERR_ADDR) || (haddr < BASE) || (((haddr - BASE) >> 2) >= DEPTH)) begin
                    hready <= 1'b0; hresp <= 1'b1;          // clock pertama respons error
                end else if (wait_states > 0) begin
                    hready <= 1'b0; dp_wait <= 1;
                end else begin
                    dp_wait <= 0;
                end
                if (!hwrite && haddr >= BASE && ((haddr - BASE) >> 2) < DEPTH)
                    hrdata <= mem[(haddr - BASE) >> 2];
            end
        end
    end
endmodule
