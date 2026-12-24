/* Pengganti minimal header CMSIS, HANYA untuk cek kompilasi di luar project.
 * Di project asli, fungsi-fungsi ini berasal dari header device + core_cm33.h. */
#include <stdint.h>
typedef int IRQn_Type;
static inline void __DSB(void) { __asm volatile ("dsb 0xF" ::: "memory"); }
void NVIC_EnableIRQ(IRQn_Type n);
void NVIC_DisableIRQ(IRQn_Type n);
void NVIC_ClearPendingIRQ(IRQn_Type n);
void UartStdOutInit(void);
void UartEndSimulation(void);
