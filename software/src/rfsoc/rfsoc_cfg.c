/*
 * rfsoc_configure.c
 *
 *  Created on: Mar 20, 2020
 *      Author: lym
 */

/**
 * @brief Change the NCO Frequency.
 * @param usecs .
 * @return Status.
 */
#include "rfsoc_cfg.h"
#include <stdint.h>
#include <stdlib.h>
extern volatile uint32_t qmc_debug;
#include "clkwiz.h"
#include "platform_drivers.h"
uint32_t clk_wiz_addr = XPAR_CLK_WIZ_0_BASEADDR;
extern uint64_t FS;
extern spi_device lmk04828_spi;
extern uint32_t txatt[8];

/* The only entry into SetDACVOP, including sample-clock reconfiguration. */
u32 awg_set_vop_checked(XRFdc *dev, u32 ch, u32 ua, u32 *actual)
{
    u32 coupling, tile = ch / 2U, block = (ch % 2U) * 2U;
    if (ch >= 8U || !actual) return MB_BAD_ARG;
    if (ua < AWG_VOP_MIN_UA || ua > AWG_VOP_MAX_UA) return MB_OUT_OF_RANGE;
    if (XRFdc_GetCoupling(dev, XRFDC_DAC_TILE, tile, block, &coupling) != XRFDC_SUCCESS)
        return MB_RFDC_FAIL;
    if (coupling != XRFDC_LINK_COUPLING_AC) return MB_STATE_ERR;
    if (XRFdc_SetDACVOP(dev, tile, block, ua) != XRFDC_SUCCESS ||
        XRFdc_GetOutputCurr(dev, tile, block, actual) != XRFDC_SUCCESS)
        return MB_RFDC_FAIL;
    /* rfdc_v12_3 truncates twice. 43.75 uA = 175/4. */
    u32 code = (ua - 1400U) * 4U / 175U;
    if (*actual != 1400U + code * 175U / 4U) return MB_VERIFY_FAIL;
    txatt[ch] = ua;
    return MB_OK;
}

