/*
 * sdio_host_driver.c
 * Driver IP SDIO host. Setiap fungsi mengikuti urutan register yang sama
 * dengan task di testbench (tb_sdio_system.v), yang sudah lulus simulasi
 * RTL (Verilator) dan post-synthesis (Vivado xsim).
 */
#include "sdio_port.h"
#include "sdio_host_driver.h"

volatile uint32_t sdio_last_cmd_event;
volatile uint32_t sdio_last_data_event;
volatile uint32_t sdio_last_resp0;

/* Batas jumlah pembacaan register saat menunggu (pengaman agar tidak macet).
 * Timeout sebenarnya diatur oleh hardware (register *_TIMEOUT).          */
#define SDIO_POLL_LIMIT_CMD   200000u
#define SDIO_POLL_LIMIT_DATA  2000000u
#define SDIO_POLL_LIMIT_DMA   200000u

/* Timeout hardware, dalam clock sistem */
#define SDIO_HW_CMD_TIMEOUT   200000u
#define SDIO_HW_DATA_TIMEOUT  2000000u

static int ev_to_err(uint32_t ev)
{
    if (ev & SDIO_EV_TIMEOUT) return SDIO_ERR_TIMEOUT;
    if (ev & SDIO_EV_CRC)     return SDIO_ERR_CRC;
    if (ev & SDIO_EV_ERROR)   return SDIO_ERR_ERROR;
    return SDIO_OK;
}

/* Tunggu bit done di register event. Kembalikan nilai event (0 jika macet). */
static uint32_t wait_done(uint32_t reg, uint32_t limit)
{
    uint32_t ev = 0;
    while (limit--) {
        ev = SDIO_REG_READ(reg);
        if (ev & SDIO_EV_DONE) return ev;
    }
    return 0;
}

/* ------------------------------------------------------------------ */
/* Host                                                                */
/* ------------------------------------------------------------------ */
int SDIO_Host_Present(void)
{
    return (SDIO_REG_READ(SDIO_IP_ID) == SDIO_IP_ID_VALUE) ? 0 : 1;
}

void SDIO_Host_SetClockDiv(uint32_t clkdiv)
{
    SDIO_REG_WRITE(SDIO_PHY_CLOCKER_DIVIDER, clkdiv);
}

void SDIO_Host_SetBusWidth(int width)
{
    SDIO_REG_WRITE(SDIO_PHY_SETTINGS, (width == 4) ? SDIO_BUS_4BIT : SDIO_BUS_1BIT);
}

void SDIO_Host_Init(uint32_t clkdiv)
{
    SDIO_REG_WRITE(SDIO_IRQ_CTRL, 0);
    SDIO_Host_SetClockDiv(clkdiv);
    SDIO_REG_WRITE(SDIO_PHY_CMDR_TIMEOUT,  SDIO_HW_CMD_TIMEOUT);
    SDIO_REG_WRITE(SDIO_PHY_DATAR_TIMEOUT, SDIO_HW_DATA_TIMEOUT);
    SDIO_REG_WRITE(SDIO_PHY_DATAW_TIMEOUT, SDIO_HW_DATA_TIMEOUT);
    SDIO_Host_SetBusWidth(1);
    /* 80 clock SD awal (spek: minimal 74), lalu tunggu sampai selesai */
    SDIO_REG_WRITE(SDIO_PHY_INIT_INITIALIZE, 1);
    SDIO_DELAY_CYCLES(80u * clkdiv + 500u);
}

