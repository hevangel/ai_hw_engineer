/* Do-nothing replacements for the parts of 86Box that intel_4x0.c refers to
 * but that the registers and the PAM map do not depend on. Written for this
 * repository; no 86Box code. spd_write_drbs does nothing, so the DRAM row
 * boundary registers are not compared. */
#include <stdint.h>

/* Every device_add() and smram_add() result: a zeroed block. */
static uint64_t dummy[8192];
void *device_add(void) { return dummy; }
void *smram_add(void) { return dummy; }

#define NOP(n) long n(void) { return 0; }
NOP(agpgart_set_aperture)
NOP(agpgart_set_gart)
NOP(cpu_set_agp_speed)
NOP(cpu_set_pci_speed)
NOP(cpu_update_waitstates)
NOP(flushmmucache)
NOP(flushmmucache_nopc)
NOP(io_removehandler)
NOP(io_sethandler)
NOP(machine_at_borapro_init)
NOP(machine_at_ibm_pc700_init)
NOP(machine_at_rc440bx_init)
NOP(machine_at_tomahawk_init)
NOP(mem_invalidate_range)
NOP(mem_mapping_disable)
NOP(mem_mapping_enable)
NOP(pci_read)
NOP(pci_write)
NOP(smram_del)
NOP(smram_disable_all)
NOP(smram_enable)
NOP(smram_enabled)
NOP(spd_write_drbs)
NOP(spd_write_drbs_with_ext)

/* Data symbols: zero-filled and larger than any of the real objects. */
#define DATA(n) uint64_t n[8192];
DATA(agpgart_device)
DATA(cpu_busspeed)
DATA(cpu_cache_ext_enabled)
DATA(cpu_multi)
DATA(cpu_state)
DATA(hasfpu)
DATA(i440bx_agp_device)
DATA(i440gx_agp_device)
DATA(i440lx_agp_device)
DATA(machine)
DATA(machines)
DATA(mem_size)
DATA(ram_low_mapping)
DATA(shadowbios)
DATA(spd_present)
