/* Freestanding SPARC V8 C regression workload for Ross hyperSPARC (RT620/RT625).
 * Exercises:
 *   - Deep recursion (fib(13)) -> triggers 8-window overflow/underflow traps
 *   - Hardware SPARC V8 smul, umul, sdiv, udiv arithmetic checksum loop
 *   - IEEE 802.3 CRC-32 (byte loads/shifts/XORs)
 *   - Signed/unsigned insertion sort (word, halfword, byte loads/stores)
 *
 * Writes 8 result words to 0x00020000..0x0002001C.
 * Can also be compiled with host gcc (-DHOST_REF) to verify reference values.
 */

typedef unsigned int uint32_t;
typedef int int32_t;
typedef unsigned short uint16_t;
typedef short int16_t;
typedef unsigned char uint8_t;

#ifdef HOST_REF
#include <stdio.h>
static uint32_t results_buf[8];
#define OUT(idx, val) (results_buf[(idx)] = (uint32_t)(val))
#else
#define OUT(idx, val) (*((volatile uint32_t *)(0x00020000u + ((uint32_t)(idx) * 4u))) = (uint32_t)(val))
#endif

__attribute__((noinline))
int32_t fib(int32_t n) {
    if (n <= 1) return n;
    return fib(n - 1) + fib(n - 2);
}

__attribute__((noinline))
uint32_t muldiv_stress(uint32_t seed) {
    uint32_t acc = seed;
    int32_t sacc = -12345;
    for (uint32_t i = 1u; i <= 16u; i++) {
        uint32_t up = acc * (i * 2654435761u + 17u);
        uint32_t uq = up / (i + 3u);
        int32_t sp = sacc * ((int32_t)i * -37 + 19);
        int32_t sq = sp / (int32_t)(i + 5u);
        acc = (acc ^ uq) + (uint32_t)sq;
        sacc = (sacc + sq) ^ (int32_t)(uq & 0xFFFFu);
    }
    return acc ^ (uint32_t)sacc;
}

__attribute__((noinline))
uint32_t crc32_msg(const uint8_t *buf, uint32_t len) {
    uint32_t crc = 0xFFFFFFFFu;
    for (uint32_t i = 0u; i < len; i++) {
        crc ^= (uint32_t)buf[i];
        for (int b = 0; b < 8; b++) {
            uint32_t mask = -(crc & 1u);
            crc = (crc >> 1) ^ (0xEDB88320u & mask);
        }
    }
    return ~crc;
}

__attribute__((noinline))
uint32_t sort_checksum(void) {
    int32_t arr[12];
    arr[0] = 42;   arr[1] = -7;    arr[2] = 109;   arr[3] = 0;
    arr[4] = -321; arr[5] = 55;    arr[6] = 12;    arr[7] = -1;
    arr[8] = 999;  arr[9] = -4096; arr[10] = 73;   arr[11] = 12;

    for (int i = 1; i < 12; i++) {
        int32_t key = arr[i];
        int j = i - 1;
        while (j >= 0 && arr[j] > key) {
            arr[j + 1] = arr[j];
            j--;
        }
        arr[j + 1] = key;
    }

    uint32_t hash = 2166136261u;
    for (int i = 0; i < 12; i++) {
        hash ^= (uint32_t)arr[i];
        hash *= 16777619u;
    }
    return hash;
}

__attribute__((noinline))
uint32_t halfword_byte_test(void) {
    volatile int16_t hs[4];
    hs[0] = -1234;
    hs[1] = 23456;
    hs[2] = -30000;
    hs[3] = 42;
    int32_t sum = (int32_t)hs[0] + (int32_t)hs[1] + (int32_t)hs[2] + (int32_t)hs[3];
    uint16_t us = (uint16_t)hs[0] + (uint16_t)hs[2];
    return (uint32_t)sum ^ ((uint32_t)us << 16);
}

void workload_main(void) {
    uint8_t msg[9];
    msg[0] = '1'; msg[1] = '2'; msg[2] = '3';
    msg[3] = '4'; msg[4] = '5'; msg[5] = '6';
    msg[6] = '7'; msg[7] = '8'; msg[8] = '9';

    uint32_t f13  = (uint32_t)fib(13);         /* 233 */
    uint32_t md   = muldiv_stress(0x13579BDFu);
    uint32_t crc  = crc32_msg(msg, 9u);        /* 0xCBF43926 */
    uint32_t srt  = sort_checksum();
    uint32_t hbt  = halfword_byte_test();
    uint32_t magic = 0xCAFEBABEu;
    uint32_t xsum  = f13 ^ md ^ crc ^ srt ^ hbt ^ magic;

    OUT(0, f13);
    OUT(1, md);
    OUT(2, crc);
    OUT(3, srt);
    OUT(4, hbt);
    OUT(5, magic);
    OUT(6, xsum);
    OUT(7, 0x00000001u); /* done flag */
}

#ifdef HOST_REF
int main(void) {
    workload_main();
    printf("{\n");
    for (int i = 0; i < 8; i++) {
        printf("  \"0x%08x\": \"0x%08x\"%s\n",
               0x00020000u + (uint32_t)(i * 4),
               results_buf[i],
               (i == 7) ? "" : ",");
    }
    printf("}\n");
    return 0;
}
#endif
