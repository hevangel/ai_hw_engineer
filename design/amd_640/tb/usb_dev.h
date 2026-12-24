#pragma once
#include <cstdint>
#include <vector>

struct UsbDev {                       // transaction-level function
    std::vector<uint8_t> in_data;     // bytes returned by the next IN
    std::vector<uint8_t> got;         // bytes received by OUT/SETUP
    std::vector<int> log;             // pid << 24 | dev << 16 | ep << 8 | toggle
    int respond = 0, naks = 0;
    bool busy = false, answered = false;
    size_t pos = 0;
    int resp_now = 0, seen = 0, sofs = 0;

    template <class D> void step(D &d) {
        d.usb_resp_valid = 0; d.usb_rx_valid = 0; d.usb_tx_ready = 0;
        d.eval();
        if (!d.usb_req) { busy = false; answered = false; return; }
        if (answered) return;
        const int pid = d.usb_pid;
        if (!busy) {
            busy = true; pos = 0; seen = 0;
            log.push_back(pid << 24 | d.usb_dev << 16 | d.usb_endp << 8 | d.usb_toggle);
            resp_now = respond;
            if (naks > 0) { naks--; resp_now = 1; }
        }
        if (pid == 0x69) {
            if (!d.usb_rx_ready) return;
            if (resp_now == 0 && pos < in_data.size()) {
                d.usb_rx_valid = 1; d.usb_rx_data = in_data[pos++];
            } else { d.usb_resp_valid = 1; d.usb_resp = resp_now; answered = true; }
        } else {
            if (d.usb_tx_valid) { d.usb_tx_ready = 1; got.push_back(d.usb_tx_data); seen++; }
            else if (seen == d.usb_len && ++pos > 3) {
                d.usb_resp_valid = 1; d.usb_resp = resp_now; answered = true;
            }
        }
    }
};