#include "spi_ctrl.h"
void my_metal_default_log_handler(enum metal_log_level level,
		const char *format, ...)
{
	char msg[1024];
	char msgOut[1048];
	char *outPtr;
	int i;

	va_list args;
	static const char *level_strs[] = {
			"metal: emergency: ",
			"metal: alert: ",
			"metal: critical: ",
			"metal: error: ",
			"metal: warning: ",
			"metal: notice: ",
			"metal: info: ",
			"metal: debug: ",
	};

	va_start(args, format);
	vsnprintf(msg, sizeof(msg), format, args);
	va_end(args);

	//replace single \n with \n\r
	outPtr = msgOut;
	for(i=0; i<1024; i++) {
		// if /n/r or /r/n combo
		if ((msg[i] == '\r' && msg[i+1] == '\n') ||
				(msg[i] == '\n' && msg[i+1] == '\r')) {
			*outPtr++ = msg[i++];
		} else if(msg[i] == '\n') {
			//if first char in string is \n, then remove
			if(i==0) {
				continue;
			} else {
				*outPtr++ = '\r';
			}
		}
		*outPtr++ = msg[i];
		if(msg[i] == 0) {
			break;
		}
	}
	//if line doesn't end with \n\r, then add it
	if( (msg[i-1] != '\n') && (msg[i-1] != '\r') ) {
		*(outPtr-1) = '\r';
		*outPtr++ = '\n';
		*outPtr++ = 0;
	}

	if (level <= METAL_LOG_EMERGENCY || level > METAL_LOG_DEBUG)
		level = METAL_LOG_EMERGENCY;

	xil_printf("%s%s", level_strs[level], msgOut);
}
u32 XRFdc_ChangeNCOFreq(XRFdc *InstancePtr, u32 Type, u32 Tile_Id, u32 Block_Id,
		double Freq_set) {
	u32 Status;
	XRFdc_Mixer_Settings Mixer_Settings;
	Status = XRFdc_GetMixerSettings(InstancePtr, Type, Tile_Id, Block_Id,
			&Mixer_Settings);
	if (Status != XRFDC_SUCCESS) {
		return XRFDC_FAILURE;
	}
	// Make sure the mixer settings update use the Tile event
	Mixer_Settings.EventSource = XRFDC_EVNT_SRC_TILE;
	Mixer_Settings.Freq = Freq_set; //unit is MHz
	Status = XRFdc_SetMixerSettings(InstancePtr, Type, Tile_Id, Block_Id,
			&Mixer_Settings);
	if (Status != XRFDC_SUCCESS) {
		return XRFDC_FAILURE;
	}
	Status = XRFdc_ResetNCOPhase(InstancePtr, Type, Tile_Id, Block_Id);
	if (Status != XST_SUCCESS)
		printf("Reset Type=%d NCO Tile#%d block%d fail\n", Type, Tile_Id,
				Block_Id);
	if (XRFdc_UpdateEvent(InstancePtr, Type, Tile_Id, Block_Id, XRFDC_EVENT_MIXER) != XRFDC_SUCCESS)
		return XRFDC_FAILURE;
	gpio_set_value(LMK_SYNC, 1);
	gpio_set_value(LMK_SYNC, 0);
	return Status;
}
u32 XRFdc_ChangeNCOPhase(XRFdc *InstancePtr, u32 Type, u32 Tile_Id,
		u32 Block_Id, double Phase_offset) {
	u32 Status;
	XRFdc_Mixer_Settings Mixer_Settings;
	Status = XRFdc_GetMixerSettings(InstancePtr, Type, Tile_Id, Block_Id,
			&Mixer_Settings);
	if (Status != XRFDC_SUCCESS) {
		return XRFDC_FAILURE;
	}
	// Make sure the mixer settings update use the Tile event
	Mixer_Settings.EventSource = XRFDC_EVNT_SRC_TILE;
	Mixer_Settings.PhaseOffset = Phase_offset; //double -180~180
	Status = XRFdc_SetMixerSettings(InstancePtr, Type, Tile_Id, Block_Id,
			&Mixer_Settings);
	if (Status != XRFDC_SUCCESS) {
		return XRFDC_FAILURE;
	}
	Status = XRFdc_ResetNCOPhase(InstancePtr, Type, Tile_Id, Block_Id);
	if (Status != XST_SUCCESS)
		printf("Reset Type=%d NCO Tile#%d block%d Phase_offset fail\n", Type,
				Tile_Id, Block_Id);
	if (XRFdc_UpdateEvent(InstancePtr, Type, Tile_Id, Block_Id, XRFDC_EVENT_MIXER) != XRFDC_SUCCESS)
		return XRFDC_FAILURE;
	gpio_set_value(LMK_SYNC, 1);
	gpio_set_value(LMK_SYNC, 0);
	return Status;
}
u32 ChangeSampleFreq(XRFdc *RFdcInstPtr, uint32_t sample_rate) {
    u32 status, actual, tile, block;
    const u32 adc_sample_rate = 5000U;
    const u32 dac_factor = 16U;
    const u32 adc_factor = 8U;
    if (sample_rate != 625000000U || sample_rate % 4U || FS != (uint64_t)adc_sample_rate * 1000000U)
        return XRFDC_FAILURE;
    for (tile = 0; tile < 4; ++tile) {
        for (block = 0; block < 2; ++block) {
            status = XRFdc_SetInterpolationFactor(RFdcInstPtr, tile, block * 2, dac_factor);
            if (status != XRFDC_SUCCESS) return status;
            status = XRFdc_SetDecimationFactor(RFdcInstPtr, tile, block, adc_factor);
            if (status != XRFDC_SUCCESS) return status;
            status = XRFdc_GetInterpolationFactor(RFdcInstPtr, tile, block * 2, &actual);
            if (status != XRFDC_SUCCESS || actual != dac_factor) return XRFDC_FAILURE;
            status = XRFdc_GetDecimationFactor(RFdcInstPtr, tile, block, &actual);
            if (status != XRFDC_SUCCESS || actual != adc_factor) return XRFDC_FAILURE;
            printf("AWG Tile%u Block%u interpolation=%u decimation=%u\n", tile, block, dac_factor, adc_factor);
        }
    }
    if (clkwiz(clk_wiz_addr, sample_rate / 4U) != 0) return XRFDC_FAILURE;
    return XRFDC_SUCCESS;
}

