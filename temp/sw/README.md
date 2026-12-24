# Software: driver dan program tes IP SDIO (Cortex-M33)

| File | Isi | Perlu diubah? |
|---|---|---|
| `sdio_host_regs.h` | Peta register IP (offset dan bit) | Tidak |
| `sdio_host_driver.h/.c` | Driver: inisialisasi, CMD52, CMD53 lewat DMA, interrupt kartu | Tidak |
| `sdio_port.h` | **Semua hal yang bergantung pada project SSE-200** | **Ya, ini satu-satunya** |
| `sdio_tests.c` | Program tes bergaya `timer_tests.c` (CMSDK) | Opsional |
| `cosim/` | Ko-simulasi: program C dijalankan melawan RTL (Verilator) | Tidak |

## Yang perlu diisi di `sdio_port.h`

Semua yang ditandai `ISI`:

1. **Header device** project kalian (pengganti `CMSDK_CM0.h`). Header ini harus menyediakan `NVIC_EnableIRQ()`, `__DSB()`, dan enum `IRQn`.
2. **`SDIO_HOST_BASE`**: alamat dasar IP, dari panduan peta alamat.
3. **`SDIO_EVENT_IRQn` dan `SDIO_CARD_IRQn`**: nomor IRQ untuk port `irq` dan `irq_sdio`.
4. **`SDIO_TEST_BUF_ADDR`**: alamat SRAM yang bisa dijangkau DMA SDIO lewat AHB. Untuk tes, butuh 2 KB.
5. **`SDIO_SYSCLK_HZ`**: frekuensi clock IP.
6. **`uart_stdout.h`**: aktifkan kalau project memakai `UartStdOutInit()` dan `UartEndSimulation()`, seperti tes Timer.
7. **Nama handler** `SDIO_CARD_Handler` harus terdaftar di vector table (file startup), sama seperti `TIMER0_Handler`.

## API driver

| Fungsi | Kegunaan |
|---|---|
| `SDIO_Host_Present()` | Cek register IP_ID (0x5D100100). Mengembalikan 0 kalau IP ada |
| `SDIO_Host_Init(div)` | Atur timeout, bus 1-bit, clock, lalu kirim 80 clock awal |
| `SDIO_Card_Init(&rca, &r4)` | CMD0 → CMD5 (ulang sampai siap) → CMD3 → CMD7 |
| `SDIO_CMD52_Read/Write(fn, addr, ...)` | Baca/tulis 1 byte |
| `SDIO_SetBlockSize(fn, n)` | Tulis FBR block size (maksimal 1023) |
| `SDIO_SetBusWidth(4)` | Ubah CCCR 0x07 dan PHY ke 4-bit |
| `SDIO_CMD53_Read/Write(fn, addr, incr, blkmode, n, blksz, buf)` | Transfer lewat DMA ke/dari `buf` |
| `SDIO_CardIRQ_Enable/Status/Rearm()` | Interrupt kartu DAT1 |

Kode kembali `0` berarti berhasil. Nilai lain: `SDIO_ERR_TIMEOUT`, `_CRC`, `_ERROR`, `_R5`, `_DMA`, `_PARAM`, `_NOCARD`, `_HW`.

Driver **menolak** parameter yang tidak didukung IP, dengan kode `SDIO_ERR_PARAM`:
- panjang transfer yang bukan kelipatan 4;
- blok lebih dari 1023 byte;
- jumlah blok 0 (mode tak terbatas).

Rutinitas handler interrupt kartu (contoh di `sdio_tests.c`):
```c
void SDIO_CARD_Handler(void) {
    SDIO_CardIRQ_Enable(0);                        // tahan
    SDIO_CMD52_Read(0, SDIO_CCCR_INT_PENDING, &p); // function mana?
    /* layani + bersihkan sumber interrupt di perangkat */
    SDIO_CardIRQ_Rearm();                          // WAJIB, jangan langsung Enable(1)
}
```

## Ko-simulasi: bukti program C bekerja dengan RTL

```bash
cd sw/cosim
./run_cosim.sh                                   # jalankan sekali
COSIM_JITTER=5 COSIM_SEED=3 ./build/vl/cosim     # jeda acak 0-5 clock tiap akses
COSIM_OFFSET=17 ./build/vl/cosim                 # geser awal program 17 clock
```

Di ko-simulasi, `sdio_tests.c` dan driver dikompilasi **apa adanya** dengan gcc. Bedanya hanya `sdio_port.h` diganti `cosim/port_cosim.h`, sehingga setiap `SDIO_REG_READ` dan `SDIO_REG_WRITE` menjadi transaksi APB ke RTL. DMA menulis ke model memori AHB, dan kartu yang dipakai adalah perangkat SDIO tiruan. NVIC ditiru dengan cara ini: kalau `irq_sdio = 1`, `SDIO_CARD_Handler()` dipanggil di antara dua akses register.

Hasil:

| Uji | Hasil |
|---|---|
| Sekali jalan, 7 tahap | `** TEST PASSED **`, 39.224 akses APB, 80 tulis + 80 baca AHB, 0 error AHB |
| Jeda acak, 5 seed × 4 clock SD (div 4/6/8/16) | 20/20 lulus |
| Geser awal 0–63 clock | 64/64 lulus |
| **Sabotase:** handler memakai `Enable(1)` alih-alih `Rearm()` | **Gagal** (handler terpanggil 2×). Ini membuktikan `Rearm` diperlukan |

Kompilasi untuk Cortex-M33 (`arm-none-eabi-gcc -mcpu=cortex-m33 -Wall -Wextra -Werror`): driver 1,5 KB dan tes 2,5 KB, tanpa warning.

## Catatan untuk perangkat SDIO asli

- Tahap 4 dan 6 **menulis** ke function 1, alamat 0x00000–0x003FF. Pastikan alamat itu memang buffer atau RAM di perangkat yang dipakai (lihat datasheet), atau ganti `TEST_CARD_ADDR`.
- Tahap 7 dilewati (SKIPPED) kalau `SDIO_TEST_TRIGGER_CARD_IRQ` dan `SDIO_TEST_CLEAR_CARD_IRQ` tidak didefinisikan. Perangkat asli tidak bisa dipaksa interrupt, dan cara membersihkan interrupt berbeda di tiap perangkat.
- Kalau sistem punya cache data, buffer DMA perlu di-*clean* sebelum tulis dan di-*invalidate* sesudah baca. Tambahkan di makro `SDIO_DSB()` kalau perlu.
