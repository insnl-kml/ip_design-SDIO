# IP SDIO Host untuk Arm SSE-200

Paket ini berisi IP SDIO host berbasis LiteSDCard yang sudah dibungkus
untuk SSE-200:

- **Register:** lewat APB slave.
- **DMA:** lewat AHB master.
- **TrustZone:** tidak dipakai (HNONSEC = 0).

```
           SSE-200
  CPU ──APB──► ┌──────────────────────────── sdio_sse200_top ───────────────────────────┐
               │  apb2wb ──Wishbone──► litesdcard_core ──Wishbone──► wb2ahb             │──AHB──► memori
               │                         │      │                                      │
               │                  irq   │   CLK, CMD, DAT[3:0]                         │
               │       sdio_card_irq ◄──┘ DAT1 ──► irq_sdio                            │
               └─────────────────────────┼──────┼──────────────────────────────────────┘
                                         ▼      ▼
                                   ke NVIC   kartu / modul SDIO
```

`litesdcard_core.v` hanya ditambah **3 port output** (8 baris, ditandai
`Tambahan proyek SDIO`). Port-port itu mengeluarkan nilai DAT1, status
sibuk, dan lebar bus untuk deteksi interrupt. Logika aslinya tidak diubah.

## Isi folder

| File | Fungsi |
|---|---|
| `rtl/sdio_sse200_top.v` | **Top-level IP.** Ini yang disambungkan ke SSE-200 |
| `rtl/apb2wb.v` | Jembatan APB slave → Wishbone master (jalur register) |
| `rtl/wb2ahb.v` | Jembatan Wishbone slave → AHB-Lite master (jalur DMA) |
| `rtl/sdio_card_irq.v` | Deteksi interrupt kartu lewat DAT1 + register 0xF00–0xF08 |
| `rtl/litesdcard_core.v` | Core LiteSDCard asli (hasil generate LiteX) |
| `sim/tb_sdio_system.v` | **Tes sistem lengkap**: APB + AHB + perangkat SDIO, termasuk CMD53 |
| `sim/tb_apb_sdio.v` | Tes perintah SDIO (CMD0/5/3/7/52) lewat APB |
| `sim/tb_apb2wb.v` | Tes unit jembatan APB |
| `sim/tb_wb2ahb.v` | Tes unit jembatan AHB |
| `sim/sdio_device_model.v` | Perangkat SDIO tiruan: CMD0/3/5/7/52/53, bus 1-bit dan 4-bit, CRC16, interrupt DAT1 |
| `sim/ahb_mem_model.v` | Memori AHB tiruan, dengan wait state dan respons error |
| `sim/iobuf_model.v` | Pengganti IOBUF Xilinx, **hanya** untuk simulator non-Vivado |
| `run_verilator.sh` | Skrip menjalankan tes dengan Verilator |
| `sim/tb_sdio_postsynth.v` | Tes sistem versi post-synthesis (untuk Vivado xsim) |
| `sw/` | **Driver C dan program tes Cortex-M33** + ko-simulasi C melawan RTL (lihat `sw/README.md`) |

## Hasil simulasi

| Testbench | Simulator | Hasil |
|---|---|---|
| `tb_apb2wb` | Icarus | 22 lulus, 0 gagal |
| `tb_wb2ahb` | Icarus | 15 lulus, 0 gagal |
| `tb_apb_sdio` | Verilator 5.020 | 32 lulus, 0 gagal |
| `tb_sdio_system` | Verilator 5.020 | 47 lulus, 0 gagal |
| `tb_sdio_postsynth` | **Vivado 2023.1 xsim, post-synthesis** | 47 lulus, 0 gagal (sabotase CRC16: 38/9, sesuai prediksi) |
| `sw/cosim` (program C) | Verilator 5.020 | TEST PASSED, 20/20 jeda acak, 64/64 posisi awal |

Isi `tb_sdio_system` (tes yang paling penting):

