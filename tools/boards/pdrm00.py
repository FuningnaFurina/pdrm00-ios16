"""OPPO Reno5 Pro+ 5G (PDRM00, Qualcomm SM8250 / Snapdragon 865, kona).

Every address below is either taken from this phone's own device tree
(device-report/fdt.dtb, see docs/06) or from the pdx203 port, which is the
same SoC. Items still unverified are marked UNVERIFIED and left off.
"""

NAME = 'pdrm00'
COMPATIBLE = ['oppo,pdrm00', 'qcom,sm8250']

# Kernel-managed RAM: bank 1 of our FDT (/memory@180000000, 0x1_8000_0000 +
# 0x1_0000_0000) is the only bank with no reserved-memory carve-outs at all.
PHYS_BASE = 0x180000000
MEM_SIZE = 0x100000000
HIGH_PHYS_BASE = PHYS_BASE
HIGH_MEM_SIZE = MEM_SIZE

GICD, GICD_SIZE = 0x17a00000, 0x10000
GICR, GICR_SIZE = 0x17a60000, 0x100000

# cont_splash_region@9c000000, same carve-out as pdx203. Panel is
# oppo20135samsung_amb655xl08 1080x2400 command mode, 4 bytes per pixel.
FB, FB_SIZE = 0x9c000000, 0x2300000
FB_W, FB_H, FB_STRIDE = 1080, 2400, 1080 * 4

UFS, UFS_SIZE = 0x01d84000, 0x3000
TIMEBASE = 19200000
# /timer has interrupts = <1 11 0xff08>; GIC INTID = PPI 11 + 16 = 27.
VTIMER_INTID = 27

# 8x qcom,kryo (SM8250: 4x A55 + 3x A77 + 1x prime), MPIDR Aff1 = core.
CPU_COMPATIBLE = 'qcom,kryo585'
CPU_HZ = [1804800000] * 4 + [2419200000] * 3 + [2841600000]

ECID = 0x0163_0f5f_0a00_c0de

# PM8150 PON (same PMIC family as kona). UNVERIFIED on this board: the pin
# assignments are the kona defaults.
KEYS = dict(pon_ppid=0x008, gpio_ppid=0x0c0, gpio_base=0xc000,
            gpio_key=2, resin_key=1)

# Samsung S6SY792 in-cell touch at i2c@a94000 (0x48), reset GPIO 38,
# irq GPIO 39. Enable once the kernel reaches the driver (M4).
TOUCH = None
# UNVERIFIED: the PM8150 USB PHYs match kona, but the dwc3/qu scratch
# addresses on this board are not read out of the FDT yet.
USB = None
# GPU/MDP: not needed before the framebuffer console (M3).
MDP = None
