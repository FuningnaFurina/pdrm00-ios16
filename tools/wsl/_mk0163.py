#!/usr/bin/env python3
# 0163: read-only SMB5 charger control/watchdog register log, hooked to the
# 0162 decision-log emission (so it prints at boot and whenever the decision
# key changes, e.g. cable unplug/replug). No register writes.
import io

P = "/root/work/x158/xnu/iokit/Kernel/arm/SweetBattery.cpp"
s = io.open(P, encoding="utf-8").read()

if "SWEET BATTERY 0163" in s:
    print("already applied")
    raise SystemExit(0)

anchor_fn = "}\n\nvoid\nSweetBattery::publish("
assert anchor_fn in s, "publish anchor missing"

new_fn = r'''}

/* 0163: read-only SMB5 charger control / watchdog registers, for the
 * state=7 DISABLE_CHARGE diagnosis (is charge-enable software controlled or
 * already commanded on, and did the bootloader's charger watchdog bite?).
 * Register map (smb5-reg.h): 0x1042 CHARGING_ENABLE_CMD (bit0),
 * 0x1051 CHGR_CFG2 (bit0 CHARGER_INHIBIT), 0x1651 WD_CFG (bit7 AFP trigger,
 * bit6 bark int en, bit1 wdog en on plugin), 0x1653 SNARL_BARK_BITE_WD_CFG
 * (bit7 bite disables charging), 0x100b BATTERY_CHARGER_STATUS_5
 * (open-drain enable bits trickle/pre/fullon).  Read only. */
static void
sweet_battery_charger_ctrl_log(void)
{
	uint8_t en = 0, cfg2 = 0, wdcfg = 0, snarl = 0, st5 = 0;
	bool ok = !sweet_spmi_read(2, 0x1042, &en) &&
	    !sweet_spmi_read(2, 0x1051, &cfg2) &&
	    !sweet_spmi_read(2, 0x1651, &wdcfg) &&
	    !sweet_spmi_read(2, 0x1653, &snarl) &&
	    !sweet_spmi_read(2, 0x100b, &st5);
	IOLog("SWEET BATTERY 0163: pm8150b ctrl ok=%d en_cmd=%#x chgr_cfg2=%#x wd_cfg=%#x snarl=%#x status5=%#x\n",
	    ok ? 1 : 0, en, cfg2, wdcfg, snarl, st5);
}

void
SweetBattery::publish('''

s = s.replace(anchor_fn, new_fn, 1)

anchor_call = '''	    temperature, state, capable, charging, full, ma, currentValid,
	    percent, mv);
}

void
SweetBattery::timerFired('''
assert anchor_call in s, "pollPm8150b decision call anchor missing"

new_call = '''	    temperature, state, capable, charging, full, ma, currentValid,
	    percent, mv);
	sweet_battery_charger_ctrl_log();
}

void
SweetBattery::timerFired('''

s = s.replace(anchor_call, new_call, 1)
io.open(P, "w", encoding="utf-8").write(s)
print("patched SweetBattery.cpp")
