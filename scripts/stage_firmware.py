"""Stage the board initialization source and apply the stage-A RFDC settings."""
from pathlib import Path
import shutil

ROOT=Path(__file__).resolve().parents[1]
BASE=ROOT.parent/'rf_awg_eth_v1'
DEST=ROOT/'software/src'
if not DEST.exists():
    shutil.copytree(BASE/'software/src',DEST)
    main=DEST/'main.c'
    text=main.read_text(encoding='utf-8-sig')
    text=text.replace('#define DAC_EXPECTED_RATE_GSPS 9.8','#define DAC_EXPECTED_RATE_GSPS 5.0')
    text=text.replace('#define DAC_FABRIC_CLOCK_HZ 612500000U','#define DAC_FABRIC_CLOCK_HZ 62500000U')
    text=text.replace('#define ADC_FABRIC_CLOCK_HZ 416666667U','#define ADC_FABRIC_CLOCK_HZ 62500000U')
    text=text.replace('DAC 9.8 GSPS','DAC 5 GSPS')
    text=text.replace('AWG READY: DAC=9800000000 real samples/s, ADC=5000000000 raw samples/s',
                      'STREAM READY: DAC=5000000000 converter samples/s, ADC=5000000000 converter samples/s')
    text=text.replace('Converter clocks and bypass datapaths are fixed in the generated bitstream.',
                      'Converter clocks and paired C2C datapaths are fixed in the generated bitstream.')
    text=text.replace('DAC x1, ADC x1, mixer bypass','DAC x10, ADC /10, paired C2C, fine NCO 0 Hz')
    needle='\tINIT_STAGE(40);'
    assert text.count(needle)==1
    checks='''
    /* Check the active converter pair against the new XSA. No live acceptance
       is implied by compiling this source. These checks run after programming. */
    for (u32 type=XRFDC_ADC_TILE;type<=XRFDC_DAC_TILE;++type) {
        for (u32 channel=0;channel<2;++channel) {
            /* High-speed ADC driver IDs are 0/1, DAC IDs are 0/2. */
            u32 block=(type==XRFDC_ADC_TILE)?channel:channel*2U;
            u32 factor=0;
            XRFdc_Mixer_Settings mixer;
            int status=(type==XRFDC_ADC_TILE)?
                XRFdc_GetDecimationFactor(&RFdcInstPtr,3,block,&factor):
                XRFdc_GetInterpolationFactor(&RFdcInstPtr,3,block,&factor);
            if (status!=XRFDC_SUCCESS || factor!=10U ||
                XRFdc_GetMixerSettings(&RFdcInstPtr,type,3,block,&mixer)!=XRFDC_SUCCESS ||
                mixer.MixerType!=XRFDC_MIXER_TYPE_FINE || mixer.MixerMode!=XRFDC_MIXER_MODE_C2C) {
                printf("STREAM INIT FAILED: paired C2C x10 configuration mismatch type=%d block=%d\\r\\n",type,block);
                return XRFDC_FAILURE;
            }
        }
    }
'''
    text=text.replace(needle,checks+needle)
    main.write_text(text,encoding='utf-8',newline='\n')
build=ROOT/'software/build';build.mkdir(parents=True,exist_ok=True)
for name in ['build_vitis_bsp.py']:
    target=build/name
    if not target.exists():target.write_bytes((BASE/'software/build'/name).read_bytes())
print('STREAM_FIRMWARE_SOURCE_STAGED')
