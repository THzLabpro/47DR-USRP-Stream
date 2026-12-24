/*
 * rfsoc_configure.h
 *
 *  Created on: Mar 20, 2020
 *      Author: lym
 */

#ifndef SRC_RFSOC_RFSOC_CFG_H_
#define SRC_RFSOC_RFSOC_CFG_H_
#include <stdint.h>
#include "xrfdc.h"
#define AWG_VOP_MIN_UA 2250U
#define AWG_VOP_MAX_UA 20000U  /* 2.5 V DAC_AVTT */
enum awg_mbox_error { MB_OK, MB_UNSUPPORTED_OP, MB_BAD_ARG, MB_OUT_OF_RANGE,
                      MB_RFDC_FAIL, MB_STATE_ERR, MB_VERIFY_FAIL };
u32 awg_set_vop_checked(XRFdc *dev, u32 ch, u32 ua, u32 *actual);
u32 awg_mbox_nco_get(XRFdc *dev, u32 target, int32_t *freq_khz, u32 *nyquist);
u32 awg_mbox_nco_set(XRFdc *dev, u32 target, int32_t freq_khz, int32_t *actual_khz, u32 *nyquist);
u32 awg_mbox_dsa_get(XRFdc *dev, u32 channel, u32 *attenuation_tenth_db);
u32 awg_mbox_dsa_set(XRFdc *dev, u32 channel, u32 attenuation_tenth_db, u32 *actual_tenth_db);
#define FIFODISABLE 0
#define FIFOENABLE 1
void my_metal_default_log_handler(enum metal_log_level level,
		const char *format, ...);
u32 XRFdc_ChangeNCOFreq(XRFdc *InstancePtr, u32 Type, u32 Tile_Id, u32 Block_Id,
		double Freq_set);
u32 XRFdc_ChangeNCOPhase(XRFdc *InstancePtr, u32 Type, u32 Tile_Id,
		u32 Block_Id, double Phase_offset);
u32 ChangeSampleFreq(XRFdc *RFdcInstPtr, uint32_t sample_rate);
u32 qmc_settings(XRFdc *RFdcInstPtr, u32 type);
u32 change_baseSampleFreq(XRFdc *RFdcInstPtr, uint64_t sample_rate);
#endif /* SRC_RFSOC_RFSOC_CFG_H_ */
