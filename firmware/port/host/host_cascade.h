/* host_cascade.h -- test-only helpers for the two-stage host plant */
#ifndef HOST_CASCADE_H
#define HOST_CASCADE_H

#include "can_protocol.h"

void   hc_reset(double vin);
void   hc_set_vin(double vin);
void   hc_step(double dt);              /* advance the two-stage plant   */
double hc_time(void);
double hc_v1(void);
double hc_v2(void);
double hc_il1(void);
double hc_il2(void);
double hc_iout(void);
void   hc_inject_cmd(const can_cmd_t *cmd);
int    hc_rx_pending(void);

#endif
