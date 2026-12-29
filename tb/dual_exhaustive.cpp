// Check every signed byte triple in every lane. Apply independent permutations
// in the other lanes to exercise mixed signs and both reduction trees.
#include "Vdot4_dual_dsp.h"
#include <cstdint>
#include <cstdio>

static int signed_byte(uint32_t v) {
    return int(v & 127u) - int(v & 128u);
}

int main() {
    Vdot4_dual_dsp dut;
    auto tick = [&]() {
        dut.clk = 0;
        dut.eval();
        dut.clk = 1;
        dut.eval();
    };
    dut.reset = 1;
    dut.in_valid = 0;
    tick();
    dut.reset = 0;
    int prior_a = 0, prior_b = 0;
    constexpr uint32_t count = 1u << 24;
    for (uint32_t n = 0; n <= count; ++n) {
        uint32_t x = 0, a = 0, b = 0;
        int ya = 0, yb = 0;
        for (int k = 0; k < 4; ++k) {
            // Each odd multiplier is a bijection modulo 2^24.
            const uint32_t triple = (2*k + 1)*n + 0x61b237u*k;
            const uint32_t vx = triple & 255;
            const uint32_t va = (triple >> 8) & 255;
            const uint32_t vb = (triple >> 16) & 255;
            x |= vx << (8*k);
            a |= va << (8*k);
            b |= vb << (8*k);
            ya += signed_byte(vx)*signed_byte(va);
            yb += signed_byte(vx)*signed_byte(vb);
        }
        dut.x = x;
        dut.wa = a;
        dut.wb = b;
        dut.in_valid = n < count;
        tick();
        if (dut.out_valid != (n > 0) ||
            (n && (dut.ya != uint32_t(prior_a) || dut.yb != uint32_t(prior_b)))) {
            std::fprintf(stderr, "Dual result mismatch at step %u\n", n);
            return 1;
        }
        prior_a = ya;
        prior_b = yb;
    }
    tick();
    if (dut.out_valid) return 1;
    dut.final();
    std::printf("DUAL PASS: %u input triples per lane, both outputs checked\n", count);
    return 0;
}
