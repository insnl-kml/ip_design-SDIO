// -----------------------------------------------------------------------------
// sdio_device_model.v
// Model perilaku perangkat SDIO sederhana, untuk testbench saja (tidak untuk
// sintesis).
//
// Perintah yang didukung:
//   CMD0  GO_IDLE_STATE      : tanpa response
//   CMD5  IO_SEND_OP_COND    : R4 (bit CRC diisi 1111111, sesuai spek)
//   CMD3  SEND_RELATIVE_ADDR : R6, memberi RCA
//   CMD7  SELECT_CARD        : R1b, lalu busy di DAT0
//   CMD52 IO_RW_DIRECT       : R5, baca/tulis 1 byte
//   CMD53 IO_RW_EXTENDED     : R5, lalu transfer data di DAT
//                              (byte mode dan block mode, alamat bertambah
//                               atau tetap, mode 1-bit dan 4-bit)
//   Perintah lain            : tidak dijawab (host timeout)
//
// Interrupt kartu (DAT1, aktif rendah, level):
//   - Testbench menyalakan sumber interrupt function 1 dengan int_pend1 = 1.
//   - DAT1 ditahan 0 jika CCCR 0x04 bit0 (IENM) dan bit1 (IEN1) = 1.
//   - CCCR 0x05 (read only) bit1 = int_pend1.
//   - Driver membersihkan interrupt dengan CMD52 tulis ke function 1 alamat 0x7F0.
//   - Bus 4-bit: DAT1 dilepas selama ada transfer data (sesuai spek).
//
// Ruang alamat:
//   Function 0 : fn0[0x000-0x1FF] = CCCR (0x00-0xFF) + FBR function 1 (0x100-0x1FF)
//   Function 1 : fn1[0x000-0x7FF] (2 KB)
//   Lebar bus  : CCCR 0x07 bit[1:0] = 2'b10 -> 4-bit, selain itu 1-bit
//   Block size : function 1 = FBR 0x110-0x111 (little endian), function 0 = CCCR 0x10-0x11
//
// Aturan waktu (SD default speed):
//   - Model MEMBACA jalur pada tepi NAIK clock SD.
//   - Model MENGENDALIKAN jalur pada tepi TURUN clock SD.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module sdio_device_model #(
    parameter integer NCR       = 2,          // jeda sebelum response
    parameter integer NAC       = 4,          // jeda response -> data baca
    parameter integer BLK_GAP   = 2,          // jeda antar blok data baca
    parameter integer BUSY_CLKS = 8,          // lama busy (CMD7 dan setelah tulis blok)
    parameter [15:0]  RCA       = 16'h0001,
    parameter [23:0]  IO_OCR    = 24'hFF8000,
    parameter [2:0]   NUM_FN    = 3'd1
)(
    input  wire       sd_clk,
    inout  wire       sd_cmd,
    inout  wire [3:0] sd_dat
);

    // ---------------------------------------------------------------------
    // Pin (tri-state). Pull-up dipasang di testbench.
    // ---------------------------------------------------------------------
    reg       cmd_oe  = 1'b0, cmd_out = 1'b1;
    reg       rbusy_oe = 1'b0;            // busy dari R1b (CMD7)
    reg [3:0] ds_oe   = 4'b0000;          // penggerak data/token/busy dari stream
    reg [3:0] ds_val  = 4'b1111;
    assign sd_cmd    = cmd_oe ? cmd_out : 1'bz;
    assign sd_dat[0] = rbusy_oe ? 1'b0 : (ds_oe[0] ? ds_val[0] : 1'bz);
    assign sd_dat[1] = ds_oe[1] ? ds_val[1] : (irq_drive ? 1'b0 : 1'bz);
    assign sd_dat[2] = ds_oe[2] ? ds_val[2] : 1'bz;
    assign sd_dat[3] = ds_oe[3] ? ds_val[3] : 1'bz;

    // ---------------------------------------------------------------------
    // CRC
    // ---------------------------------------------------------------------
    function [6:0] crc7_40;
        input [39:0] bits;
        integer i; reg [6:0] c; reg fb;
        begin
            c = 7'd0;
            for (i = 39; i >= 0; i = i - 1) begin
                fb = c[6] ^ bits[i];
                c  = {c[5:0], 1'b0};
                if (fb) c = c ^ 7'h09;
            end
            crc7_40 = c;
        end
    endfunction

    function [15:0] crc16_step;           // x^16 + x^12 + x^5 + 1
        input [15:0] c;
        input        b;
        reg fb;
        begin
            fb = c[15] ^ b;
            crc16_step = {c[14:0], 1'b0} ^ (fb ? 16'h1021 : 16'h0000);
        end
    endfunction

    // ---------------------------------------------------------------------
    // Memori perangkat
    // ---------------------------------------------------------------------
    reg [7:0] fn0 [0:511];
    reg [7:0] fn1 [0:2047];
    integer k;
    initial begin
        for (k = 0; k < 512;  k = k + 1) fn0[k] = 8'h00;
        for (k = 0; k < 2048; k = k + 1) fn1[k] = k[7:0] ^ 8'h5A;   // pola awal
        fn0[9'h000] = 8'h43;   // CCCR/SDIO revision (contoh)
        fn0[9'h001] = 8'h03;   // SD spec revision (contoh)
        fn0[9'h008] = 8'h02;   // card capability: SMB = 1 (block mode didukung)
    end

    wire wide = (fn0[9'h007][1:0] == 2'b10);

    // ---- interrupt ----
    reg  int_pend1 = 1'b0;
    wire int_line  = fn0[9'h004][0] & fn0[9'h004][1] & int_pend1;
    wire xfer_busy;                      // diisi di bawah
    wire irq_drive = int_line & (~wide | ~xfer_busy);
    integer int_clear_count = 0;

    function [7:0] mem_rd;
        input [2:0]  fn;
        input [16:0] a;
        begin
            if (fn == 3'd0 && a == 17'h005) mem_rd = {6'd0, int_pend1, 1'b0};
            else if (fn == 3'd0) mem_rd = (a < 512)  ? fn0[a[8:0]]  : 8'h00;
            else if (fn == 3'd1) mem_rd = (a < 2048) ? fn1[a[10:0]] : 8'h00;
            else                 mem_rd = 8'h00;
        end
    endfunction

    task mem_wr;
        input [2:0]  fn;
        input [16:0] a;
        input [7:0]  d;
        begin
            if (fn == 3'd1 && a == 17'h7F0) begin
                int_pend1 = 1'b0;                  // register "clear interrupt" function 1
                int_clear_count = int_clear_count + 1;
            end else if (fn == 3'd0 && a == 17'h005) ;   // CCCR 0x05 read only
            else if (fn == 3'd0 && a < 512)  fn0[a[8:0]]  = d;
            else if (fn == 3'd1 && a < 2048) fn1[a[10:0]] = d;
        end
    endtask

    // ---------------------------------------------------------------------
    // Status untuk diperiksa testbench
    // ---------------------------------------------------------------------
    reg        selected      = 1'b0;
    reg [15:0] current_rca   = 16'h0000;
    integer    cmd_rx_count  = 0;
    integer    crc_err_count = 0;     // CRC7 perintah salah
    integer    busy_count    = 0;     // busy R1b selesai
    integer    blk_tx_count  = 0;     // blok data terkirim ke host
    integer    blk_rx_count  = 0;     // blok data diterima dari host
    integer    dcrc_err_count = 0;    // CRC16 data dari host salah
    reg [5:0]  last_idx      = 6'd0;
    reg [31:0] last_arg      = 32'd0;
    time       busy_release_time = 0;

    // ---------------------------------------------------------------------
    // Stream keluaran DAT: setiap entri = {oe[3:0], val[3:0]} untuk 1 clock
    // Dipakai untuk data baca dan token + busy setelah tulis.
    // ---------------------------------------------------------------------
    localparam integer SMAX = 20000;
    reg [7:0] stream [0:SMAX-1];
    integer   s_len  = 0;
    integer   s_pos  = 0;
    reg       s_req  = 1'b0;      // toggle: stream baru siap
    reg       s_ack  = 1'b0;
    reg       s_busy = 1'b0;      // stream sedang dikirim

    task s_push;
        input [3:0] oe;
        input [3:0] val;
        begin
            if (s_len < SMAX) begin stream[s_len] = {oe, val}; s_len = s_len + 1; end
        end
    endtask

    // Susun satu blok data baca: start, data, CRC16 per jalur, end
    task s_push_block;
        input [2:0]  fn;
        input [16:0] addr0;
        input        incr;
        input integer nbytes;
        integer b, i, ln;
        reg [7:0]  d;
        reg [15:0] c0, c1, c2, c3;
        reg [16:0] a;
        begin
            c0 = 0; c1 = 0; c2 = 0; c3 = 0;
            if (wide) begin
                s_push(4'b1111, 4'b0000);                          // start bit
                for (b = 0; b < nbytes; b = b + 1) begin
                    a = incr ? addr0 + b : addr0;
                    d = mem_rd(fn, a);
                    s_push(4'b1111, d[7:4]);
                    c3 = crc16_step(c3, d[7]); c2 = crc16_step(c2, d[6]);
                    c1 = crc16_step(c1, d[5]); c0 = crc16_step(c0, d[4]);
                    s_push(4'b1111, d[3:0]);
                    c3 = crc16_step(c3, d[3]); c2 = crc16_step(c2, d[2]);
                    c1 = crc16_step(c1, d[1]); c0 = crc16_step(c0, d[0]);
                end
                for (i = 15; i >= 0; i = i - 1)
                    s_push(4'b1111, {c3[i], c2[i], c1[i], c0[i]});
                s_push(4'b1111, 4'b1111);                          // end bit
            end else begin
                s_push(4'b0001, 4'b1110);                          // start bit di DAT0
                for (b = 0; b < nbytes; b = b + 1) begin
                    a = incr ? addr0 + b : addr0;
                    d = mem_rd(fn, a);
                    for (i = 7; i >= 0; i = i - 1) begin
                        s_push(4'b0001, {3'b111, d[i]});
                        c0 = crc16_step(c0, d[i]);
                    end
                end
                for (i = 15; i >= 0; i = i - 1)
                    s_push(4'b0001, {3'b111, c0[i]});
                s_push(4'b0001, 4'b1111);                          // end bit
            end
        end
    endtask

    // ---------------------------------------------------------------------
    // Penerima perintah (tepi NAIK)
    // ---------------------------------------------------------------------
    reg        prev_cmd = 1'b0;
    reg [47:0] rx_sh   = 48'd0;
    integer    rx_cnt  = 0;
    reg        rx_busy = 1'b0;

    reg        tx_req = 1'b0;           // toggle: response siap dikirim
    reg [47:0] tx_frame = 48'd0;
    reg        tx_with_busy = 1'b0;
    reg        tx_active;
    initial tx_active = 1'b0;

    // Transfer CMD53 yang tertunda
    reg        rd_req = 1'b0;           // toggle: data baca siap dikirim
    reg        rd_ack = 1'b0;
    reg        xf_wr_armed   = 1'b0;    // siap menerima data tulis
    assign xfer_busy = s_busy | xf_wr_armed | (rd_req != rd_ack);
    reg [2:0]  xf_fn;
    reg [16:0] xf_addr;
    reg        xf_incr;
    integer    xf_nbytes, xf_nblocks, xf_blk;

    reg [5:0]  idx;
    reg [31:0] arg;
    reg [7:0]  r5_flags, r5_data;
    reg [6:0]  crc_calc;
    integer    blksz, nb, bc, blk;

    always @(posedge sd_clk) begin
        prev_cmd <= sd_cmd;
        if (!tx_active && !cmd_oe) begin
            if (!rx_busy) begin
                if (sd_cmd === 1'b0 && prev_cmd === 1'b1) begin
                    rx_busy <= 1'b1;
                    rx_sh   <= 48'd0;
                    rx_cnt  <= 1;
                end
            end else begin
                rx_sh  <= {rx_sh[46:0], (sd_cmd === 1'b1)};
                rx_cnt <= rx_cnt + 1;
                if (rx_cnt == 47) begin
                    rx_busy <= 1'b0;
                    process_cmd({rx_sh[46:0], (sd_cmd === 1'b1)});
                end
            end
        end
    end

    task process_cmd;
        input [47:0] f;
        begin
            idx      = f[45:40];
            arg      = f[39:8];
            crc_calc = crc7_40(f[47:8]);
            cmd_rx_count = cmd_rx_count + 1;
            last_idx = idx;
            last_arg = arg;

            if (f[46] !== 1'b1 || f[0] !== 1'b1 || crc_calc !== f[7:1]) begin
                crc_err_count = crc_err_count + 1;
                $display("[%0t ns] [SDIO] CMD%0d arg=0x%08h DITOLAK: CRC/format salah",
                         $time, idx, arg);
            end else begin
                $display("[%0t ns] [SDIO] CMD%0d diterima, arg=0x%08h", $time, idx, arg);
                case (idx)
                    6'd0: begin
                        selected = 1'b0; current_rca = 16'h0000;
                    end
                    6'd5: begin
                        send_resp({1'b0, 1'b0, 6'b111111,
                                   1'b1, NUM_FN, 1'b0, 2'b00, 1'b0,
                                   IO_OCR, 7'b1111111, 1'b1}, 1'b0);
                    end
                    6'd3: begin
                        current_rca = RCA;
                        send_resp(make_resp(6'd3, {RCA, 16'h0000}), 1'b0);
                    end
                    6'd7: begin
                        selected = (arg[31:16] == current_rca) && (current_rca != 16'h0000);
                        send_resp(make_resp(6'd7, 32'h0000_0000), 1'b1);
                    end
                    6'd52: begin
                        // [31] R/W [30:28] fn [27] RAW [25:9] alamat [7:0] data
                        r5_flags = selected ? 8'h10 : 8'h00;
                        if (arg[30:28] > 3'd1) begin
                            r5_flags = r5_flags | 8'h02;      // FUNCTION_NUMBER error
                            r5_data  = 8'h00;
                        end else if (arg[31]) begin
                            mem_wr(arg[30:28], arg[25:9], arg[7:0]);
                            r5_data = arg[27] ? mem_rd(arg[30:28], arg[25:9]) : arg[7:0];
                        end else begin
                            r5_data = mem_rd(arg[30:28], arg[25:9]);
                        end
                        send_resp(make_resp(6'd52, {16'h0000, r5_flags, r5_data}), 1'b0);
                    end
                    6'd53: begin
                        // [31] R/W [30:28] fn [27] block mode [26] OP (1 = alamat naik)
                        // [25:9] alamat [8:0] jumlah byte / jumlah blok
                        bc = arg[8:0];
                        if (arg[27]) begin
                            blksz = (arg[30:28] == 3'd0) ? {fn0[9'h011], fn0[9'h010]}
                                                         : {fn0[9'h111], fn0[9'h110]};
                            nb = bc;
                        end else begin
                            blksz = (bc == 0) ? 512 : bc;
                            nb = 1;
                        end
                        r5_flags = 8'h20;                    // IO_CURRENT_STATE = TRN
                        if (arg[30:28] > 3'd1 || nb == 0 || blksz == 0) begin
                            r5_flags = 8'h11;                // OUT_OF_RANGE, tidak ada transfer
                            send_resp(make_resp(6'd53, {16'h0000, r5_flags, 8'h00}), 1'b0);
                        end else begin
                            xf_fn      = arg[30:28];
                            xf_addr    = arg[25:9];
                            xf_incr    = arg[26];
                            xf_nbytes  = blksz;
                            xf_nblocks = nb;
                            xf_blk     = 0;
                            $display("[%0t ns] [SDIO]   CMD53 %s fn%0d alamat 0x%05h, %0d blok x %0d byte, %s, bus %0d-bit",
                                     $time, arg[31] ? "TULIS" : "BACA", xf_fn, xf_addr, nb, blksz,
                                     xf_incr ? "alamat naik" : "alamat tetap", wide ? 4 : 1);
                            send_resp(make_resp(6'd53, {16'h0000, r5_flags, 8'h00}), 1'b0);
                            if (arg[31]) begin
                                xf_wr_armed = 1'b1;
                            end else begin
                                // susun seluruh stream data baca sekarang
                                s_len = 0;
                                for (k = 0; k < NAC; k = k + 1) s_push(4'b0000, 4'b1111);
                                for (blk = 0; blk < nb; blk = blk + 1) begin
                                    s_push_block(xf_fn, xf_incr ? xf_addr + blk*blksz : xf_addr,
                                                 xf_incr, blksz);
                                    for (k = 0; k < BLK_GAP; k = k + 1) s_push(4'b0000, 4'b1111);
                                end
                                blk_tx_count = blk_tx_count + nb;
                                rd_req = ~rd_req;
                            end
                        end
                    end
                    default: begin
                        $display("[%0t ns] [SDIO] CMD%0d tidak didukung model, tidak dijawab",
                                 $time, idx);
                    end
                endcase
            end
        end
    endtask

    function [47:0] make_resp;
        input [5:0]  index;
        input [31:0] body;
        reg   [39:0] head;
        begin
            head      = {2'b00, index, body};
            make_resp = {head, crc7_40(head), 1'b1};
        end
    endfunction

    task send_resp;
        input [47:0] frame;
        input        with_busy;
        begin
            tx_frame = frame; tx_with_busy = with_busy; tx_req = ~tx_req;
        end
    endtask

    // ---------------------------------------------------------------------
    // Pengirim response di CMD (tepi TURUN)
    // ---------------------------------------------------------------------
    reg        tx_ack = 1'b0;
    integer    tx_phase = 0, tx_cnt = 0;
    reg [47:0] tx_sh = 48'd0;

    always @(negedge sd_clk) begin
        case (tx_phase)
            0: if (tx_req != tx_ack) begin
                   tx_ack <= tx_req; tx_active <= 1'b1;
                   tx_sh <= tx_frame; tx_cnt <= 1; tx_phase <= 1;
               end
            1: if (tx_cnt >= NCR) begin
                   cmd_oe <= 1'b1; cmd_out <= tx_sh[47];
                   tx_sh <= {tx_sh[46:0], 1'b1}; tx_cnt <= 1; tx_phase <= 2;
               end else tx_cnt <= tx_cnt + 1;
            2: if (tx_cnt == 48) begin
                   cmd_oe <= 1'b0; cmd_out <= 1'b1;
                   if (tx_with_busy) begin
                       rbusy_oe <= 1'b1; tx_cnt <= 1; tx_phase <= 4;
                   end else begin
                       tx_active <= 1'b0; tx_phase <= 0;
                   end
               end else begin
                   cmd_out <= tx_sh[47]; tx_sh <= {tx_sh[46:0], 1'b1}; tx_cnt <= tx_cnt + 1;
               end
            4: if (tx_cnt >= BUSY_CLKS) begin
                   rbusy_oe <= 1'b0; busy_count <= busy_count + 1;
                   busy_release_time <= $time;
                   tx_active <= 1'b0; tx_phase <= 0;
               end else tx_cnt <= tx_cnt + 1;
            default: tx_phase <= 0;
        endcase
    end

    // ---------------------------------------------------------------------
    // Pengirim stream DAT (tepi TURUN): mulai setelah response selesai
    // ---------------------------------------------------------------------
    always @(negedge sd_clk) begin
        if (!s_busy) begin
            ds_oe <= 4'b0000; ds_val <= 4'b1111;
            if (((rd_req != rd_ack) && !tx_active && tx_phase == 0 && tx_req == tx_ack) ||
                (s_req != s_ack)) begin
                rd_ack <= rd_req;
                s_ack  <= s_req;
                s_busy <= 1'b1;
                s_pos  <= 1;
                ds_oe  <= stream[0][7:4];
                ds_val <= stream[0][3:0];
            end
        end else begin
            if (s_pos >= s_len) begin
                ds_oe <= 4'b0000; ds_val <= 4'b1111; s_busy <= 1'b0;
            end else begin
                ds_oe  <= stream[s_pos][7:4];
                ds_val <= stream[s_pos][3:0];
                s_pos  <= s_pos + 1;
            end
        end
    end

    // ---------------------------------------------------------------------
    // Penerima data tulis (tepi NAIK)
    // ---------------------------------------------------------------------
    localparam integer RMAX = 2048 * 2 + 64;
    reg [3:0] rbuf [0:RMAX-1];
    integer   r_state = 0;      // 0 tunggu start, 1 terima
    integer   r_cnt = 0, r_need = 0;
    integer   b, i;
    reg [7:0]  d;
    reg [15:0] c0, c1, c2, c3, g0, g1, g2, g3;
    reg        crc_ok;
    reg [3:0]  dat_now;

    always @(posedge sd_clk) begin
        dat_now = {(sd_dat[3] !== 1'b0), (sd_dat[2] !== 1'b0), (sd_dat[1] !== 1'b0), (sd_dat[0] !== 1'b0)};
        if (xf_wr_armed && !s_busy && !tx_active && (s_req == s_ack)) begin
            case (r_state)
                0: if (wide ? (dat_now == 4'b0000) : (dat_now[0] == 1'b0)) begin
                       r_state = 1; r_cnt = 0;
                       r_need  = (wide ? 2 * xf_nbytes : 8 * xf_nbytes) + 16 + 1;
                   end
                1: begin
                       rbuf[r_cnt] = dat_now;
                       r_cnt = r_cnt + 1;
                       if (r_cnt == r_need) begin
                           finish_rx_block;
                           r_state = 0;
                       end
                   end
            endcase
        end
    end

    task finish_rx_block;
        integer base, nd;
        begin
            c0 = 0; c1 = 0; c2 = 0; c3 = 0; g0 = 0; g1 = 0; g2 = 0; g3 = 0;
            base = xf_incr ? xf_addr + xf_blk * xf_nbytes : xf_addr;
            if (wide) begin
                nd = 2 * xf_nbytes;
                for (b = 0; b < xf_nbytes; b = b + 1) begin
                    d = {rbuf[2*b], rbuf[2*b+1]};
                    c3 = crc16_step(c3, d[7]); c2 = crc16_step(c2, d[6]);
                    c1 = crc16_step(c1, d[5]); c0 = crc16_step(c0, d[4]);
                    c3 = crc16_step(c3, d[3]); c2 = crc16_step(c2, d[2]);
                    c1 = crc16_step(c1, d[1]); c0 = crc16_step(c0, d[0]);
                    mem_wr(xf_fn, xf_incr ? base + b : base, d);
                end
                for (i = 0; i < 16; i = i + 1) begin
                    g3 = {g3[14:0], rbuf[nd+i][3]}; g2 = {g2[14:0], rbuf[nd+i][2]};
                    g1 = {g1[14:0], rbuf[nd+i][1]}; g0 = {g0[14:0], rbuf[nd+i][0]};
                end
                crc_ok = (c0 == g0) && (c1 == g1) && (c2 == g2) && (c3 == g3) &&
                         (rbuf[nd+16] == 4'b1111);
            end else begin
                nd = 8 * xf_nbytes;
                for (b = 0; b < xf_nbytes; b = b + 1) begin
                    for (i = 0; i < 8; i = i + 1) begin
                        d = {d[6:0], rbuf[8*b+i][0]};
                        c0 = crc16_step(c0, rbuf[8*b+i][0]);
                    end
                    mem_wr(xf_fn, xf_incr ? base + b : base, d);
                end
                for (i = 0; i < 16; i = i + 1) g0 = {g0[14:0], rbuf[nd+i][0]};
                crc_ok = (c0 == g0) && (rbuf[nd+16][0] == 1'b1);
            end

            blk_rx_count = blk_rx_count + 1;
            if (!crc_ok) dcrc_err_count = dcrc_err_count + 1;
            $display("[%0t ns] [SDIO]   blok tulis %0d/%0d diterima (%0d byte), CRC16 %s",
                     $time, xf_blk + 1, xf_nblocks, xf_nbytes, crc_ok ? "benar" : "SALAH");

            // Token status di DAT0: 2 clock jeda, start 0, status, end 1, lalu busy
            s_len = 0;
            s_push(4'b0000, 4'b1111);
            s_push(4'b0000, 4'b1111);
            s_push(4'b0001, 4'b1110);                         // start
            if (crc_ok) begin                                 // 010 = diterima
                s_push(4'b0001, 4'b1110); s_push(4'b0001, 4'b1111); s_push(4'b0001, 4'b1110);
            end else begin                                    // 101 = CRC error
                s_push(4'b0001, 4'b1111); s_push(4'b0001, 4'b1110); s_push(4'b0001, 4'b1111);
            end
            s_push(4'b0001, 4'b1111);                         // end
            for (i = 0; i < BUSY_CLKS; i = i + 1) s_push(4'b0001, 4'b1110);   // busy
            s_req = ~s_req;

            xf_blk = xf_blk + 1;
            if (xf_blk >= xf_nblocks) xf_wr_armed = 1'b0;
        end
    endtask

endmodule