u32 qmc_settings(XRFdc *RFdcInstPtr, u32 Type) {
	u32 Status;
	XRFdc_QMC_Settings QMCSettingsPtr;
	for (int i = 0; i < 4; i++)
		for (int j = 0; j < 2; j++) {
			/* ADC tiles expose blocks 0/1; the configured dual DAC paths are 0/2. */
			int block = (Type == XRFDC_ADC_TILE) ? j : j * 2;
			Status = XRFdc_GetQMCSettings(RFdcInstPtr, Type, i, block,
					&QMCSettingsPtr);
			if (Status != XRFDC_SUCCESS) {
				qmc_debug = 0x10000000U | ((uint32_t)i << 16) |
						((uint32_t)block << 8) | (Status & 0xffU);
				printf("QMC get failed: type=%u tile=%d block=%d status=%d\r\n",
						Type, i, block, Status);
				return Status;
			}
			printf("tile=%d,block=%d,EnableGain=%d\n", i, j,
					QMCSettingsPtr.EnableGain);
			printf("tile=%d,block=%d,GainCorrectionFactor=%f\n", i, j,
					QMCSettingsPtr.GainCorrectionFactor);
		if(Type==XRFDC_ADC_TILE){
			QMCSettingsPtr.EnableGain = 1;
			QMCSettingsPtr.GainCorrectionFactor = 1.99;
		}
			QMCSettingsPtr.EventSource = XRFDC_EVNT_SRC_SYSREF;
			Status = XRFdc_SetQMCSettings(RFdcInstPtr, Type, i, block,
					&QMCSettingsPtr);
			if (Status != XRFDC_SUCCESS) {
				qmc_debug = 0x20000000U | ((uint32_t)i << 16) |
						((uint32_t)block << 8) | (Status & 0xffU);
				printf("QMC set failed: type=%u tile=%d block=%d status=%d\r\n",
						Type, i, block, Status);
				return Status;
			}
	}
	/* The QMC event source is SYSREF, so XRFdc_UpdateEvent() would reject it;
	 * the LMK SYNC pulse below is the required external update event. */
	gpio_set_value(LMK_SYNC, 1);
	gpio_set_value(LMK_SYNC, 0);
	for (int i = 0; i < 4; i++)
		for (int j = 0; j < 2; j++) {
			int block = (Type == XRFDC_ADC_TILE) ? j : j * 2;
			Status = XRFdc_GetQMCSettings(RFdcInstPtr, Type, i, block,
					&QMCSettingsPtr);
			if (Status != XRFDC_SUCCESS) {
				qmc_debug = 0x40000000U | ((uint32_t)i << 16) |
						((uint32_t)block << 8) | (Status & 0xffU);
				printf("QMC verify failed: type=%u tile=%d block=%d status=%d\r\n",
						Type, i, block, Status);
				return Status;
			}
			printf("tile=%d,block=%d,EnableGain=%d,Status=%d\n", i, j,
					QMCSettingsPtr.EnableGain, Status);
			printf("tile=%d,block=%d,GainCorrectionFactor=%f\n", i, j,
					QMCSettingsPtr.GainCorrectionFactor);
		}
	return Status;
}
u32 change_baseSampleFreq(XRFdc *RFdcInstPtr, uint64_t sample_rate) {
	u32 Status;
	uint32_t Tile_Id, Block_Id;
	double sample_rate_MHz = (double) sample_rate / 1e6;
	double refclk;
	if (sample_rate == 5000e6)
		refclk = 200;
	else if (sample_rate == 4915.2e6)
		refclk = 245.76;
	else
		return XRFDC_FAILURE;
	XRFdc_Mixer_Settings Mixer_Settings;
	XRFdc_GetMixerSettings(RFdcInstPtr, XRFDC_DAC_TILE, 0, 0, &Mixer_Settings);
	double freq_dac=Mixer_Settings.Freq;
	if (freq_dac * 1e6 >= FS / 2)
		freq_dac = -freq_dac;
	XRFdc_GetMixerSettings(RFdcInstPtr, XRFDC_ADC_TILE, 0, 0, &Mixer_Settings);
	double freq_adc=Mixer_Settings.Freq;
	if (freq_adc * 1e6 < (FS / 2))
		freq_adc = -freq_adc;
	XRFdc_DSA_Settings SettingsPtr;
	float rxdsa[8];
	for (int i = 0; i < 4; i++)
		for (int j = 0; j < 2; j++) {
			Status = XRFdc_GetDSA(RFdcInstPtr, i, j, &SettingsPtr);
			rxdsa[i * 2 + j] = SettingsPtr.Attenuation;
			printf("tile=%d,block=%d,Attenuation=%f,Status=%d\n", i, j,
					SettingsPtr.Attenuation, Status);
		}
	printf("****change base samplerate to %ldMHz****\n",sample_rate/1000);
	uint32_t lock;
	XRFdc_GetPLLLockStatus(RFdcInstPtr, XRFDC_ADC_TILE, 1, &lock);
	printf("XRFdc_GetPLLLockStatus XRFDC_ADC_TILE1=%d\n", lock);
	XRFdc_GetPLLLockStatus(RFdcInstPtr, XRFDC_DAC_TILE, 2, &lock);
	printf("XRFdc_GetPLLLockStatus XRFDC_DAC_TILE2=%d\n", lock);
	uint16_t FabClkDivPtr;
	XRFdc_GetFabClkOutDiv(RFdcInstPtr, XRFDC_ADC_TILE, 1, &FabClkDivPtr);
	printf("FabClkDivPtr=%d\n", FabClkDivPtr);
	lmk04828_init(&lmk04828_spi, refclk * 1e6);
	int32_t lock_pll1 = -1;
	int32_t lock_pll2 = -1;
	while (lock_pll1 != 1 || lock_pll2 != 1) {
		lock_pll1 = lmk04828_spi_read(&lmk04828_spi, 0x182) >> 1 & 0x1;
		lock_pll2 = lmk04828_spi_read(&lmk04828_spi, 0x183) >> 1 & 0x1;
		printf("read from rf1_lmk04828 pll1_lock=0x%x\n", lock_pll1);
		printf("read from rf1_lmk04828 pll2_lock=0x%x\n", lock_pll2);
	}
	printf("read from rf1_lmk04828 pll1_lock=0x%x\n", lock_pll1);
	printf("read from rf1_lmk04828 pll2_lock=0x%x\n", lock_pll2);
	mdelay(10);
	Status = lmk04828_spi_read(&lmk04828_spi, 0x184);
	printf("lmk04828_spi_rf1 0x184=%x\n", Status);
	gpio_set_value(LMK_SYNC, 0);
	mdelay(1);
	gpio_set_value(LMK_SYNC, 1);
	mdelay(1);
	gpio_set_value(LMK_SYNC, 0);
	lmk04828_update_sysref_pulse(&lmk04828_spi);
	gpio_set_value(LMK_SYNC, 0);
	lmk04828_set_sysref_shots(&lmk04828_spi, 0);
	mdelay(10);
	for (int i = 0; i < 4; i++) {
		XRFdc_Reset(RFdcInstPtr, XRFDC_DAC_TILE, i);
		XRFdc_Reset(RFdcInstPtr, XRFDC_ADC_TILE, i);
	}
	//XRFdc_DynamicPLLConfig
	Status = XRFdc_DynamicPLLConfig(RFdcInstPtr, XRFDC_ADC_TILE, 0,
	XRFDC_EXTERNAL_CLK, (double) sample_rate_MHz, (double) sample_rate_MHz);
	printf("XRFdc_DynamicPLLConfig XRFDC_ADC_TILE0 Status=%d\n", Status);
	Status = XRFdc_DynamicPLLConfig(RFdcInstPtr, XRFDC_ADC_TILE, 1,
	XRFDC_INTERNAL_PLL_CLK, (double) refclk, (double) sample_rate_MHz);
	printf("XRFdc_DynamicPLLConfig XRFDC_ADC_TILE1 Status=%d\n", Status);
	Status = XRFdc_DynamicPLLConfig(RFdcInstPtr, XRFDC_ADC_TILE, 2,
	XRFDC_EXTERNAL_CLK, (double) sample_rate_MHz, (double) sample_rate_MHz);
	printf("XRFdc_DynamicPLLConfig XRFDC_ADC_TILE2 Status=%d\n", Status);
	Status = XRFdc_DynamicPLLConfig(RFdcInstPtr, XRFDC_ADC_TILE, 3,
	XRFDC_EXTERNAL_CLK, (double) sample_rate_MHz, (double) sample_rate_MHz);
	printf("XRFdc_DynamicPLLConfig XRFDC_ADC_TILE3 Status=%d\n", Status);
	Status = XRFdc_DynamicPLLConfig(RFdcInstPtr, XRFDC_DAC_TILE, 0,
	XRFDC_EXTERNAL_CLK, (double) sample_rate_MHz, (double) sample_rate_MHz);
	printf("XRFdc_DynamicPLLConfig XRFDC_DAC_TILE0 Status=%d\n", Status);
	Status = XRFdc_DynamicPLLConfig(RFdcInstPtr, XRFDC_DAC_TILE, 1,
	XRFDC_EXTERNAL_CLK, (double) sample_rate_MHz, (double) sample_rate_MHz);
	printf("XRFdc_DynamicPLLConfig XRFDC_DAC_TILE1 Status=%d\n", Status);
	Status = XRFdc_DynamicPLLConfig(RFdcInstPtr, XRFDC_DAC_TILE, 2,
	XRFDC_INTERNAL_PLL_CLK, (double) refclk, (double) sample_rate_MHz);
	printf("XRFdc_DynamicPLLConfig XRFDC_DAC_TILE2 Status=%d\n", Status);
	Status = XRFdc_DynamicPLLConfig(RFdcInstPtr, XRFDC_DAC_TILE, 3,
	XRFDC_EXTERNAL_CLK, (double) sample_rate_MHz, (double) sample_rate_MHz);
	printf("XRFdc_DynamicPLLConfig XRFDC_DAC_TILE3 Status=%d\n", Status);
	mdelay(100);
	for (Tile_Id = 0; Tile_Id < 4; Tile_Id++) {
		Status = XRFdc_StartUp(RFdcInstPtr, XRFDC_ADC_TILE, Tile_Id);
		printf("XRFdc_StartUp XRFDC_ADC_TILE%d  Status=%d\n", Tile_Id, Status);
	}
	for (Tile_Id = 0; Tile_Id < 4; Tile_Id++) {
		Status = XRFdc_StartUp(RFdcInstPtr, XRFDC_DAC_TILE, Tile_Id);
		printf("XRFdc_StartUp XRFDC_DAC_TILE%d  Status=%d\n", Tile_Id, Status);
	}
	mdelay(100);
	XRFdc_GetPLLLockStatus(RFdcInstPtr, XRFDC_ADC_TILE, 1, &lock);
	printf("XRFdc_GetPLLLockStatus XRFDC_ADC_TILE1=%d\n", lock);
	XRFdc_GetPLLLockStatus(RFdcInstPtr, XRFDC_DAC_TILE, 2, &lock);
	printf("XRFdc_GetPLLLockStatus XRFDC_DAC_TILE2=%d\n", lock);
	XRFdc_GetFabClkOutDiv(RFdcInstPtr, XRFDC_ADC_TILE, 1, &FabClkDivPtr);
	printf("FabClkDivPtr=%d\n", FabClkDivPtr);
	print("****change base samplerate complete****\n\r");
#if 1
	uint32_t nco_nyquist;
	if (freq_dac * 1e6 < FS / 2)
		nco_nyquist = 1;
	else {
		nco_nyquist = 2;
		freq_dac = -freq_dac;
	}
	for (Tile_Id = 0; Tile_Id < 4; Tile_Id++) {
		for (Block_Id = 0; Block_Id < 2; Block_Id++) {
			Status = XRFdc_SetNyquistZone(RFdcInstPtr, XRFDC_DAC_TILE, Tile_Id,
					Block_Id * 2, nco_nyquist);
			if (Status != XST_SUCCESS)
				printf("Tile_Id=%d,Block_Id=%d,XRFdc_SetNyquistZone fail\n",
						Tile_Id, Block_Id);
			Status = XRFdc_ChangeNCOFreq(RFdcInstPtr, XRFDC_DAC_TILE, Tile_Id,
					Block_Id * 2, freq_dac);
			if (Status != XST_SUCCESS)
				printf("Tile_Id=%d,Block_Id=%d,XRFdc_ChangeNCOFreq fail\n",
						Tile_Id, Block_Id);
			Status = XRFdc_GetMixerSettings(RFdcInstPtr, XRFDC_DAC_TILE,
					Tile_Id, Block_Id * 2, &Mixer_Settings);
			if (Status != XST_SUCCESS)
				printf("Tile_Id=%d,Block_Id=%d,XRFdc_GetMixerSettings fail\n",
						Tile_Id, Block_Id);
			printf("DAC NCO frequency of Tile#%d Block%d is set to %f\n",
					Tile_Id, Block_Id, Mixer_Settings.Freq);
		}
	}
	if (freq_adc * 1e6 < (FS / 2)) {
		nco_nyquist = 1;
		freq_adc = -freq_adc;
	} else {
		nco_nyquist = 2;
		freq_adc = freq_adc;
	}
	for (Tile_Id = 0; Tile_Id < 4; Tile_Id++) {
		for (Block_Id = 0; Block_Id < 2; Block_Id++) {
			Status = XRFdc_SetNyquistZone(RFdcInstPtr, XRFDC_ADC_TILE, Tile_Id,
					Block_Id, nco_nyquist);
			if (Status != XST_SUCCESS)
				printf("Tile_Id=%d,Block_Id=%d,XRFdc_SetNyquistZone fail\n",
						Tile_Id, Block_Id);
			Status = XRFdc_ChangeNCOFreq(RFdcInstPtr, XRFDC_ADC_TILE, Tile_Id,
					Block_Id, freq_adc);
			if (Status != XST_SUCCESS)
				printf("Tile_Id=%d,Block_Id=%d,XRFdc_ChangeNCOFreq fail\n",
						Tile_Id, Block_Id);
			Status = XRFdc_GetMixerSettings(RFdcInstPtr, XRFDC_ADC_TILE,
					Tile_Id, Block_Id, &Mixer_Settings);
			if (Status != XST_SUCCESS)
				printf("Tile_Id=%d,Block_Id=%d,XRFdc_GetMixerSettings fail\n",
						Tile_Id, Block_Id);
			printf("ADC NCO frequency of Tile#%d Block%d is set to %f\n",
					Tile_Id, Block_Id, Mixer_Settings.Freq);
		}
	}

	for (int i = 0; i < 4; i++)
		for (int j = 0; j < 2; j++) {
			u32 actual = 0;
			Status = awg_set_vop_checked(RFdcInstPtr, i * 2 + j, txatt[i * 2 + j], &actual);
			if (Status != MB_OK) return XRFDC_FAILURE;
			printf("tile=%d,block=%d,XRFdc_SetDACVOP,Status=%d\n", i, j,
					Status);
			SettingsPtr.Attenuation = rxdsa[i * 2 + j];
			Status = XRFdc_SetDSA(RFdcInstPtr, i, j, &SettingsPtr);
			Status = XRFdc_GetDSA(RFdcInstPtr, i, j, &SettingsPtr);
			printf("tile=%d,block=%d,Attenuation=%f,Status=%d\n", i, j,
					SettingsPtr.Attenuation, Status);
		}
	Status = qmc_settings(RFdcInstPtr, XRFDC_ADC_TILE);
#endif
	return Status;
}

