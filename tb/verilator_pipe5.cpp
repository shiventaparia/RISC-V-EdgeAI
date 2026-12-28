#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

#include "Vrv32_pipe5.h"
#include "verilated.h"
#if VM_COVERAGE
#include "verilated_cov.h"
#endif

struct Commit {
    uint32_t pc;
    int we;
    uint32_t rd;
    uint32_t wdata;
    int se;
    uint32_t saddr;
    uint32_t sstrb;
    uint32_t sdata;
};

static std::vector<uint32_t> load_hex(const std::string &path) {
    std::ifstream in(path);
    if (!in) {
        std::cerr << "Cannot open " << path << "\n";
        std::exit(1);
    }
    std::vector<uint32_t> words;
    std::string line;
    while (in >> line) {
        words.push_back(static_cast<uint32_t>(std::stoul(line, nullptr, 16)));
    }
    return words;
}

static std::vector<Commit> load_trace(const std::string &path) {
    std::ifstream in(path);
    if (!in) {
        std::cerr << "Cannot open " << path << "\n";
        std::exit(1);
    }
    std::vector<Commit> rows;
    Commit c{};
    while (in >> std::hex >> c.pc >> std::dec >> c.we >> std::hex >> c.rd >> c.wdata
              >> std::dec >> c.se >> std::hex >> c.saddr >> c.sstrb >> c.sdata) {
        rows.push_back(c);
    }
    return rows;
}

static int run_suite(Vrv32_pipe5 &dut, const std::string &prefix, bool stall) {
    auto rom = load_hex(prefix + "_rom.hex");
    auto trace = load_trace(prefix + "_trace.txt");
    std::ifstream meta(prefix + "_meta.txt");
    size_t expected_steps = 0;
    uint32_t halt_pc = 0;
    meta >> std::dec >> expected_steps >> std::hex >> halt_pc;
    if (trace.size() != expected_steps) {
        std::cerr << "Trace size mismatch for " << prefix << "\n";
        return 1;
    }

    std::vector<uint32_t> ram(256, 0);
    std::vector<Commit> exp_stores;
    for (const auto &r : trace) {
        if (r.se) exp_stores.push_back(r);
    }
    size_t store_idx = 0;
    uint32_t lfsr = 0x13579bdfu;

    auto tick = [&](int rst, int i_ready, int d_ready) {
        dut.reset = rst;
        dut.i_ready = i_ready;
        dut.d_ready = d_ready;
        dut.i_data = (dut.pc < rom.size() * 4) ? rom[dut.pc >> 2] : 0x00100073u;
        dut.d_rdata = (dut.d_addr < ram.size() * 4) ? ram[dut.d_addr >> 2] : 0u;
        dut.clk = 0;
        dut.eval();
        dut.clk = 1;
        dut.eval();
    };

    // Reset
    tick(1, 0, 0);
    tick(1, 0, 0);
    if (dut.d_valid || dut.fetch) {
        std::cerr << "Bus valid asserted during reset\n";
        return 1;
    }

    size_t cycles = 0;
    bool prev_fstall = false, prev_dstall = false;
    uint32_t prev_pc = 0, prev_daddr = 0, prev_dwdata = 0;
    uint8_t prev_dwstrb = 0;

    while (!dut.halted) {
        if (++cycles > expected_steps * 16 + 200) {
            std::cerr << "Timeout on " << prefix << " at pc=0x" << std::hex << dut.pc << "\n";
            return 1;
        }
        lfsr = (lfsr << 1) | (((lfsr >> 31) ^ (lfsr >> 21) ^ (lfsr >> 1) ^ lfsr) & 1u);
        int ir = stall ? ((lfsr & 3u) != 0u) : 1;
        int dr = stall ? (((lfsr >> 2) & 3u) != 0u) : 1;

        dut.reset = 0;
        dut.i_ready = ir;
        dut.d_ready = dr;
        dut.i_data = (dut.pc < rom.size() * 4) ? rom[dut.pc >> 2] : 0x00100073u;
        dut.d_rdata = (dut.d_addr < ram.size() * 4) ? ram[dut.d_addr >> 2] : 0u;
        dut.eval();

        if (prev_fstall && (!dut.fetch || dut.pc != prev_pc)) {
            std::cerr << "Fetch changed under stall\n";
            return 1;
        }
        if (prev_dstall && (!dut.d_valid || dut.d_addr != prev_daddr ||
                            dut.d_wdata != prev_dwdata || dut.d_wstrb != prev_dwstrb)) {
            std::cerr << "Data request changed under stall\n";
            return 1;
        }
        prev_fstall = dut.fetch && !ir;
        prev_pc = dut.pc;
        prev_dstall = dut.d_valid && !dr;
        prev_daddr = dut.d_addr;
        prev_dwdata = dut.d_wdata;
        prev_dwstrb = dut.d_wstrb;

        if (dut.d_valid && dr && dut.d_wstrb) {
            if (store_idx >= exp_stores.size()) {
                std::cerr << "Extra store\n";
                return 1;
            }
            const auto &es = exp_stores[store_idx++];
            if (dut.d_addr != es.saddr || dut.d_wstrb != es.sstrb || dut.d_wdata != es.sdata) {
                std::cerr << "Store mismatch in " << prefix << "\n";
                return 1;
            }
            uint32_t word = ram[dut.d_addr >> 2];
            for (int b = 0; b < 4; ++b) {
                if ((dut.d_wstrb >> b) & 1) {
                    word &= ~(0xFFu << (b * 8));
                    word |= (dut.d_wdata & (0xFFu << (b * 8)));
                }
            }
            ram[dut.d_addr >> 2] = word;
        }

        dut.clk = 0;
        dut.eval();
        dut.clk = 1;
        dut.eval();
    }

    if (dut.fault || dut.pc != halt_pc || store_idx != exp_stores.size()) {
        std::cerr << "Bad halt in " << prefix << " fault=" << int(dut.fault)
                  << " pc=0x" << std::hex << dut.pc << " exp=0x" << halt_pc
                  << " stores=" << std::dec << store_idx << "/" << exp_stores.size() << "\n";
        return 1;
    }
    std::printf("VERILATOR PASS: %s stall=%d stores=%zu cycles=%zu\n",
                prefix.c_str(), int(stall), store_idx, cycles);
    return 0;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Vrv32_pipe5 dut;
    if (run_suite(dut, "build/diff/compliance", false) != 0) return 1;
    if (run_suite(dut, "build/diff/compliance", true) != 0) return 1;
    if (run_suite(dut, "build/diff/random", true) != 0) return 1;
#if VM_COVERAGE
    VerilatedCov::write("build/coverage/coverage.dat");
#endif
    return 0;
}
