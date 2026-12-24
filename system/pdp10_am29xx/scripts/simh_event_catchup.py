#!/usr/bin/env python3
"""Keep late counts in SIMH's event queue (see build_simh_oracle.sh).

In sim_process_event, when the event at the head of the queue is processed
k counts after it fell due, SIMH set the time to the next event to that
event's full delta, dropping the k counts, and later cleared the remaining
catch-up. This edit makes the next event due at its own time (delta minus
the k counts) and carries any further lateness to the event after it.

Usage: simh_event_catchup.py SCP_C
"""
import sys

OLD1 = """        if (sim_interval_catchup < 0)
            sim_interval = -sim_interval_catchup;
        sim_interval += sim_interval_catchup + sim_clock_queue->time;
"""
NEW1 = """        /* Oracle build: the next event stays due at its own time; the
           counts by which this one was late are kept, not dropped. */
        sim_interval = sim_interval_catchup + sim_clock_queue->time;
        sim_interval_catchup = (sim_interval < 0) ? sim_interval : 0;
"""
OLD2 = """    if (sim_interval_catchup < -1) {
        sim_interval_catchup += sim_clock_queue->time;
        sim_time += sim_clock_queue->time;
        sim_rtime += sim_clock_queue->time;
        }
    else
        sim_interval_catchup = 0;
"""


def main(path):
    raw = open(path, "rb").read()
    crlf = b"\r\n" in raw
    text = raw.decode("latin-1").replace("\r\n", "\n")
    if NEW1 in text:
        print(f"{path}: already patched")
        return 0
    if text.count(OLD1) != 1 or text.count(OLD2) != 1:
        raise SystemExit(f"{path}: event-queue code not as expected")
    text = text.replace(OLD1, NEW1).replace(OLD2, "")
    if crlf:
        text = text.replace("\n", "\r\n")
    open(path, "wb").write(text.encode("latin-1"))
    print(f"{path}: patched")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
