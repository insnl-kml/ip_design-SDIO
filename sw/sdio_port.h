/*
 * sdio_port.h
 * SATU-SATUNYA file yang perlu disesuaikan dengan lingkungan SSE-200 kalian.
 *
 * Semua yang ditandai "ISI" tergantung project di server:
 *   - alamat dasar IP (dari panduan peta alamat mentor)
 *   - nomor IRQ dan nama handler (dari vector table / header device)
 *   - header device (pengganti CMSDK_CM0.h, misalnya header SSE-200)
 *   - alamat buffer yang bisa dijangkau DMA (SRAM)
 *
 * Driver (sdio_host_driver.c) hanya memakai makro di file ini, jadi
 * driver tidak perlu diubah saat pindah lingkungan.
 *
 * Jika SDIO_PORT_CUSTOM didefinisikan (misalnya untuk ko-simulasi),
 * isi file ini diganti dengan file port lain.
 */
#ifndef SDIO_PORT_H
#define SDIO_PORT_H

#ifdef SDIO_PORT_CUSTOM
#include SDIO_PORT_CUSTOM
#else

#include <stdint.h>

/* ISI: header device project kalian, yang menyediakan NVIC_EnableIRQ(),
 * __DSB(), dan enum IRQn. Contoh di CMSDK: "CMSDK_CM0.h".               */
/* #include "SSE200.h" */

/* ISI: alamat dasar IP SDIO di peta memori SSE-200 */
#ifndef SDIO_HOST_BASE
#define SDIO_HOST_BASE        0x40100000u
#endif

/* ISI: nomor IRQ di NVIC (lihat enum IRQn di header device) */
#define SDIO_EVENT_IRQn       ((IRQn_Type)40)   /* port irq      (event core)    */
#define SDIO_CARD_IRQn        ((IRQn_Type)41)   /* port irq_sdio (interrupt DAT1) */

/* ISI: alamat SRAM yang bisa dibaca/ditulis DMA SDIO lewat AHB.
 * Untuk tes: perlu 0x800 byte (2 KB).                                    */
#define SDIO_TEST_BUF_ADDR    0x20010000u

/* ISI: frekuensi clock IP (PCLK = HCLK) dalam Hz */
#define SDIO_SYSCLK_HZ        50000000u

/* Pembagi clock SD. Saat identifikasi harus <= 400 kHz. */
#define SDIO_CLKDIV_IDENT     ((SDIO_SYSCLK_HZ + 399999u) / 400000u)
#define SDIO_CLKDIV_DATA      8u    /* 50 MHz / 8 = 6,25 MHz (aman). Bisa diturunkan. */

/* ---- Akses register (gaya HW32_REG seperti tes Timer CMSDK) ---- */
#define SDIO_REG_WRITE(off, v)  (*(volatile uint32_t *)(SDIO_HOST_BASE + (off)) = (uint32_t)(v))
#define SDIO_REG_READ(off)      (*(volatile uint32_t *)(SDIO_HOST_BASE + (off)))

/* ---- Akses memori buffer DMA ---- */
#define SDIO_MEM32_WRITE(a, v)  (*(volatile uint32_t *)(a) = (uint32_t)(v))
#define SDIO_MEM32_READ(a)      (*(volatile uint32_t *)(a))

/* Pastikan semua tulisan CPU ke memori selesai sebelum DMA mulai */
#define SDIO_DSB()              __DSB()

/* Tunda minimal n clock sistem (loop kasar, satu iterasi >= 1 clock) */
static inline void sdio_port_delay(uint32_t n) { while (n--) { __asm volatile ("nop"); } }
#define SDIO_DELAY_CYCLES(n)    sdio_port_delay(n)

/* ---- Interrupt ---- */
#define SDIO_NVIC_ENABLE_CARD_IRQ()   do { NVIC_ClearPendingIRQ(SDIO_CARD_IRQn); NVIC_EnableIRQ(SDIO_CARD_IRQn); } while (0)
#define SDIO_NVIC_DISABLE_CARD_IRQ()  NVIC_DisableIRQ(SDIO_CARD_IRQn)

/* Nama fungsi handler harus sama dengan yang ada di vector table (startup).
 * Di CMSDK namanya berbentuk TIMER0_Handler, jadi di sini SDIO_CARD_Handler. */

/* ---- Hook khusus tes ----
 * Perangkat SDIO asli tidak bisa "disuruh" interrupt oleh CPU, dan cara
 * membersihkan interrupt berbeda di tiap perangkat. Jika hook ini tidak
 * didefinisikan, tes interrupt dilewati (SKIPPED).                       */
/* #define SDIO_TEST_TRIGGER_CARD_IRQ()   ...                             */
/* #define SDIO_TEST_CLEAR_CARD_IRQ()     ...                             */

/* ---- Output dan akhir simulasi (sama seperti tes Timer CMSDK) ---- */
/* #include "uart_stdout.h" */
#define SDIO_TEST_IO_INIT()     UartStdOutInit()
#define SDIO_TEST_IO_END()      UartEndSimulation()

#endif /* SDIO_PORT_CUSTOM */
#endif /* SDIO_PORT_H */
