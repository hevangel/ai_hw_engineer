/* Do-nothing replacements for the parts of 86Box that via_apollo.c and
 * via_pipc.c call but that configuration-space behaviour does not depend on.
 * Written for this repository; no 86Box code. Symbols the oracle observes are
 * in oracle.c. */
#include <stdint.h>

/* Every device_add() result: a zeroed block the caller may keep. */
static uint64_t dummy[8192];
void *device_add(void) { return dummy; }
void *device_add_inst(void) { return dummy; }
void *device_add_params(void) { return dummy; }
void *smram_add(void) { return dummy; }
void *gameport_add(void) { return dummy; }
void *io_trap_add(void) { return dummy; }
uint64_t ddma_device[8192];
void *machine_get_kbc_device(void) { return dummy; }

#define NOP(n) long n(void) { return 0; }
NOP(ac97_via_read_status) NOP(ac97_via_remap_audio_codec) NOP(ac97_via_remap_audio_sgd)
NOP(ac97_via_remap_modem_codec) NOP(ac97_via_remap_modem_sgd) NOP(ac97_via_set_irq_hook)
NOP(ac97_via_set_slot) NOP(ac97_via_write_control) NOP(acpi_gp_timer_timeout)
NOP(acpi_init_gporeg) NOP(acpi_raise_smi) NOP(acpi_set_irq_line) NOP(acpi_set_irq_mode)
NOP(acpi_set_nvr) NOP(acpi_set_sci_hook) NOP(acpi_set_slot) NOP(acpi_set_timer32)
NOP(acpi_set_trap_update) NOP(acpi_set_via_pri_irq) NOP(acpi_update_io_mapping)
NOP(agpgart_set_aperture) NOP(agpgart_set_gart) NOP(cpu_set_agp_speed)
NOP(cpu_set_isa_pci_div) NOP(cpu_set_isa_speed) NOP(cpu_set_pci_speed)
NOP(ddma_update_io_mapping) NOP(dma_alias_set) NOP(flushmmucache) NOP(flushmmucache_nopc)
NOP(gameport_remap) NOP(ide_set_base_addr) NOP(io_removehandler) NOP(io_set_claim)
NOP(io_sethandler) NOP(io_trap_remap) NOP(io_trap_remove) NOP(ioapic_chip_irq)
NOP(ioapic_set_window_enabled) NOP(mpu401_change_addr) NOP(mpu401_setirq) NOP(nmi_raise)
NOP(nvr_at_handler) NOP(nvr_via_wp_set) NOP(pci_enable_mirq) NOP(pci_irq)
NOP(pci_set_irq_level) NOP(pci_write) NOP(pic_elcr_io_handler) NOP(pic_set_shadow)
NOP(sb_ct1345_mixer_read) NOP(sb_ct1345_mixer_write) NOP(sb_dsp_setaddr)
NOP(sb_dsp_setdma8) NOP(sb_dsp_setirq) NOP(sb_get_buffer_sbpro) NOP(sbpro_filter_cd_audio)
NOP(sff_bus_master_handler) NOP(sff_bus_master_reset) NOP(sff_set_irq_mode)
NOP(sff_set_irq_pin) NOP(sff_set_slot) NOP(smbus_piix4_remap) NOP(smbus_piix4_setclock)
NOP(smi_raise) NOP(smram_del) NOP(smram_disable_all) NOP(smram_enable)
NOP(sound_set_cd_audio_filter) NOP(sound_source_add_stream) NOP(sound_source_remove)
NOP(spd_write_drbs) NOP(timer_add) NOP(timer_on_auto) NOP(timer_stop)
NOP(uhci_legsup_event) NOP(uhci_legsup_kbc_armed) NOP(uhci_legsup_kbc_cycle)
NOP(uhci_legsup_write_c0) NOP(uhci_set_babble_keep_port) NOP(uhci_set_bus_master)
NOP(uhci_set_irq_handler) NOP(uhci_set_present) NOP(uhci_update_io_mapping)
NOP(vt82c686_hwm_write) NOP(vt82c686_sio_write) NOP(warning)
NOP(ide_handlers) NOP(machine_at_6via90ap_init)

/* Data symbols: zero-filled and larger than any of the real objects. */
#define DATA(n) uint64_t n[8192];
DATA(ac97_via_device) DATA(acpi_via_596b_device) DATA(acpi_via_device)
DATA(agpgart_device) DATA(cpu_busspeed) DATA(cpu_events) DATA(cpu_state) DATA(dma)
DATA(dma_e) DATA(gameport_sio_device) DATA(ide_drives)
DATA(kbc_at_device) DATA(machine) DATA(machines)
DATA(nvr_at_device) DATA(piix4_smbus_device) DATA(port_92_pci_device)
DATA(sb_pro_compat_device) DATA(sff8038i_device) DATA(shadowbios) DATA(shadowbios_write)
DATA(usb_device) DATA(via_apro_agp_device) DATA(via_mvp3_agp_device)
DATA(via_smbus_device) DATA(via_vp3_agp_device) DATA(via_vt82c686_hwm_device)
DATA(via_vt82c686_sio_device) DATA(via_vt8601_agp_device)