/* ------------------------------------------------------------------ */
/* Perintah                                                            */
/* ------------------------------------------------------------------ */
static int send_cmd_raw(uint8_t idx, uint32_t arg, uint32_t type, int crc_en,
                        uint32_t data_type, uint32_t blk_len, uint32_t blk_cnt,
                        uint32_t *resp0)
{
    uint32_t ev;

    SDIO_REG_WRITE(SDIO_BLOCK_LENGTH, blk_len);
    SDIO_REG_WRITE(SDIO_BLOCK_COUNT,  blk_cnt);
    SDIO_REG_WRITE(SDIO_CMD_ARGUMENT, arg);
    SDIO_REG_WRITE(SDIO_CMD_COMMAND,  SDIO_CMD_WORD(idx, type, crc_en, data_type));
    SDIO_REG_WRITE(SDIO_CMD_SEND, 1);

    /* cmd_event tidak dihapus saat dibaca. Jeda pendek ini pengaman agar bit
     * done dari perintah sebelumnya tidak terbaca sebagai perintah baru.
     * (Di ko-simulasi tanpa jeda pun tetap lulus; jeda dipertahankan karena
     *  murah, 32 clock.)                                                      */
    SDIO_DELAY_CYCLES(32);

    ev = wait_done(SDIO_CMD_EVENT, SDIO_POLL_LIMIT_CMD);
    sdio_last_cmd_event = ev;
    sdio_last_resp0 = SDIO_REG_READ(SDIO_CMD_RESPONSE0);
    if (resp0) *resp0 = sdio_last_resp0;
    if (ev == 0) return SDIO_ERR_TIMEOUT;
    return ev_to_err(ev);
}

int SDIO_SendCmd(uint8_t idx, uint32_t arg, uint32_t type, int crc_en, uint32_t *resp0)
{
    return send_cmd_raw(idx, arg, type, crc_en, SDIO_DATA_NONE, 0, 0, resp0);
}

/* ------------------------------------------------------------------ */
/* Kartu                                                               */
/* ------------------------------------------------------------------ */
int SDIO_Card_Init(uint16_t *rca, uint32_t *r4)
{
    uint32_t resp = 0;
    int err, tries;

    SDIO_SendCmd(0, 0, SDIO_CMDTYPE_NONE, 0, 0);                   /* CMD0: reset    */

    /* CMD5 arg 0: tanya OCR. R4 tidak punya CRC7 yang benar, jadi crc_en = 0 */
    err = SDIO_SendCmd(5, 0, SDIO_CMDTYPE_SHORT, 0, &resp);
    if (err) return err;
    if (r4) *r4 = resp;

    /* CMD5 dengan OCR, ulangi sampai bit C (siap) = 1 */
    for (tries = 0; tries < 100; tries++) {
        err = SDIO_SendCmd(5, resp & 0x00FFFFFFu, SDIO_CMDTYPE_SHORT, 0, &resp);
        if (err) return err;
        if (resp & 0x80000000u) break;
        SDIO_DELAY_CYCLES(10000);
    }
    if (!(resp & 0x80000000u)) return SDIO_ERR_NOCARD;
    if (r4) *r4 = resp;

    err = SDIO_SendCmd(3, 0, SDIO_CMDTYPE_SHORT, 1, &resp);       /* CMD3: R6 = RCA */
    if (err) return err;
    if (rca) *rca = (uint16_t)(resp >> 16);

    err = SDIO_SendCmd(7, resp & 0xFFFF0000u, SDIO_CMDTYPE_BUSY, 1, &resp); /* CMD7 */
    return err;
}

static uint32_t cmd52_arg(int wr, uint8_t fn, uint32_t addr, int raw, uint8_t data)
{
    return ((uint32_t)(wr ? 1u : 0u) << 31) | (((uint32_t)fn & 7u) << 28) |
           ((uint32_t)(raw ? 1u : 0u) << 27) | ((addr & 0x1FFFFu) << 9) | data;
}

static int check_r5(uint32_t resp)
{
    return (((resp >> 8) & SDIO_R5_ERR_MASK) != 0) ? SDIO_ERR_R5 : SDIO_OK;
}

int SDIO_CMD52_Read(uint8_t fn, uint32_t addr, uint8_t *data)
{
    uint32_t resp = 0;
    int err = SDIO_SendCmd(52, cmd52_arg(0, fn, addr, 0, 0), SDIO_CMDTYPE_SHORT, 1, &resp);
    if (err) return err;
    if (data) *data = (uint8_t)(resp & 0xFFu);
    return check_r5(resp);
}

