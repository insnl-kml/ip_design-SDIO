/*
 * port_cosim.h
 * Port untuk ko-simulasi: akses register dan memori diteruskan ke RTL
 * (Verilator) lewat fungsi di cosim_main.cpp. Dipilih dengan
 *   -DSDIO_PORT_CUSTOM='"port_cosim.h"'
 */
#ifndef SDIO_PORT_COSIM_H
#define SDIO_PORT_COSIM_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif
uint32_t cosim_apb_read(uint32_t off);
void     cosim_apb_write(uint32_t off, uint32_t v);
uint32_t cosim_mem_read(uint32_t addr);
void     cosim_mem_write(uint32_t addr, uint32_t v);
void     cosim_delay(uint32_t n);
void     cosim_nvic_card(int en);
void     cosim_trigger_card_irq(void);
#ifdef __cplusplus
}
#endif

#define SDIO_HOST_BASE          0u
#define SDIO_TEST_BUF_ADDR      0x20000000u     /* model memori AHB */
#define SDIO_SYSCLK_HZ          100000000u
#define SDIO_CLKDIV_IDENT       256u            /* 390 kHz */
#ifndef SDIO_CLKDIV_DATA
#define SDIO_CLKDIV_DATA        8u              /* 12,5 MHz */
#endif

#define SDIO_REG_WRITE(off, v)  cosim_apb_write((off), (uint32_t)(v))
#define SDIO_REG_READ(off)      cosim_apb_read(off)
#define SDIO_MEM32_WRITE(a, v)  cosim_mem_write((a), (uint32_t)(v))
#define SDIO_MEM32_READ(a)      cosim_mem_read(a)
#define SDIO_DSB()              do { } while (0)
#define SDIO_DELAY_CYCLES(n)    cosim_delay(n)

#define SDIO_NVIC_ENABLE_CARD_IRQ()   cosim_nvic_card(1)
#define SDIO_NVIC_DISABLE_CARD_IRQ()  cosim_nvic_card(0)

/* Kartu tiruan: interrupt dipicu dari "sisi perangkat", dan dibersihkan
 * dengan CMD52 tulis ke function 1 alamat 0x7F0 (register model).       */
#define SDIO_TEST_TRIGGER_CARD_IRQ()  cosim_trigger_card_irq()
#define SDIO_TEST_CLEAR_CARD_IRQ()    SDIO_CMD52_Write(1, 0x7F0, 0x01, 0)

#define SDIO_TEST_IO_INIT()     ((void)0)
#define SDIO_TEST_IO_END()      ((void)0)

#endif
