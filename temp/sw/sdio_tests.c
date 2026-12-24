/*
 * sdio_tests.c
 * Program tes IP SDIO host untuk Cortex-M33 di SSE-200.
 * Gaya mengikuti timer_tests.c (CMSDK): cek ID, tes per tahap, lalu
 * "** TEST PASSED **" atau "** TEST FAILED **".
 *
 * Tahap:
 *   1. Deteksi IP (register IP_ID)
 *   2. Inisialisasi host dan kartu (CMD0, CMD5, CMD3, CMD7)
 *   3. CMD52: baca CCCR, set CD disable, set block size function 1
 *   4. CMD53 byte mode bus 1-bit: tulis 64 byte lalu baca balik
 *   5. Pindah ke bus 4-bit
 *   6. CMD53 block mode bus 4-bit: tulis 4 x 64 byte lalu baca balik
 *   7. Interrupt kartu lewat DAT1 (jika hook tes tersedia)
 *
 * CATATAN untuk perangkat asli: tahap 4 dan 6 menulis ke function 1
 * alamat 0x00000-0x003FF. Pastikan alamat itu memang RAM/buffer di
 * perangkat yang dipakai (lihat datasheet perangkat), atau ganti alamatnya.
 */
#include <stdio.h>
#include "sdio_port.h"
#include "sdio_host_driver.h"

#define TEST_FN          1
#define TEST_BLKSZ       64u
#define TEST_CARD_ADDR   0x00000u
#define BUF_TX           (SDIO_TEST_BUF_ADDR + 0x000u)
#define BUF_RX           (SDIO_TEST_BUF_ADDR + 0x400u)

volatile int sdio_card_irq_count;
volatile int sdio_card_irq_pending_reg;   /* isi CCCR 0x05 yang dibaca handler */

static void fill_buf(uint32_t addr, uint32_t nbytes, uint32_t seed)
{
    uint32_t i;
    for (i = 0; i < nbytes / 4u; i++)
        SDIO_MEM32_WRITE(addr + 4u * i, (seed * 0x01010101u) ^ (i * 0x9E3779B1u));
}

static void clear_buf(uint32_t addr, uint32_t nbytes)
{
    uint32_t i;
    for (i = 0; i < nbytes / 4u; i++) SDIO_MEM32_WRITE(addr + 4u * i, 0u);
}

static int compare_buf(uint32_t a, uint32_t b, uint32_t nbytes)
{
    uint32_t i, bad = 0;
    for (i = 0; i < nbytes / 4u; i++) {
        uint32_t x = SDIO_MEM32_READ(a + 4u * i), y = SDIO_MEM32_READ(b + 4u * i);
        if (x != y) {
            if (bad < 4) printf("  beda di kata %u: tulis=0x%08x baca=0x%08x\n",
                                (unsigned)i, (unsigned)x, (unsigned)y);
            bad++;
        }
    }
    return (int)bad;
}

static void report(const char *name, int err)
{
    if (err == SDIO_OK) printf("- %s : OK\n", name);
    else printf("- %s : GAGAL (kode %d, cmd_event=0x%x data_event=0x%x resp0=0x%08x)\n",
                name, err, (unsigned)sdio_last_cmd_event, (unsigned)sdio_last_data_event,
                (unsigned)sdio_last_resp0);
}