int SDIO_CMD52_Write(uint8_t fn, uint32_t addr, uint8_t data, uint8_t *readback)
{
    uint32_t resp = 0;
    int err = SDIO_SendCmd(52, cmd52_arg(1, fn, addr, readback != 0, data),
                           SDIO_CMDTYPE_SHORT, 1, &resp);
    if (err) return err;
    if (readback) *readback = (uint8_t)(resp & 0xFFu);
    return check_r5(resp);
}

int SDIO_SetBlockSize(uint8_t fn, uint16_t blksz)
{
    int err;
    if (blksz == 0 || blksz > SDIO_MAX_BLOCK_LEN) return SDIO_ERR_PARAM;
    err = SDIO_CMD52_Write(0, SDIO_FBR_BLKSIZE(fn),     (uint8_t)(blksz & 0xFFu), 0);
    if (err) return err;
    return SDIO_CMD52_Write(0, SDIO_FBR_BLKSIZE(fn) + 1, (uint8_t)(blksz >> 8), 0);
}

int SDIO_SetBusWidth(int width)
{
    uint8_t v = 0;
    int err = SDIO_CMD52_Read(0, SDIO_CCCR_BUS_IF_CTRL, &v);
    if (err) return err;
    v = (uint8_t)((v & ~0x03u) | (width == 4 ? 0x02u : 0x00u));
    err = SDIO_CMD52_Write(0, SDIO_CCCR_BUS_IF_CTRL, v, 0);
    if (err) return err;
    SDIO_Host_SetBusWidth(width);
    return SDIO_OK;
}

/* ------------------------------------------------------------------ */
/* CMD53 lewat DMA                                                     */
/* ------------------------------------------------------------------ */
static int cmd53_params(int blkmode, uint32_t n, uint32_t blksz,
                        uint32_t *blk_len, uint32_t *blk_cnt, uint32_t *count_field)
{
    if (blkmode) {
        if (n == 0 || n > SDIO_MAX_BLOCKS)             return SDIO_ERR_PARAM;  /* tanpa mode tak terbatas */
        if (blksz == 0 || blksz > SDIO_MAX_BLOCK_LEN)  return SDIO_ERR_PARAM;
        *blk_len = blksz; *blk_cnt = n; *count_field = n;
    } else {
        if (n == 0 || n > 512u)                        return SDIO_ERR_PARAM;
        if (n > SDIO_MAX_BLOCK_LEN)                    return SDIO_ERR_PARAM;
        *blk_len = n; *blk_cnt = 1; *count_field = (n == 512u) ? 0u : n;
    }
    if (((*blk_len) * (*blk_cnt)) & 3u)                return SDIO_ERR_PARAM;  /* DMA 32 bit */
    return SDIO_OK;
}

static uint32_t cmd53_arg(int wr, uint8_t fn, int blkmode, int incr, uint32_t addr, uint32_t cnt)
{
    return ((uint32_t)(wr ? 1u : 0u) << 31) | (((uint32_t)fn & 7u) << 28) |
           ((uint32_t)(blkmode ? 1u : 0u) << 27) | ((uint32_t)(incr ? 1u : 0u) << 26) |
           ((addr & 0x1FFFFu) << 9) | (cnt & 0x1FFu);
}

