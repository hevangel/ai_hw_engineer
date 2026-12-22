# Intel iAPX 43203 — Interface Processor

Member of the [Intel iAPX 432 family](../README.md). Issue: [#482](https://github.com/hevangel/ai_hw_engineer/issues/482); family issue [#479](https://github.com/hevangel/ai_hw_engineer/issues/479).

**Status: specification written. No RTL or verification exists.** First introduced: 1981 (earliest located source dated February 1981 for the 43201/43202/43203; March 1983 preliminary data sheet for the 43204/43205, so their introduction year is unconfirmed and no earlier date is claimed).

The IP lets an ordinary microprocessor and its I/O devices reach a protected 432 system through five address windows, without weakening the object protection.

Primary sources: 171863-003 (Release 2.0/2.1), 171874-001 data sheet. Selected profile: Release 2.1. See the family [source audit](../README.md#sources) for the release decision.

Documents: [specification](spec/spec.md), with transcribed tables in `spec/*.tsv` checked by `scripts/check_ip_tables.py`.

Main gap: the Release 2 GDP manual (171860-002) was not found online. Descriptor layouts were recovered from Intel's 1981 debugger templates, but port, carrier and communication segment layouts are still missing, so message functions cannot be built yet. The part also does not share a memory format with the Release 3.2 GDP chosen for the 43201/43202.