static u32 awg_nco_block(u32 target, u32 *type, u32 *tile, u32 *block)
{
	if (!type || !tile || !block || target > 3U) return MB_BAD_ARG;
	*tile = 3U;
	if (target < 2U) {
		*type = XRFDC_DAC_TILE;
		*block = target == 0U ? 0U : 2U;
	} else {
		*type = XRFDC_ADC_TILE;
		*block = target - 2U;
	}
	return MB_OK;
}

static int32_t awg_freq_to_khz(double freq_mhz)
{
	return (int32_t)(freq_mhz * 1000.0 + (freq_mhz >= 0.0 ? 0.5 : -0.5));
}

static u32 awg_nco_one_set(XRFdc *dev, u32 type, u32 tile, u32 block,
		int32_t freq_khz, int32_t *actual_khz, u32 *nyquist)
{
	XRFdc_Mixer_Settings mixer;
	double abs_khz = freq_khz < 0 ? -(double)freq_khz : (double)freq_khz;
	u32 zone = abs_khz <= 2500000.0 ? 1U : 2U;
	if (XRFdc_SetNyquistZone(dev, type, tile, block, zone) != XRFDC_SUCCESS ||
		XRFdc_GetMixerSettings(dev, type, tile, block, &mixer) != XRFDC_SUCCESS)
		return MB_RFDC_FAIL;
	mixer.EventSource = XRFDC_EVNT_SRC_TILE;
	mixer.Freq = (double)freq_khz / 1000.0;
	if (XRFdc_SetMixerSettings(dev, type, tile, block, &mixer) != XRFDC_SUCCESS ||
		XRFdc_ResetNCOPhase(dev, type, tile, block) != XRFDC_SUCCESS ||
		XRFdc_UpdateEvent(dev, type, tile, block, XRFDC_EVENT_MIXER) != XRFDC_SUCCESS ||
		XRFdc_GetMixerSettings(dev, type, tile, block, &mixer) != XRFDC_SUCCESS)
		return MB_RFDC_FAIL;
	*actual_khz = awg_freq_to_khz(mixer.Freq);
	*nyquist = zone;
	if (llabs((long long)*actual_khz - (long long)freq_khz) >= 1LL)
		return MB_VERIFY_FAIL;
	return MB_OK;
}

