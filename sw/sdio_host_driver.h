/*
 * sdio_host_driver.h
 * Driver sederhana untuk IP SDIO host (LiteSDCard + jembatan APB/AHB).
 *
 * Gaya mengikuti CMSDK_driver: fungsi kecil, satu tugas per fungsi.
 * Semua fungsi yang mengembalikan int: 0 = berhasil, selain itu kode error.
 */
#ifndef SDIO_HOST_DRIVER_H
#define SDIO_HOST_DRIVER_H

#include <stdint.h>
#include "sdio_host_regs.h"

/* Kode error */
#define SDIO_OK              0
#define SDIO_ERR_TIMEOUT     1   /* kartu tidak menjawab / data tidak datang   */
#define SDIO_ERR_CRC         2   /* CRC response atau data salah               */
#define SDIO_ERR_ERROR       3   /* error lain dari core                       */
#define SDIO_ERR_R5          4   /* flag error di response R5                  */
#define SDIO_ERR_DMA         5   /* DMA tidak selesai atau error bus AHB       */
#define SDIO_ERR_PARAM       6   /* parameter tidak didukung IP ini            */
#define SDIO_ERR_NOCARD      7   /* kartu tidak siap setelah CMD5              */
#define SDIO_ERR_HW          8   /* IP tidak ditemukan di alamat dasar         */

/* Batas IP ini (lihat README) */
#define SDIO_MAX_BLOCK_LEN   1023u
#define SDIO_MAX_BLOCKS      511u

/* ---- Host ---- */
int      SDIO_Host_Present(void);                      /* 0 jika IP_ID cocok   */
void     SDIO_Host_Init(uint32_t clkdiv);              /* timeout, 1-bit, 80 clock */
void     SDIO_Host_SetClockDiv(uint32_t clkdiv);
void     SDIO_Host_SetBusWidth(int width);             /* 1 atau 4             */

/* ---- Perintah ---- */
int      SDIO_SendCmd(uint8_t idx, uint32_t arg, uint32_t type, int crc_en, uint32_t *resp0);

/* ---- Kartu ---- */
int      SDIO_Card_Init(uint16_t *rca, uint32_t *r4);  /* CMD0, CMD5, CMD3, CMD7 */
int      SDIO_CMD52_Read (uint8_t fn, uint32_t addr, uint8_t *data);
int      SDIO_CMD52_Write(uint8_t fn, uint32_t addr, uint8_t data, uint8_t *readback);
int      SDIO_SetBlockSize(uint8_t fn, uint16_t blksz);
int      SDIO_SetBusWidth(int width);                  /* kartu (CCCR) + PHY   */

/* CMD53 lewat DMA.
 *   blkmode = 0: byte mode, nbytes_or_blocks = jumlah byte (1..512)
 *   blkmode = 1: block mode, nbytes_or_blocks = jumlah blok, blksz = ukuran blok
 *   incr    = 1: alamat di kartu bertambah (OP code = 1)
 *   buf     = alamat memori (bus AHB), rata 4 byte                              */
int      SDIO_CMD53_Read (uint8_t fn, uint32_t addr, int incr, int blkmode,
                          uint32_t nbytes_or_blocks, uint32_t blksz, uint32_t buf);
int      SDIO_CMD53_Write(uint8_t fn, uint32_t addr, int incr, int blkmode,
                          uint32_t nbytes_or_blocks, uint32_t blksz, uint32_t buf);

/* ---- Interrupt kartu (DAT1) ---- */
void     SDIO_CardIRQ_Enable(int en);                  /* register IRQ_CTRL    */
uint32_t SDIO_CardIRQ_Status(void);                    /* register IRQ_STATUS  */
/* Panggil di akhir handler: tunggu jendela "tahan DAT1" selesai, lalu enable.
 * Tanpa ini, di bus 4-bit nilai lama yang masih ditahan bisa memicu handler
 * sekali lagi setelah interrupt sebenarnya sudah dibersihkan.             */
void     SDIO_CardIRQ_Rearm(void);

/* Info terakhir (berguna untuk debug) */
extern volatile uint32_t sdio_last_cmd_event;
extern volatile uint32_t sdio_last_data_event;
extern volatile uint32_t sdio_last_resp0;

#endif /* SDIO_HOST_DRIVER_H */
