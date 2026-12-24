// -----------------------------------------------------------------------------
// cosim_main.cpp
// Menjalankan program C (sdio_tests.c) seolah-olah di CPU, tetapi setiap
// akses register menjadi transaksi APB ke RTL yang disimulasikan Verilator.
//
// Perilaku yang ditiru:
//   - APB master: fase SETUP lalu ACCESS, menunggu PREADY (sesuai AMBA APB)
//   - NVIC: jika enable dan irq_sdio = 1, SDIO_CARD_Handler() dipanggil di
//     antara dua akses (seperti interrupt di antara dua instruksi). Selama
//     handler berjalan tidak ada interrupt bersarang. Tipe level: jika jalur
//     masih 1 setelah handler selesai, handler dipanggil lagi.
// -----------------------------------------------------------------------------
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include "Vtb_cosim.h"
#include "Vtb_cosim__Dpi.h"
#include "verilated.h"
#include "svdpi.h"

extern "C" int  sdio_test_main(void);
extern "C" void SDIO_CARD_Handler(void);

static Vtb_cosim *top;
static uint64_t   cycles = 0;
static uint64_t   n_apb  = 0;
static int        nvic_card_en = 0;
static int        in_handler   = 0;
static const uint64_t MAX_CYCLES = 200000000ull;

static void tick(void)
{
    top->clk = 1; top->eval(); Verilated::threadContextp()->timeInc(5);
    top->clk = 0; top->eval(); Verilated::threadContextp()->timeInc(5);
    if (++cycles > MAX_CYCLES) {
        std::printf("[COSIM] WAKTU HABIS setelah %llu clock\n", (unsigned long long)cycles);
        std::exit(2);
    }
}

static void check_irq(void)
{
    while (nvic_card_en && !in_handler && top->irq_sdio) {
        in_handler = 1;
        if (std::getenv("COSIM_DEBUG"))
            std::printf("[COSIM] NVIC: masuk SDIO_CARD_Handler di clock %llu\n", (unsigned long long)cycles);
        SDIO_CARD_Handler();
        in_handler = 0;
    }
}

static int jitter = 0;   // COSIM_JITTER=n: jeda acak 0..n clock sebelum tiap akses (meniru CPU)

static uint32_t apb(int write, uint32_t off, uint32_t wdata)
{
    uint32_t rdata = 0;
    if (jitter) { int k = std::rand() % (jitter + 1); while (k--) { check_irq(); tick(); } }
    check_irq();
    n_apb++;
    // SETUP
    top->psel = 1; top->penable = 0; top->pwrite = write;
    top->paddr = off & 0xFFFu; top->pwdata = wdata;
    top->eval();
    tick();
    // ACCESS: transfer selesai di tepi clock saat PREADY = 1
    top->penable = 1; top->eval();
    for (int guard = 0; ; guard++) {
        int rdy = top->pready;
        uint32_t d = top->prdata;
        int slverr = top->pslverr;
        tick();
        if (rdy) {
            rdata = d;
            if (slverr) std::printf("[COSIM] PSLVERR di offset 0x%03x\n", off);
            break;
        }
        if (guard > 1000) {
            std::printf("[COSIM] PREADY tidak pernah 1 di offset 0x%03x\n", off);
            std::exit(3);
        }
    }
    top->psel = 0; top->penable = 0; top->pwrite = 0;
    top->eval();
    return rdata;
}

extern "C" {
uint32_t cosim_apb_read(uint32_t off)              { return apb(0, off, 0); }
void     cosim_apb_write(uint32_t off, uint32_t v) { apb(1, off, v); }

uint32_t cosim_mem_read(uint32_t addr)
{
    return (uint32_t)cosim_mem_rd((int)((addr - 0x20000000u) >> 2));
}
void cosim_mem_write(uint32_t addr, uint32_t v)
{
    cosim_mem_wr((int)((addr - 0x20000000u) >> 2), (int)v);
}
void cosim_delay(uint32_t n)
{
    while (n--) { check_irq(); tick(); }
}
void cosim_nvic_card(int en)      { nvic_card_en = en; }
void cosim_trigger_card_irq(void) { cosim_card_irq(1); }
}

int main(int argc, char **argv)
{
    Verilated::commandArgs(argc, argv);
    top = new Vtb_cosim;
    svSetScope(svGetScopeFromName("TOP.tb_cosim"));
    if (std::getenv("COSIM_JITTER")) jitter = std::atoi(std::getenv("COSIM_JITTER"));
    if (std::getenv("COSIM_SEED"))   std::srand((unsigned)std::atoi(std::getenv("COSIM_SEED")));

    top->clk = 0; top->rstn = 0;
    top->psel = 0; top->penable = 0; top->pwrite = 0; top->paddr = 0; top->pwdata = 0;
    top->eval();
    for (int i = 0; i < 10; i++) tick();
    top->rstn = 1;
    for (int i = 0; i < 10; i++) tick();

    // COSIM_OFFSET=n: geser awal program C sebanyak n clock (uji semua penjajaran)
    if (std::getenv("COSIM_OFFSET")) { int k = std::atoi(std::getenv("COSIM_OFFSET")); while (k-- > 0) tick(); }

    int result = sdio_test_main();

    int nw, nr, ne, nv;
    cosim_ahb_stats(&nw, &nr, &ne, &nv);
    std::printf("[COSIM] selesai: %llu clock (%.3f ms di 100 MHz), %llu akses APB\n",
                (unsigned long long)cycles, cycles / 1e5, (unsigned long long)n_apb);
    std::printf("[COSIM] AHB: %d tulis, %d baca, %d error, %d pelanggaran protokol\n", nw, nr, ne, nv);
    std::printf("[COSIM] nilai kembali main() = %d\n", result);

    top->final();
    delete top;
    return (result == 0 && ne == 0 && nv == 0) ? 0 : 1;
}