1. Inisialisasi kartu dengan CMD0, CMD5, CMD3, dan CMD7.
2. CMD52: set CD disable dan block size function 1 = 64 byte.
3. CMD53 baca 64 byte (bus 1-bit). Data mengalir kartu → DMA → AHB → memori, lalu isinya dicocokkan.
4. CMD53 tulis 64 byte (bus 1-bit). Data mengalir memori → AHB → DMA → kartu. CRC16 diperiksa di kartu.
5. Pindah ke bus 4-bit, di CCCR 0x07 dan di register PHY.
6. CMD53 baca block mode 4 × 64 byte (bus 4-bit).
7. CMD53 tulis block mode 4 × 64 byte (bus 4-bit).
8. CMD53 baca dengan memori AHB lambat (3 wait state).
9. Pemeriksaan protokol AHB: HSIZE word, alamat rata 4, tidak ada ERROR, HNONSEC = 0.
10. Register interrupt: IP_ID, enable di kartu (CCCR 0x04), dan enable di host.
11. Interrupt DAT1 di bus 4-bit saat idle. Driver membaca CCCR 0x05 lalu membersihkan sumbernya; `irq_sdio` tidak berkedip.
12. Interrupt muncul di tengah transfer 4-bit. Interrupt ditunda sampai transfer selesai, dan data tetap benar.
13. Enable host = 0: status terlihat, tetapi `irq_sdio` tidak menyala.
14. Enable di kartu = 0: tidak ada interrupt.
15. Interrupt di bus 1-bit langsung terlihat, walau sedang ada transfer.

Tes 12 sudah dicek balik: kalau penyaringan DAT1 dimatikan, tes ini gagal.

Urutan byte di memori adalah **little endian**: byte ke-n dari kartu ada
di alamat memori n. Ini cocok dengan Cortex-M33.

## Cara menjalankan

Pakai Linux atau WSL (Ubuntu 24.04):

```bash
sudo apt install verilator iverilog
cd sdio_ip
./run_verilator.sh tb_sdio_system        # tes sistem (± 20 detik)
./run_verilator.sh tb_apb_sdio           # tes perintah SDIO
./run_verilator.sh tb_sdio_system vcd    # sama, plus file gelombang build/tb_sdio_system.vcd

iverilog -g2012 -o a.out sim/tb_apb2wb.v rtl/apb2wb.v && vvp a.out
iverilog -g2012 -o b.out sim/tb_wb2ahb.v sim/ahb_mem_model.v rtl/wb2ahb.v && vvp b.out
```

Gelombang `.vcd` bisa dibuka dengan GTKWave.

**Catatan Vivado:** simulator Vivado (xsim) dan Icarus tidak bisa
menyimulasikan `litesdcard_core.v`. Penyebabnya adalah loop logika
kombinasional di dalam kode hasil generate LiteX. Ini masalah simulator,
bukan masalah sintesis. Karena itu tes yang memakai core dijalankan dengan
Verilator. Untuk **sintesis dan implementasi** di Vivado:

- Masukkan keempat file `rtl/` sebagai design source.
- **Jangan** masukkan `sim/iobuf_model.v`, karena Vivado sudah punya IOBUF asli.

## Port `sdio_sse200_top`

| Grup | Port | Catatan |
|---|---|---|
| Clock/reset | `clk`, `resetn` | Satu clock untuk APB, AHB, dan core. Reset aktif rendah |
| APB slave | `psel penable pwrite paddr[11:0] pwdata prdata pready pslverr pstrb` | Ruang 4 KB. APB3 tanpa PSTRB: sambungkan `pstrb = 4'hF` |
| AHB master | `haddr htrans hwrite hsize hburst hprot hmastlock hnonsec hwdata hrdata hready hresp` | Transfer tunggal 32 bit (SINGLE, NONSEQ) |
| Interrupt | `irq` | Event core (cmd/data selesai, card detect). Aktif tinggi, level |
| Interrupt | `irq_sdio` | Interrupt kartu SDIO (DAT1). Aktif tinggi, level. Bisa dipakai sebagai IRQ terpisah, atau di-OR dengan `irq` |
| Pin SD | `sd_clk sd_cmd sd_dat[3:0] sd_cd` | Butuh pull-up di board untuk CMD dan DAT |
| Arah pin | `sd_cmd_dir sd_dat0_dir sd_dat13_dir` | Hanya untuk level shifter. Kalau tidak ada, biarkan tidak tersambung |

Parameter `AHB_HPROT` (default `4'b0011`) dan `AHB_HNONSEC` (default `0`).

## Register penting (offset byte dari alamat dasar APB)

