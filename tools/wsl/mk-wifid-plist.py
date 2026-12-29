#!/usr/bin/env python3
"""Enable wifid on a port where the device tree has no 'wlan'/'marconi-wifi' node.

Usage: mk-wifid-plist.py DB_IN DB_OUT WIFID_PLIST_IN WIFID_PLIST_OUT

The stock com.apple.wifid job carries _LimitLoadToDeviceTree = ['wlan','marconi-wifi'],
so launchd never loads it unless the device tree has one of those nodes. HakiOS/apollo's
userland/mkjobs.py strips the same key (line 275: job.pop('_LimitLoadToDeviceTree', None)).
This edits both the launchd database (System/Library/xpc/launchd.plist) and the on-disk
job plist (System/Library/LaunchDaemons/com.apple.wifid.plist).
"""
import plistlib
import sys

db_in, db_out, wl_in, wl_out = sys.argv[1:5]
KEY = '/System/Library/LaunchDaemons/com.apple.wifid.plist'

with open(db_in, 'rb') as f:
    db = plistlib.load(f)
jobs = db.get('LaunchDaemons', {})
job = jobs.get(KEY)
if job is None:
    raise SystemExit('wifid job not in DB: ' + KEY)
had = job.pop('_LimitLoadToDeviceTree', None)
print('DB: removed _LimitLoadToDeviceTree =', had, '; Disabled =', job.get('Disabled'),
      '; RunAtLoad =', job.get('RunAtLoad'))
with open(db_out, 'wb') as f:
    plistlib.dump(db, f, fmt=plistlib.FMT_BINARY)

with open(wl_in, 'rb') as f:
    wl = plistlib.load(f)
had2 = wl.pop('_LimitLoadToDeviceTree', None)
print('plist: removed _LimitLoadToDeviceTree =', had2)
with open(wl_out, 'wb') as f:
    plistlib.dump(wl, f, fmt=plistlib.FMT_BINARY)

print('wrote', db_out, len(open(db_out, 'rb').read()), 'bytes; job limit now', job.get('_LimitLoadToDeviceTree'))
print('wrote', wl_out, len(open(wl_out, 'rb').read()), 'bytes; limit now', wl.get('_LimitLoadToDeviceTree'))
