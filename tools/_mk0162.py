#!/usr/bin/env python3
"""0162: add one-line battery decision diagnostics (logging only, no new PMIC reads)."""
import os, shutil, subprocess, sys

ROOT = "/root/work/x158"
SRC = f"{ROOT}/xnu/iokit/Kernel/arm/SweetBattery.cpp"
BAK = f"{ROOT}/SweetBattery.cpp.pre0162"
OUT = "/root/work/ios16/0162-sweet-battery-decision-log.patch"

if not os.path.exists(BAK):
    shutil.copy2(SRC, BAK)

t = open(BAK, encoding="utf-8").read()

helper = '''/* 0162: one-line decision input for charging display checks (logging only;
 * reuses values already read in poll()/pollPm8150b(); no extra PMIC access). */
static void
sweet_battery_decision_log(const char *tag, uint8_t usb, uint8_t dcin,
    uint8_t path, uint8_t charger, uint8_t error, uint8_t temperature,
    unsigned state, bool capable, bool charging, bool full, int ma,
    bool currentValid, unsigned percent, unsigned mv)
{
\tstatic bool have;
\tstatic unsigned key;
\tunsigned now = ((unsigned)usb & 0x9fu) | ((unsigned)dcin & 0x10u) |
\t    (((unsigned)path & 0x59u) << 8) | (((unsigned)charger & 7u) << 16) |
\t    (((unsigned)error & 2u) << 19) | (((unsigned)temperature & 0xcu) << 19) |
\t    ((unsigned)capable << 24) | ((unsigned)charging << 25) |
\t    ((unsigned)full << 26);
\tif (have && now == key) {
\t\treturn;
\t}
\thave = true;
\tkey = now;
\tIOLog("SWEET BATTERY 0162: %s usb=%#x dcin=%#x path=%#x charger=%#x error=%#x temp=%#x state=%u capable=%d charging=%d full=%d curValid=%d ma=%d percent=%u mv=%u\\n",
\t    tag, usb, dcin, path, charger, error, temperature, state,
\t    capable ? 1 : 0, charging ? 1 : 0, full ? 1 : 0,
\t    currentValid ? 1 : 0, ma, percent, mv);
}

void
SweetBattery::publish(unsigned percent, unsigned mv, int ma, bool external,
'''
anchor = '''void
SweetBattery::publish(unsigned percent, unsigned mv, int ma, bool external,
'''
assert t.count(anchor) == 1
t = t.replace(anchor, helper, 1)

call2 = '''\tpublish(percent, mv, ma, external, capable, charging, full, true, currentValid);
\tsweet_battery_decision_log("pm8150b", usb, dcin, path, charger, error,
\t    temperature, state, capable, charging, full, ma, currentValid,
\t    percent, mv);
}
'''
anchor2 = '''\tpublish(percent, mv, ma, external, capable, charging, full, true, currentValid);
}
'''
assert t.count(anchor2) == 1
t = t.replace(anchor2, call2, 1)

call1 = '''\tpublish(full ? 100 : estimatePercent(mv), mv, ma, external, capable,
\t    charging, full, true, currentValid);
\tsweet_battery_decision_log("pm6150", usb, 0, path, charger, error,
\t    temperature, state, capable, charging, full, ma, currentValid,
\t    full ? 100 : estimatePercent(mv), mv);
}
'''
anchor1 = '''\tpublish(full ? 100 : estimatePercent(mv), mv, ma, external, capable,
\t    charging, full, true, currentValid);
}
'''
assert t.count(anchor1) == 1
t = t.replace(anchor1, call1, 1)

open(SRC, "w", encoding="utf-8").write(t)

p = subprocess.run(["diff", "-u", "--label", "a/iokit/Kernel/arm/SweetBattery.cpp",
                    "--label", "b/iokit/Kernel/arm/SweetBattery.cpp", BAK, SRC],
                   capture_output=True)
assert p.returncode == 1, p.stderr
open(OUT, "wb").write(p.stdout)
print("PATCH_BYTES", len(p.stdout))

# clean-apply dry run on a pristine copy
tdir = "/root/work/ios16/tmp0162"
subprocess.run(["rm", "-rf", tdir], check=True)
os.makedirs(f"{tdir}/iokit/Kernel/arm", exist_ok=True)
shutil.copy2(BAK, f"{tdir}/iokit/Kernel/arm/SweetBattery.cpp")
r = subprocess.run(["patch", "-p1", "--dry-run", "-d", tdir, "-i", OUT],
                   capture_output=True, text=True)
print("DRYRUN", r.returncode, r.stdout.strip(), r.stderr.strip())
sys.exit(r.returncode)