u32 awg_mbox_nco_get(XRFdc *dev, u32 target, int32_t *freq_khz, u32 *nyquist)
{
	u32 type, tile, block;
	XRFdc_Mixer_Settings mixer;
	u32 rc = awg_nco_block(target, &type, &tile, &block);
	if (rc != MB_OK || !freq_khz || !nyquist) return MB_BAD_ARG;
	if (XRFdc_GetMixerSettings(dev, type, tile, block, &mixer) != XRFDC_SUCCESS ||
		XRFdc_GetNyquistZone(dev, type, tile, block, nyquist) != XRFDC_SUCCESS)
		return MB_RFDC_FAIL;
	*freq_khz = awg_freq_to_khz(mixer.Freq);
	return MB_OK;
}

u32 awg_mbox_nco_set(XRFdc *dev, u32 target, int32_t freq_khz,
		int32_t *actual_khz, u32 *nyquist)
{
	u32 type, tile, block, rc;
	int32_t actual;
	u32 zone;
	if (target == 0xffU) {
		static const u32 types[4] = {XRFDC_DAC_TILE, XRFDC_DAC_TILE,
			XRFDC_ADC_TILE, XRFDC_ADC_TILE};
		static const u32 blocks[4] = {0U, 2U, 0U, 1U};
		static const int sign[4] = {1, 1, -1, -1};
		for (u32 i = 0; i < 4U; ++i) {
			rc = awg_nco_one_set(dev, types[i], 3U, blocks[i], sign[i] * freq_khz, &actual, &zone);
			if (rc != MB_OK) return rc;
			if (i == 0U) { if (actual_khz) *actual_khz = actual; if (nyquist) *nyquist = zone; }
		}
		return MB_OK;
	}
	rc = awg_nco_block(target, &type, &tile, &block);
	if (rc != MB_OK || !actual_khz || !nyquist) return MB_BAD_ARG;
	return awg_nco_one_set(dev, type, tile, block, freq_khz, actual_khz, nyquist);
}

