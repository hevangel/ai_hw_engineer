#include "Vtb_top.h"
#include "verilated.h"
#include <cmath>
#include <complex>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

namespace {

constexpr double kTwoPi = 6.28318530717958647692;

static inline std::complex<double> twiddle(uint16_t angle_u16) {
    double th = kTwoPi * static_cast<double>(angle_u16) / 65536.0;
    return std::complex<double>(std::cos(th), -std::sin(th));
}

static uint16_t query_as(Vtb_top& dut, uint8_t as_v) {
    dut.as_i = as_v;
    dut.eval();
    return static_cast<uint16_t>(dut.a_o);
}

static void pulse_clock(Vtb_top& dut, uint8_t cmd) {
    dut.i1_i = (cmd >> 1) & 1;
    dut.i0_i = cmd & 1;
    dut.cp_i = 0;
    dut.eval();
    dut.cp_i = 1;
    dut.eval();
    dut.cp_i = 0;
    dut.eval();
}

static void init_mode(Vtb_top& dut, uint8_t tl, uint8_t r4, uint8_t psd, uint8_t dit, uint8_t as_init) {
    dut.tl_i = tl;
    dut.tsel_n_i = 0;
    dut.tstrb_n_i = 0;
    dut.radix4_n2_i = r4;
    dut.psd_n_i = psd;
    dut.dit_ndif_i = dit;
    dut.sel_n_i = 0;
    dut.strb_n_i = 0;
    dut.oe_i = 0;
    dut.as_i = as_init;
    dut.a_i = 0;
    dut.eval();
    dut.tsel_n_i = 1;
    dut.tstrb_n_i = 1;
    dut.sel_n_i = 1;
    dut.strb_n_i = 1;
    pulse_clock(dut, 1); // RESET
}

static int run_closed_loop_fft_checks(Vtb_top& dut) {
    int fails = 0;

    // 1) Non-in-place R2 DIF (N=16) and R2 DIT (N=16) driven purely by RTL a_o / it_comp_o / fft_comp_o
    for (int dit = 0; dit <= 1; ++dit) {
        const int N = 16;
        const int psd = (dit == 0) ? 1 : 0;
        std::vector<std::complex<double>> x(N), dft(N);
        for (int n = 0; n < N; ++n) {
            x[n] = std::complex<double>(std::sin(0.7 * n + 0.3), std::cos(0.4 * n - 0.1));
        }
        for (int k = 0; k < N; ++k) {
            std::complex<double> acc(0.0, 0.0);
            for (int n = 0; n < N; ++n) {
                double th = kTwoPi * k * n / N;
                acc += x[n] * std::complex<double>(std::cos(th), -std::sin(th));
            }
            dft[k] = acc;
        }

        init_mode(dut, 3, 0, psd, dit, 0);
        std::vector<std::complex<double>> src = x, dst(N);
        while (true) {
            uint8_t ra = (dit == 0) ? 0 : 4;
            uint8_t rb = (dit == 0) ? 1 : 5;
            uint8_t wa = (dit == 0) ? 4 : 0;
            uint8_t wb = (dit == 0) ? 5 : 1;
            uint16_t a0 = query_as(dut, ra);
            uint16_t a1 = query_as(dut, rb);
            uint16_t w0 = query_as(dut, wa);
            uint16_t w1 = query_as(dut, wb);
            uint16_t c1 = query_as(dut, 8);
            bool it_c = dut.it_comp_o != 0;
            bool fft_c = dut.fft_comp_o != 0;
            auto w = twiddle(c1);
            if (dit == 0) {
                dst[w0] = src[a0] + src[a1];
                dst[w1] = (src[a0] - src[a1]) * w;
            } else {
                auto t = w * src[a1];
                dst[w0] = src[a0] + t;
                dst[w1] = src[a0] - t;
            }
            if (it_c) {
                src = dst;
            }
            pulse_clock(dut, 3);
            if (fft_c) break;
        }
        double max_err = 0.0;
        for (int k = 0; k < N; ++k) {
            max_err = std::max(max_err, std::abs(src[k] - dft[k]));
        }
        if (max_err > 1e-10) {
            std::cerr << "FAIL R2 closed-loop dit=" << dit << " err=" << max_err << "\n";
            ++fails;
        }
    }

    // 2) Non-in-place R4 DIF (N=64, TL=5) and DIT (N=64, TL=5) driven by RTL a_o / CONST1..3
    for (int dit = 0; dit <= 1; ++dit) {
        const int N = 64;
        const int psd = (dit == 0) ? 1 : 0;
        std::vector<std::complex<double>> x(N), dft(N);
        for (int n = 0; n < N; ++n) {
            x[n] = std::complex<double>(std::cos(0.21 * n), std::sin(0.37 * n));
        }
        for (int k = 0; k < N; ++k) {
            std::complex<double> acc(0.0, 0.0);
            for (int n = 0; n < N; ++n) {
                double th = kTwoPi * k * n / N;
                acc += x[n] * std::complex<double>(std::cos(th), -std::sin(th));
            }
            dft[k] = acc;
        }

        init_mode(dut, 5, 1, psd, dit, 0);
        std::vector<std::complex<double>> src = x, dst(N);
        while (true) {
            uint8_t rbase = (dit == 0) ? 0 : 4;
            uint8_t wbase = (dit == 0) ? 4 : 0;
            uint16_t a0 = query_as(dut, rbase + 0), a1 = query_as(dut, rbase + 1);
            uint16_t a2 = query_as(dut, rbase + 2), a3 = query_as(dut, rbase + 3);
            uint16_t w0 = query_as(dut, wbase + 0), w1 = query_as(dut, wbase + 1);
            uint16_t w2 = query_as(dut, wbase + 2), w3 = query_as(dut, wbase + 3);
            auto tw1 = twiddle(query_as(dut, 8));
            auto tw2 = twiddle(query_as(dut, 9));
            auto tw3 = twiddle(query_as(dut, 10));
            bool it_c = dut.it_comp_o != 0;
            bool fft_c = dut.fft_comp_o != 0;
            auto y0 = src[a0], y1 = src[a1], y2 = src[a2], y3 = src[a3];
            const std::complex<double> neg_j(0.0, -1.0);
            if (dit == 0) {
                auto t0 = y0 + y2, t1 = y0 - y2, t2 = y1 + y3, t3 = neg_j * (y1 - y3);
                dst[w0] = t0 + t2;
                dst[w1] = (t1 + t3) * tw1;
                dst[w2] = (t0 - t2) * tw2;
                dst[w3] = (t1 - t3) * tw3;
            } else {
                auto z0 = y0, z1 = y1 * tw1, z2 = y2 * tw2, z3 = y3 * tw3;
                auto t0 = z0 + z2, t1 = z0 - z2, t2 = z1 + z3, t3 = neg_j * (z1 - z3);
                dst[w0] = t0 + t2;
                dst[w1] = t1 + t3;
                dst[w2] = t0 - t2;
                dst[w3] = t1 - t3;
            }
            if (it_c) src = dst;
            pulse_clock(dut, 3);
            if (fft_c) break;
        }
        double max_err = 0.0;
        for (int k = 0; k < N; ++k) {
            max_err = std::max(max_err, std::abs(src[k] - dft[k]));
        }
        if (max_err > 1e-10) {
            std::cerr << "FAIL R4 closed-loop dit=" << dit << " err=" << max_err << "\n";
            ++fails;
        }
    }

    // 3) Bergland RVI forward -> inverse round-trip (N=32, TL=4) driven purely by RTL a_o / KNZ/KZ
    {
        const int m = 5, N = 32;
        std::vector<double> x(N), buf(N);
        for (int n = 0; n < N; ++n) {
            x[n] = std::cos(0.31 * n) + 0.5 * std::sin(0.83 * n);
            buf[n] = x[n];
        }
        init_mode(dut, m - 1, 0, 1, 1, 12);
        int col = 0;
        while (true) {
            uint16_t a0 = query_as(dut, 12);
            bool knz = dut.even_odd_o != 0;
            uint16_t a1 = query_as(dut, 13);
            uint16_t a2 = query_as(dut, 14);
            uint16_t a3 = query_as(dut, 15);
            uint16_t c1 = query_as(dut, 8);
            bool it_c = dut.it_comp_o != 0;
            bool fft_c = dut.fft_comp_o != 0;
            if (!knz) {
                bool is_nyq_neg = (col >= 1) && ((a0 >> (m - col)) == 1);
                if (is_nyq_neg) {
                    buf[a1] = -buf[a1];
                } else {
                    double u = buf[a0], v = buf[a1];
                    buf[a0] = u + v;
                    buf[a1] = u - v;
                }
            } else {
                std::complex<double> ze(buf[a0], buf[a2]);
                std::complex<double> zo(buf[a1], buf[a3]);
                auto t = twiddle(c1) * zo;
                auto z0 = ze + t;
                auto z1 = std::conj(ze - t);
                buf[a0] = z0.real();
                buf[a1] = z0.imag();
                buf[a2] = z1.real();
                buf[a3] = z1.imag();
            }
            if (it_c) ++col;
            dut.as_i = 12;
            pulse_clock(dut, 3);
            if (fft_c) break;
        }

        // Inverse DIF RVI back to time domain
        init_mode(dut, m - 1, 0, 0, 0, 12);
        col = 0;
        while (true) {
            uint16_t a0 = query_as(dut, 12);
            bool knz = dut.even_odd_o != 0;
            uint16_t a1 = query_as(dut, 13);
            uint16_t a2 = query_as(dut, 14);
            uint16_t a3 = query_as(dut, 15);
            uint16_t c1 = query_as(dut, 8);
            bool it_c = dut.it_comp_o != 0;
            bool fft_c = dut.fft_comp_o != 0;
            int c_stg = (m - 1) - col;
            if (!knz) {
                bool is_nyq_neg = (c_stg >= 1) && ((a0 >> (m - c_stg)) == 1);
                if (is_nyq_neg) {
                    buf[a0] *= 2.0;
                    buf[a1] = -buf[a1] * 2.0;
                } else {
                    double u = buf[a0], v = buf[a1];
                    buf[a0] = u + v;
                    buf[a1] = u - v;
                }
            } else {
                std::complex<double> z0(buf[a0], buf[a1]);
                std::complex<double> z1(buf[a2], buf[a3]);
                auto ze = z0 + std::conj(z1);
                auto zo = (z0 - std::conj(z1)) * std::conj(twiddle(c1));
                buf[a0] = ze.real();
                buf[a2] = ze.imag();
                buf[a1] = zo.real();
                buf[a3] = zo.imag();
            }
            if (it_c) ++col;
            dut.as_i = 12;
            pulse_clock(dut, 3);
            if (fft_c) break;
        }
        double max_err = 0.0;
        for (int n = 0; n < N; ++n) {
            max_err = std::max(max_err, std::abs(buf[n] / N - x[n]));
        }
        if (max_err > 1e-10) {
            std::cerr << "FAIL RVI closed-loop round-trip err=" << max_err << "\n";
            ++fails;
        }
    }

    return fails;
}

} // namespace

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 2) {
        std::cerr << "Usage: Vtb_top <vectors.txt>\n";
        return 2;
    }

    std::ifstream ifs(argv[1]);
    if (!ifs) {
        std::cerr << "Cannot open " << argv[1] << "\n";
        return 2;
    }

    Vtb_top dut;
    dut.cp_i = 0;
    dut.eval();

    int cases = 0;
    int checks = 0;
    int failures = 0;
    std::string line;

    while (std::getline(ifs, line)) {
        if (line.empty()) continue;
        std::istringstream iss(line);
        unsigned cmd, tl, tsel_n, tstrb_n, r4, psd, dit, sel_n, strb_n, as_i, oe_i, a_in;
        unsigned exp_a, exp_oe, exp_it, exp_fft, exp_eo;
        if (!(iss >> cmd >> tl >> tsel_n >> tstrb_n >> r4 >> psd >> dit >> sel_n >> strb_n
                  >> as_i >> oe_i >> a_in >> exp_a >> exp_oe >> exp_it >> exp_fft >> exp_eo)) {
            std::cerr << "Malformed vector line: " << line << "\n";
            return 2;
        }

        dut.i1_i        = (cmd >> 1) & 1;
        dut.i0_i        = cmd & 1;
        dut.tl_i        = tl & 0xF;
        dut.tsel_n_i    = tsel_n & 1;
        dut.tstrb_n_i   = tstrb_n & 1;
        dut.radix4_n2_i = r4 & 1;
        dut.psd_n_i     = psd & 1;
        dut.dit_ndif_i  = dit & 1;
        dut.sel_n_i     = sel_n & 1;
        dut.strb_n_i    = strb_n & 1;
        dut.as_i        = as_i & 0xF;
        dut.oe_i        = oe_i & 1;
        dut.a_i         = a_in & 0xFFFF;
        dut.cp_i        = 0;
        dut.eval();

        ++cases;
        auto chk = [&](const char* name, unsigned got, unsigned exp) {
            ++checks;
            if (got != exp) {
                if (failures < 20) {
                    std::cerr << "MISMATCH line=" << cases << " sig=" << name
                              << " got=0x" << std::hex << got << " exp=0x" << exp << std::dec << "\n";
                }
                ++failures;
            }
        };
        chk("a_o", static_cast<unsigned>(dut.a_o), exp_a);
        chk("a_oe_o", static_cast<unsigned>(dut.a_oe_o), exp_oe);
        chk("it_comp_o", static_cast<unsigned>(dut.it_comp_o), exp_it);
        chk("fft_comp_o", static_cast<unsigned>(dut.fft_comp_o), exp_fft);
        chk("even_odd_o", static_cast<unsigned>(dut.even_odd_o), exp_eo);

        dut.cp_i = 1;
        dut.eval();
        dut.cp_i = 0;
        dut.eval();
    }

    int fft_fails = run_closed_loop_fft_checks(dut);
    failures += fft_fails;
    checks += 5;

    std::cout << "cases=" << cases << " checks=" << checks << " failures=" << failures << "\n";
    if (failures != 0) {
        std::cout << "TEST FAILED: am29540 lockstep + closed-loop FFT checks\n";
        return 1;
    }
    std::cout << "TEST PASSED: am29540 lockstep + closed-loop FFT checks\n";
    return 0;
}
