# Source lists, relative to the repository root. Sourced by the run scripts.
core=design/intel_80386/intel_80386dx/src
x87=design/intel_8087/src
pipeline=design/intel_80486dx/src
member=design/cyrix_cx5x86/cyrix_cx5x86
includes=("-I$core" "-I$x87")
chip=("$core"/intel_80386_{pkg,decode,divider}.sv
      "$x87"/intel_8087{_alu,_trans,}.sv
      "$pipeline"/intel_80486dx{_prefetch,_write_buffer,_irq_gate,_task_switch,,_page_walk}.sv
      "$member"/src/cyrix_cx5x86{_config,_bpu,_prefetch,_l1,}.sv)