/* ------------------------------------------------------------------ */
int main(void)
{
    int result = 0, err, err_code;
    uint16_t rca = 0;
    uint32_t r4 = 0;
    uint8_t  v = 0, lo = 0, hi = 0;

    SDIO_TEST_IO_INIT();
    puts("\nSDIO Host IP - Driver Test\n");

    /* ---------------- Tahap 1 ---------------- */
    puts("Stage 1 - Deteksi IP");
    if (SDIO_Host_Present() != 0) {
        puts("** TEST SKIPPED ** IP SDIO tidak ditemukan (IP_ID tidak cocok).");
        SDIO_TEST_IO_END();
        return 0;
    }
    puts("- IP_ID = 0x5D100100 : OK");

    /* ---------------- Tahap 2 ---------------- */
    puts("\nStage 2 - Inisialisasi kartu");
    err_code = 0;
    SDIO_Host_Init(SDIO_CLKDIV_IDENT);
    err = SDIO_Card_Init(&rca, &r4);
    report("CMD0/CMD5/CMD3/CMD7", err);
    if (err) err_code |= (1 << 0);
    printf("- R4 = 0x%08x (siap=%u, jumlah function=%u, OCR=0x%06x), RCA = 0x%04x\n",
           (unsigned)r4, (unsigned)(r4 >> 31), (unsigned)((r4 >> 28) & 7u),
           (unsigned)(r4 & 0xFFFFFFu), (unsigned)rca);
    if (rca == 0) err_code |= (1 << 1);
    if (err_code) {
        printf("** TEST FAILED ** Kartu tidak bisa diinisialisasi, Error code: (0x%x)\n", err_code);
        SDIO_TEST_IO_END();
        return 1;
    }
    SDIO_Host_SetClockDiv(SDIO_CLKDIV_DATA);

    /* ---------------- Tahap 3 ---------------- */
    puts("\nStage 3 - CMD52");
    err_code = 0;
    err = SDIO_CMD52_Read(0, SDIO_CCCR_REVISION, &v);
    report("baca CCCR 0x00", err);
    if (err) err_code |= (1 << 0);
    printf("- CCCR/SDIO revision = 0x%02x\n", v);

    err = SDIO_CMD52_Write(0, SDIO_CCCR_BUS_IF_CTRL, 0x80, &v);   /* CD disable, 1-bit */
    report("tulis CCCR 0x07 = 0x80 (CD disable)", err);
    if (err || v != 0x80) err_code |= (1 << 1);

    err = SDIO_SetBlockSize(TEST_FN, TEST_BLKSZ);
    report("set block size function 1 = 64", err);
    if (err) err_code |= (1 << 2);
    SDIO_CMD52_Read(0, SDIO_FBR_BLKSIZE(TEST_FN),     &lo);
    SDIO_CMD52_Read(0, SDIO_FBR_BLKSIZE(TEST_FN) + 1, &hi);
    if ((((uint16_t)hi << 8) | lo) != TEST_BLKSZ) {
        printf("- block size terbaca %u, seharusnya 64 : GAGAL\n", (unsigned)(((uint16_t)hi << 8) | lo));
        err_code |= (1 << 3);
    }
    if (err_code) { printf("** TEST FAILED **, Error code: (0x%x)\n", err_code); result |= 0x01; }

    /* ---------------- Tahap 4 ---------------- */
    puts("\nStage 4 - CMD53 byte mode, 64 byte, bus 1-bit");
    err_code = 0;
    fill_buf(BUF_TX, 64, 0x11);
    clear_buf(BUF_RX, 64);
    err = SDIO_CMD53_Write(TEST_FN, TEST_CARD_ADDR, 1, 0, 64, 0, BUF_TX);
    report("tulis 64 byte", err);
    if (err) err_code |= (1 << 0);
    err = SDIO_CMD53_Read(TEST_FN, TEST_CARD_ADDR, 1, 0, 64, 0, BUF_RX);
    report("baca 64 byte", err);
    if (err) err_code |= (1 << 1);
    if (compare_buf(BUF_TX, BUF_RX, 64)) err_code |= (1 << 2);
    else puts("- data baca = data tulis : OK");
    if (err_code) { printf("** TEST FAILED **, Error code: (0x%x)\n", err_code); result |= 0x02; }

    /* ---------------- Tahap 5 ---------------- */
    puts("\nStage 5 - Pindah ke bus 4-bit");
    err = SDIO_SetBusWidth(4);
    report("CCCR 0x07 + PHY = 4-bit", err);
    if (err) result |= 0x04;

    /* ---------------- Tahap 6 ---------------- */
    puts("\nStage 6 - CMD53 block mode, 4 x 64 byte, bus 4-bit");
    err_code = 0;
    fill_buf(BUF_TX, 256, 0x5A);
    clear_buf(BUF_RX, 256);
    err = SDIO_CMD53_Write(TEST_FN, TEST_CARD_ADDR + 0x100u, 1, 1, 4, TEST_BLKSZ, BUF_TX);
    report("tulis 4 blok", err);
    if (err) err_code |= (1 << 0);
    err = SDIO_CMD53_Read(TEST_FN, TEST_CARD_ADDR + 0x100u, 1, 1, 4, TEST_BLKSZ, BUF_RX);
    report("baca 4 blok", err);
    if (err) err_code |= (1 << 1);
    if (compare_buf(BUF_TX, BUF_RX, 256)) err_code |= (1 << 2);
    else puts("- data baca = data tulis : OK");
    /* parameter di luar kemampuan IP harus ditolak driver */
    if (SDIO_CMD53_Read(TEST_FN, 0, 1, 0, 6, 0, BUF_RX) != SDIO_ERR_PARAM) err_code |= (1 << 3);
    else puts("- panjang bukan kelipatan 4 ditolak driver : OK");
    if (err_code) { printf("** TEST FAILED **, Error code: (0x%x)\n", err_code); result |= 0x08; }

    /* ---------------- Tahap 7 ---------------- */
    puts("\nStage 7 - Interrupt kartu (DAT1)");
#if defined(SDIO_TEST_TRIGGER_CARD_IRQ) && defined(SDIO_TEST_CLEAR_CARD_IRQ)
    {
        uint32_t guard = 0;
        err_code = 0;
        sdio_card_irq_count = 0;
        sdio_card_irq_pending_reg = 0;
        err = SDIO_CMD52_Write(0, SDIO_CCCR_INT_ENABLE, 0x03, 0);   /* IENM + IEN1 */
        if (err) err_code |= (1 << 0);
        SDIO_CardIRQ_Enable(1);
        SDIO_NVIC_ENABLE_CARD_IRQ();

        SDIO_TEST_TRIGGER_CARD_IRQ();
        while (sdio_card_irq_count == 0 && guard < 100000u) { guard++; SDIO_DELAY_CYCLES(1); }

        if (sdio_card_irq_count != 1) {
            printf("- handler terpanggil %d kali, seharusnya 1 : GAGAL\n", sdio_card_irq_count);
            err_code |= (1 << 1);
        } else puts("- SDIO_CARD_Handler terpanggil 1 kali : OK");
        if (!(sdio_card_irq_pending_reg & 0x02)) {
            printf("- CCCR 0x05 = 0x%02x, bit1 (function 1) tidak menyala : GAGAL\n", sdio_card_irq_pending_reg);
            err_code |= (1 << 2);
        } else puts("- CCCR 0x05 bit1 = 1 (sumber: function 1) : OK");
        if (SDIO_CardIRQ_Status() & SDIO_IRQST_CARD_INT) {
            puts("- interrupt masih aktif setelah dibersihkan : GAGAL");
            err_code |= (1 << 3);
        } else puts("- interrupt padam setelah dibersihkan : OK");

        SDIO_NVIC_DISABLE_CARD_IRQ();
        SDIO_CardIRQ_Enable(0);
        if (err_code) { printf("** TEST FAILED **, Error code: (0x%x)\n", err_code); result |= 0x10; }
    }
#else
    puts("** TEST SKIPPED ** hook pemicu interrupt tidak tersedia di lingkungan ini.");
#endif

    if (result == 0) puts("\n** TEST PASSED **\n");
    else printf("\n** TEST FAILED **, Error code: (0x%x)\n\n", result);
    SDIO_TEST_IO_END();
    return result;
}

/* ------------------------------------------------------------------ */
/* Handler interrupt kartu SDIO (irq_sdio). Namanya harus cocok dengan  */
/* vector table di startup file project.                               */
/* ------------------------------------------------------------------ */
void SDIO_CARD_Handler(void)
{
    uint8_t pend = 0;
    SDIO_CardIRQ_Enable(0);                       /* tahan dulu selama dilayani */
    SDIO_CMD52_Read(0, SDIO_CCCR_INT_PENDING, &pend);
    sdio_card_irq_pending_reg = pend;
#ifdef SDIO_TEST_CLEAR_CARD_IRQ
    SDIO_TEST_CLEAR_CARD_IRQ();                   /* bersihkan sumber di perangkat */
#endif
    sdio_card_irq_count++;
    SDIO_CardIRQ_Rearm();                         /* enable lagi dengan aman */
}
