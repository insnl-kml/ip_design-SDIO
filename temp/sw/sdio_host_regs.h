/*
 * sdio_host_regs.h
 * Peta register IP SDIO host (sdio_sse200_top).
 *
 * Semua offset adalah offset BYTE dari alamat dasar IP (SDIO_HOST_BASE).
 * Sumber: RTL litesdcard_core.v (bank CSR 1 dimulai di 0x800) dan
 *         sdio_card_irq.v (0xF00-0xF08). Sudah diverifikasi di testbench.
 *
 * File ini tidak bergantung pada lingkungan apa pun (hanya stdint.h).
 */
#ifndef SDIO_HOST_REGS_H
#define SDIO_HOST_REGS_H

#include <stdint.h>

/* ---------------- PHY ---------------- */
#define SDIO_PHY_CARD_DETECT       0x800u  /* R   : bit0 = status card detect        */
#define SDIO_PHY_CLOCKER_DIVIDER   0x804u  /* R/W : clock SD = clock sistem / nilai  */
#define SDIO_PHY_INIT_INITIALIZE   0x808u  /* W   : tulis 1 = kirim 80 clock awal     */
#define SDIO_PHY_CMDR_TIMEOUT      0x80Cu  /* R/W : timeout response (clock sistem)   */
#define SDIO_PHY_DATAW_STATUS      0x810u  /* R   : status token tulis terakhir       */
#define SDIO_PHY_DATAR_TIMEOUT     0x814u  /* R/W : timeout data baca (clock sistem)  */
#define SDIO_PHY_SETTINGS          0x818u  /* R/W : [1:0] lebar bus, 0=1-bit 1=4-bit   */
#define SDIO_PHY_DATAW_TIMEOUT     0x81Cu  /* R/W : timeout data tulis (clock sistem) */

/* ---------------- Core (perintah) ---------------- */
#define SDIO_CMD_ARGUMENT          0x820u
#define SDIO_CMD_COMMAND           0x824u
#define SDIO_CMD_SEND              0x828u
#define SDIO_CMD_RESPONSE3         0x82Cu
#define SDIO_CMD_RESPONSE2         0x830u
#define SDIO_CMD_RESPONSE1         0x834u
#define SDIO_CMD_RESPONSE0         0x838u  /* isi response 32 bit (R4/R5/R6)          */
#define SDIO_CMD_EVENT             0x83Cu
#define SDIO_DATA_EVENT            0x840u
#define SDIO_BLOCK_LENGTH          0x844u  /* 10 bit: 1..1023                         */
#define SDIO_BLOCK_COUNT           0x848u

/* ---------------- DMA kartu -> memori (block2mem) ---------------- */
#define SDIO_B2M_BASE1             0x84Cu  /* alamat bit [63:32], isi 0               */
#define SDIO_B2M_BASE0             0x850u  /* alamat bit [31:0]                       */
#define SDIO_B2M_LENGTH            0x854u  /* byte, kelipatan 4                       */
#define SDIO_B2M_ENABLE            0x858u
#define SDIO_B2M_DONE              0x85Cu
#define SDIO_B2M_LOOP              0x860u
#define SDIO_B2M_OFFSET            0x864u
#define SDIO_B2M_ERROR             0x868u

/* ---------------- DMA memori -> kartu (mem2block) ---------------- */
#define SDIO_M2B_BASE1             0x86Cu
#define SDIO_M2B_BASE0             0x870u
#define SDIO_M2B_LENGTH            0x874u
#define SDIO_M2B_ENABLE            0x878u
#define SDIO_M2B_DONE              0x87Cu
#define SDIO_M2B_LOOP              0x880u
#define SDIO_M2B_OFFSET            0x884u
#define SDIO_M2B_ERROR             0x888u

/* ---------------- Event core (jalur irq) ---------------- */
#define SDIO_EV_STATUS             0x88Cu
#define SDIO_EV_PENDING            0x890u
#define SDIO_EV_ENABLE             0x894u

