#include <vpi_user.h>
extern "C" {
static PLI_INT32 started(p_cb_data data) { (void)data; vpi_printf("VPI CXX AUDIT PASS\n"); return 0; }
static void register_audit(void) { s_cb_data cb={}; cb.reason=cbStartOfSimulation; cb.cb_rtn=started; vpi_register_cb(&cb); }
void (*vlog_startup_routines[])(void)={register_audit,0};
}