static int cmd53_xfer(int wr, uint8_t fn, uint32_t addr, int incr, int blkmode,
                      uint32_t n, uint32_t blksz, uint32_t buf)
{
    uint32_t blk_len, blk_cnt, cnt, len, resp = 0, ev;
    uint32_t r_base1 = wr ? SDIO_M2B_BASE1  : SDIO_B2M_BASE1;
    uint32_t r_base0 = wr ? SDIO_M2B_BASE0  : SDIO_B2M_BASE0;
    uint32_t r_len   = wr ? SDIO_M2B_LENGTH : SDIO_B2M_LENGTH;
    uint32_t r_en    = wr ? SDIO_M2B_ENABLE : SDIO_B2M_ENABLE;
    uint32_t r_done  = wr ? SDIO_M2B_DONE   : SDIO_B2M_DONE;
    uint32_t r_err   = wr ? SDIO_M2B_ERROR  : SDIO_B2M_ERROR;
    uint32_t limit;
    int err;

    if (buf & 3u) return SDIO_ERR_PARAM;
    err = cmd53_params(blkmode, n, blksz, &blk_len, &blk_cnt, &cnt);
    if (err) return err;
    len = blk_len * blk_cnt;

    if (wr) SDIO_DSB();                       /* data CPU sudah ada di memori */

    /* 1. Program DMA dulu */
    SDIO_REG_WRITE(r_en, 0);
    SDIO_REG_WRITE(r_base1, 0);
    SDIO_REG_WRITE(r_base0, buf);
    SDIO_REG_WRITE(r_len, len);
    SDIO_REG_WRITE(r_en, 1);

    /* 2. Kirim CMD53 dengan fase data */
    err = send_cmd_raw(53, cmd53_arg(wr, fn, blkmode, incr, addr, cnt),
                       SDIO_CMDTYPE_SHORT, 1, wr ? SDIO_DATA_WRITE : SDIO_DATA_READ,
                       blk_len, blk_cnt, &resp);
    if (err) { SDIO_REG_WRITE(r_en, 0); return err; }
    if (check_r5(resp)) { SDIO_REG_WRITE(r_en, 0); return SDIO_ERR_R5; }

    /* 3. Tunggu fase data selesai */
    ev = wait_done(SDIO_DATA_EVENT, SDIO_POLL_LIMIT_DATA);
    sdio_last_data_event = ev;
    if (ev == 0) { SDIO_REG_WRITE(r_en, 0); return SDIO_ERR_TIMEOUT; }
    err = ev_to_err(ev);
    if (err) { SDIO_REG_WRITE(r_en, 0); return err; }   /* data dengan CRC salah: jangan dipakai */

    /* 4. Tunggu DMA selesai */
    limit = SDIO_POLL_LIMIT_DMA;
    while (!(SDIO_REG_READ(r_done) & 1u) && --limit) { }
    if (limit == 0 || (SDIO_REG_READ(r_err) & 1u)) { SDIO_REG_WRITE(r_en, 0); return SDIO_ERR_DMA; }
    SDIO_REG_WRITE(r_en, 0);

    if (!wr) SDIO_DSB();
    return SDIO_OK;
}

int SDIO_CMD53_Read(uint8_t fn, uint32_t addr, int incr, int blkmode,
                    uint32_t n, uint32_t blksz, uint32_t buf)
{
    return cmd53_xfer(0, fn, addr, incr, blkmode, n, blksz, buf);
}

int SDIO_CMD53_Write(uint8_t fn, uint32_t addr, int incr, int blkmode,
                     uint32_t n, uint32_t blksz, uint32_t buf)
{
    return cmd53_xfer(1, fn, addr, incr, blkmode, n, blksz, buf);
}

/* ------------------------------------------------------------------ */
/* Interrupt kartu                                                     */
/* ------------------------------------------------------------------ */
void SDIO_CardIRQ_Enable(int en)
{
    SDIO_REG_WRITE(SDIO_IRQ_CTRL, en ? 1u : 0u);
}

uint32_t SDIO_CardIRQ_Status(void)
{
    return SDIO_REG_READ(SDIO_IRQ_STATUS);
}

void SDIO_CardIRQ_Rearm(void)
{
    uint32_t guard = 10000u;
    /* Tunggu jendela "tahan DAT1" (bus 4-bit) selesai, baru enable lagi.
     * Tanpa langkah ini handler terpanggil dua kali (terbukti di ko-simulasi). */
    while ((SDIO_REG_READ(SDIO_IRQ_STATUS) & SDIO_IRQST_MASKED) && --guard) { }
    SDIO_REG_WRITE(SDIO_IRQ_CTRL, 1u);
}