| Offset | Register | Keterangan |
|---|---|---|
| 0x804 | `phy_clocker_divider` | Clock SD = clk / nilai. 256 untuk identifikasi, 8 untuk transfer data (di 100 MHz) |
| 0x808 | `phy_init_initialize` | Tulis 1 untuk mengirim 80 clock awal |
| 0x80C / 0x814 / 0x81C | timeout CMD / baca / tulis | Dalam satuan clock sistem |
| 0x818 | `phy_settings` | 0 = bus 1-bit, 1 = bus 4-bit |
| 0x820 | `cmd_argument` | |
| 0x824 | `cmd_command` | `[13:8]` nomor CMD, `[6:5]` data (0 none, 1 baca, 2 tulis), `[2]` cek CRC, `[1:0]` jenis response |
| 0x828 | `cmd_send` | Tulis 1 untuk mengirim |
| 0x838 | `cmd_response0` | Isi response 32 bit (R4/R5/R6) |
| 0x83C / 0x840 | `cmd_event` / `data_event` | bit0 done, bit1 error, bit2 timeout, bit3 CRC |
| 0x844 / 0x848 | `block_length` / `block_count` | |
| 0x84C–0x868 | DMA block2mem (kartu → memori) | base1, base0, length, enable, done, ... |
| 0x86C–0x888 | DMA mem2block (memori → kartu) | base1, base0, length, enable, done, ... |
| 0x88C–0x894 | `ev_status` / `ev_pending` / `ev_enable` | Interrupt event core |
| 0xF00 | `IRQ_CTRL` | bit0 = enable interrupt kartu ke `irq_sdio` |
| 0xF04 | `IRQ_STATUS` | bit0 card_int, bit1 level DAT1, bit2 core sibuk, bit3 bus 4-bit, bit4 sedang ditahan (read only) |
| 0xF08 | `IP_ID` | 0x5D100100 (versi IP, read only) |

## Cara kerja interrupt kartu (DAT1)

Kartu SDIO meminta perhatian CPU dengan menarik DAT1 ke 0 dan menahannya
sampai driver membersihkan sumbernya.

- **Bus 1-bit:** DAT1 tidak dipakai data, jadi dibaca terus-menerus.
- **Bus 4-bit:** DAT1 juga membawa data, jadi DAT1 diabaikan selama core
  sibuk, ditambah 16 clock sesudahnya. Selama diabaikan, nilai terakhir
  ditahan. Interrupt yang muncul di tengah transfer akan terlihat begitu
  transfer selesai.

Rutinitas driver:

1. **Satu kali di awal:**
   - CMD52 tulis CCCR 0x04 = 0x03 (IENM + IEN1).
   - Tulis `IRQ_CTRL` = 1.
2. **Saat `irq_sdio` menyala:**
   - Baca CCCR 0x05 dengan CMD52 untuk tahu function mana yang meminta interrupt.
   - Layani function itu, termasuk membersihkan sumber interrupt di register function tersebut.
   - Sinyal akan padam sendiri.

Kalau interrupt dipakai sebagai IRQ level di NVIC, sebaiknya tulis
`IRQ_CTRL = 0` di awal handler dan `IRQ_CTRL = 1` di akhir handler.

Urutan untuk satu CMD53 baca:

1. Isi `block2mem` base0, lalu length, lalu enable = 1.
2. Isi `block_length` dan `block_count`, lalu argument.
3. Tulis `cmd_command` dengan data = 1 (baca), lalu `cmd_send` = 1.
4. Tunggu `cmd_event` bit0, lalu `data_event` bit0, lalu `block2mem_done`.

Untuk tulis, urutannya sama, tetapi pakai `mem2block` dan data = 2 (tulis).

## Hasil sintesis (Vivado 2023.1, xc7k70t, out-of-context, 50 MHz)

- 0 error, 0 critical warning
- 1.862 LUT (4,5%), 1.601 FF (2%), 1 BRAM, 5 IOBUF
- WNS +14,415 ns, WHS +0,136 ns, tidak ada timing loop

## Batasan yang perlu diketahui

1. **Panjang transfer harus kelipatan 4 byte**, karena DMA bekerja per 32 bit.
2. **Block size maksimal 1023 byte**, karena `block_length` hanya 10 bit. Spek SDIO mengizinkan sampai 2048.
3. **Mode blok tak terbatas (count = 0) tidak didukung**, karena `block_count = 0` berarti tanpa data.
4. **Interrupt di bus 4-bit tidak memakai jeda antar blok.** Spek mengizinkan interrupt di jeda 2 clock di antara blok data. Versi ini memilih cara yang lebih aman: interrupt ditunda sampai transfer selesai.
5. **Satu domain clock.** Kalau PCLK dan HCLK di SSE-200 berbeda, perlu ditambah sinkronisasi.
6. Kalau CMD53 dikirim tanpa DMA yang sudah di-enable, transfer akan menunggu sampai timeout.
