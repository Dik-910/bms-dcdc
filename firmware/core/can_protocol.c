/* can_protocol.c -- see can_protocol.h */
#include "can_protocol.h"

uint8_t can_crc8(const uint8_t *data, unsigned len)
{
    uint8_t crc = 0xFFu;
    unsigned i, b;
    for (i = 0; i < len; ++i) {
        crc ^= data[i];
        for (b = 0; b < 8; ++b) {
            if (crc & 0x80u) {
                crc = (uint8_t)((crc << 1) ^ 0x1Du);
            } else {
                crc = (uint8_t)(crc << 1);
            }
        }
    }
    return (uint8_t)(crc ^ 0xFFu);
}

void can_cmd_encode(const can_cmd_t *cmd, uint8_t out[CAN_DLC])
{
    out[0] = (uint8_t)(((cmd->mode & 0x0Fu) << 4) | (cmd->alive & 0x0Fu));
    out[1] = (uint8_t)(cmd->ilim_chg >> 8);
    out[2] = (uint8_t)(cmd->ilim_chg & 0xFFu);
    out[3] = (uint8_t)(cmd->ilim_dsg >> 8);
    out[4] = (uint8_t)(cmd->ilim_dsg & 0xFFu);
    out[5] = cmd->vref;
    out[6] = cmd->prot;
    out[7] = can_crc8(out, 7);
}

int can_cmd_decode(const uint8_t in[CAN_DLC], can_cmd_t *cmd)
{
    if (can_crc8(in, 7) != in[7]) {
        return 0;
    }
    cmd->mode     = (uint8_t)(in[0] >> 4);
    cmd->alive    = (uint8_t)(in[0] & 0x0Fu);
    cmd->ilim_chg = (uint16_t)((in[1] << 8) | in[2]);
    cmd->ilim_dsg = (uint16_t)((in[3] << 8) | in[4]);
    cmd->vref     = in[5];
    cmd->prot     = in[6];
    return 1;
}

void can_sts_encode(const can_sts_t *sts, uint8_t out[CAN_DLC])
{
    out[0] = (uint8_t)(((sts->state & 0x0Fu) << 4) | (sts->alive & 0x0Fu));
    out[1] = (uint8_t)(sts->vbus >> 8);
    out[2] = (uint8_t)(sts->vbus & 0xFFu);
    out[3] = (uint8_t)((uint16_t)sts->ibus >> 8);
    out[4] = (uint8_t)((uint16_t)sts->ibus & 0xFFu);
    out[5] = sts->duty;
    out[6] = sts->fault;
    out[7] = can_crc8(out, 7);
}

int can_sts_decode(const uint8_t in[CAN_DLC], can_sts_t *sts)
{
    if (can_crc8(in, 7) != in[7]) {
        return 0;
    }
    sts->state = (uint8_t)(in[0] >> 4);
    sts->alive = (uint8_t)(in[0] & 0x0Fu);
    sts->vbus  = (uint16_t)((in[1] << 8) | in[2]);
    sts->ibus  = (int16_t)((in[3] << 8) | in[4]);
    sts->duty  = in[5];
    sts->fault = in[6];
    return 1;
}