/* ---------------- Interrupt kartu SDIO (DAT1) ---------------- */
#define SDIO_IRQ_CTRL              0xF00u  /* R/W : bit0 = enable irq_sdio            */
#define SDIO_IRQ_STATUS            0xF04u  /* R   : lihat bit di bawah                */
#define SDIO_IP_ID                 0xF08u  /* R   : 0x5D100100                        */

#define SDIO_IP_ID_VALUE           0x5D100100u

/* ---------------- Bit field ---------------- */
/* cmd_event / data_event */
#define SDIO_EV_DONE               (1u << 0)
#define SDIO_EV_ERROR              (1u << 1)
#define SDIO_EV_TIMEOUT            (1u << 2)
#define SDIO_EV_CRC                (1u << 3)

/* cmd_command */
#define SDIO_CMDTYPE_NONE          0u      /* tanpa response                          */
#define SDIO_CMDTYPE_SHORT         1u      /* response 48 bit (R4/R5/R6)              */
#define SDIO_CMDTYPE_LONG          2u      /* response 136 bit                        */
#define SDIO_CMDTYPE_BUSY          3u      /* response 48 bit + busy di DAT0 (R1b)    */
#define SDIO_CMD_CRC_EN            (1u << 2)
#define SDIO_DATA_NONE             0u
#define SDIO_DATA_READ             1u
#define SDIO_DATA_WRITE            2u
#define SDIO_CMD_WORD(idx, type, crc, data) \
    ((((uint32_t)(idx) & 0x3Fu) << 8) | (((uint32_t)(data) & 3u) << 5) | \
     ((crc) ? SDIO_CMD_CRC_EN : 0u) | ((uint32_t)(type) & 3u))

/* phy_settings */
#define SDIO_BUS_1BIT              0u
#define SDIO_BUS_4BIT              1u

/* IRQ_STATUS */
#define SDIO_IRQST_CARD_INT        (1u << 0)
#define SDIO_IRQST_DAT1            (1u << 1)
#define SDIO_IRQST_BUSY            (1u << 2)
#define SDIO_IRQST_WIDE            (1u << 3)
#define SDIO_IRQST_MASKED          (1u << 4)

/* Flag R5 (response0 bit [15:8]) */
#define SDIO_R5_COM_CRC_ERROR      0x80u
#define SDIO_R5_ILLEGAL_COMMAND    0x40u
#define SDIO_R5_STATE_MASK         0x30u
#define SDIO_R5_ERROR              0x08u
#define SDIO_R5_FUNCTION_NUMBER    0x02u
#define SDIO_R5_OUT_OF_RANGE       0x01u
#define SDIO_R5_ERR_MASK           (SDIO_R5_COM_CRC_ERROR | SDIO_R5_ILLEGAL_COMMAND | \
                                    SDIO_R5_ERROR | SDIO_R5_FUNCTION_NUMBER | SDIO_R5_OUT_OF_RANGE)

/* Register CCCR (function 0) yang sering dipakai */
#define SDIO_CCCR_REVISION         0x00u
#define SDIO_CCCR_SD_REVISION      0x01u
#define SDIO_CCCR_IO_ENABLE        0x02u
#define SDIO_CCCR_IO_READY         0x03u
#define SDIO_CCCR_INT_ENABLE       0x04u   /* bit0 IENM (master), bit1..7 IEN1..7     */
#define SDIO_CCCR_INT_PENDING      0x05u   /* bit1..7 = function 1..7                 */
#define SDIO_CCCR_BUS_IF_CTRL      0x07u   /* bit7 CD disable, bit[1:0] lebar bus     */
#define SDIO_CCCR_CAPABILITY       0x08u
#define SDIO_FBR_BLKSIZE(fn)       (0x100u * (fn) + 0x10u)   /* 2 byte, little endian */

#endif /* SDIO_HOST_REGS_H */