u32 awg_mbox_dsa_get(XRFdc *dev, u32 channel, u32 *attenuation_tenth_db)
{
	XRFdc_DSA_Settings settings;
	if (channel >= 8U || !attenuation_tenth_db) return MB_BAD_ARG;
	if (XRFdc_GetDSA(dev, channel / 2U, channel % 2U, &settings) != XRFDC_SUCCESS)
		return MB_RFDC_FAIL;
	*attenuation_tenth_db = (u32)(settings.Attenuation * 10.0f + 0.5f);
	return MB_OK;
}

u32 awg_mbox_dsa_set(XRFdc *dev, u32 channel, u32 attenuation_tenth_db,
		u32 *actual_tenth_db)
{
	XRFdc_DSA_Settings settings;
	if (channel >= 8U || attenuation_tenth_db > 270U || !actual_tenth_db) return MB_BAD_ARG;
	settings.DisableRTS = 1U;
	settings.Attenuation = (float)attenuation_tenth_db / 10.0f;
	if (XRFdc_SetDSA(dev, channel / 2U, channel % 2U, &settings) != XRFDC_SUCCESS ||
		XRFdc_GetDSA(dev, channel / 2U, channel % 2U, &settings) != XRFDC_SUCCESS)
		return MB_RFDC_FAIL;
	*actual_tenth_db = (u32)(settings.Attenuation * 10.0f + 0.5f);
	return *actual_tenth_db == attenuation_tenth_db ? MB_OK : MB_VERIFY_FAIL;
}
