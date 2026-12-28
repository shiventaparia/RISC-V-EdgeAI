#include <stdint.h>

#define MMIO_LED       (*(volatile uint32_t *)0x10000000u)
#define MMIO_UART      (*(volatile uint32_t *)0x10000004u)
#define MMIO_IMU_STAT  (*(volatile uint32_t *)0x10000008u)
#define MMIO_IMU_FEAT  ((volatile const uint32_t *)0x10000010u)

static inline int32_t dot4(uint32_t a, uint32_t b) {
    int32_t y;
    __asm__ volatile(".insn r 0x0b, 0, 0, %0, %1, %2"
                     : "=r"(y)
                     : "r"(a), "r"(b));
    return y;
}

static inline uint32_t read_mcycle(void) {
    uint32_t v;
    __asm__ volatile("csrr %0, mcycle" : "=r"(v));
    return v;
}

static inline uint32_t read_minstret(void) {
    uint32_t v;
    __asm__ volatile("csrr %0, minstret" : "=r"(v));
    return v;
}

static inline void uart_putc(char c) {
    while (MMIO_UART & 1u) { }
    MMIO_UART = (uint32_t)(uint8_t)c;
}

static volatile uint32_t handled = 0;

void irq_handler(void) {
    uint32_t f0 = MMIO_IMU_FEAT[0];
    uint32_t f1 = MMIO_IMU_FEAT[1];
    int32_t s = dot4(f0, 0x01010101u) + dot4(f1, 0x01010101u);
    uint32_t cls = (uint32_t)s & 0x7u;
    MMIO_LED = 0x8u | cls;
    uart_putc((char)('0' + cls));
    MMIO_IMU_STAT = 1u;
    handled++;
}

int main(void) {
    /* Enable machine external interrupts (mie.MEIE=1, mstatus.MIE=1). */
    __asm__ volatile("csrw mie, %0" :: "r"(1u << 11));
    __asm__ volatile("csrw mstatus, %0" :: "r"(1u << 3));
    while (handled < 2u) { }
    volatile uint32_t *perf = (volatile uint32_t *)0x00010000u;
    perf[0] = read_mcycle();
    perf[1] = read_minstret();
    return (int)handled;
}
