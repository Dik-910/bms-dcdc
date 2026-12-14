/* can_protocol.h -- DC_CMD / DC_STS codec, byte-exact with docs/can_protocol.md
 *
 * Frame ID: 0x18FF0020 (BMS -> DC-DC), 0x18FF0010 (DC-DC -> BMS),
 * 8 data bytes, CRC-8/SAE-J1850 over bytes 0..6.
 */
#ifndef CAN_PROTOCOL_H
#define CAN_PROTOCOL_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define CAN_ID_DC_CMD 0x18FF0020u
#define CAN_ID_DC_STS 0x18FF0010u
#define CAN_DLC       8u

/* state field of DC_STS */
enum {
    DC_STATE_INIT  = 0,
    DC_STATE_READY = 1,
    DC_STATE_RUN   = 2,
    DC_STATE_FAULT = 3
};

/* fault bits of DC_STS */
#define DC_FAULT_HB_LOST 0x01u
#define DC_FAULT_OVP     0x02u
#define DC_FAULT_OCP     0x04u
#define DC_FAULT_OTP     0x08u
#define DC_FAULT_DRV     0x10u

/* prot bits of DC_CMD (same bit order as bms-node BMS_F_*) */
#define DC_PROT_OV 0x01u
#define DC_PROT_UV 0x02u
#define DC_PROT_OC 0x04u
#define DC_PROT_OD 0x08u
#define DC_PROT_OT 0x10u
#define DC_PROT_UT 0x20u

typedef struct {
    uint8_t  mode;       /* 0 STOP, 1 BUCK, 2 BOOST, 3 MIX         */
    uint8_t  alive;      /* 0..15, increments every frame          */
    uint16_t ilim_chg;   /* 0.1 A/LSB, allowed charge current      */
    uint16_t ilim_dsg;   /* 0.1 A/LSB, allowed discharge current   */
    uint8_t  vref;       /* 0.5 V/LSB, 0 = stop request            */
    uint8_t  prot;       /* protection bit mask                    */
} can_cmd_t;

typedef struct {
    uint8_t  state;      /* DC_STATE_*                             */
    uint8_t  alive;      /* 0..15, increments every status frame   */
    uint16_t vbus;       /* 0.1 V/LSB                              */
    int16_t  ibus;       /* 0.1 A/LSB, positive = output           */
    uint8_t  duty;       /* 0.4 %/LSB                              */
    uint8_t  fault;      /* DC_FAULT_*                             */
} can_sts_t;

/* CRC-8/SAE-J1850: poly 0x1D, init 0xFF, xorout 0xFF. */
uint8_t can_crc8(const uint8_t *data, unsigned len);

void can_cmd_encode(const can_cmd_t *cmd, uint8_t out[CAN_DLC]);
int  can_cmd_decode(const uint8_t in[CAN_DLC], can_cmd_t *cmd);   /* 1 = CRC ok */

void can_sts_encode(const can_sts_t *sts, uint8_t out[CAN_DLC]);
int  can_sts_decode(const uint8_t in[CAN_DLC], can_sts_t *sts);   /* 1 = CRC ok */

/* Helpers used by the app layer. */
static inline uint16_t can_vref_decivolts(uint8_t raw) { return (uint16_t)raw * 5u; }
static inline uint8_t  can_vref_raw(double volts)
{
    int r = (int)(volts / 0.5 + 0.5);
    if (r < 0) r = 0;
    if (r > 255) r = 255;
    return (uint8_t)r;
}

#ifdef __cplusplus
}
#endif
#endif /* CAN_PROTOCOL_H */
