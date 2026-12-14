/* host_board.h -- test-only helpers for the host port */
#ifndef HOST_BOARD_H
#define HOST_BOARD_H

#include "can_protocol.h"

void   hb_reset(double vin);
void   hb_step(double dt);              /* advance the switching plant  */
double hb_time(void);
double hb_vout(void);
double hb_il(void);
void   hb_inject_cmd(const can_cmd_t *cmd);   /* virtual BMS -> RX queue */
int    hb_rx_pending(void);

#endif
