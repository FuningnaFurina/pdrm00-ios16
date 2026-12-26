#!/usr/bin/env python3
# Symbolize SMP sample lines from serial-root26.txt (addresses are slid; subtract the logged slide).
# usage: _smp_sym26.py [sample numbers comma separated] [procs comma separated]
import mmap, struct, bisect, sys, re

D = '/root/work/ios16/stage/System/Library/Caches/com.apple.dyld/'
LOG = '/mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00/logs/serial-root26.txt'
IMG = '/root/work/ios16/images.txt'

f = open(D + 'dyld_shared_cache_arm64.symbols', 'rb')
mm = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
base = 0xE980; end = 0x84E5AB0; SP = 0x84E5AB0
syms = []
for j in range(0, end - base - 16, 16):
    n_strx, n_type, n_sect, n_desc, n_value = struct.unpack_from('<IBBHQ', mm, base + j)
    if n_value == 0 or n_type == 0:
        continue
    e = mm.find(b'\0', SP + n_strx)
    if e < 0 or e - SP - n_strx > 400:
        continue
    try:
        s = mm[SP + n_strx:e].decode('utf-8')
    except Exception:
        continue
    syms.append((n_value, s))
syms.sort()
addrs = [s[0] for s in syms]

imgs = []
for line in open(IMG):
    p = line.split()
    if len(p) >= 3:
        try:
            a = int(p[0], 16); b = int(p[1], 16)
        except ValueError:
            continue
        imgs.append((a, b, p[2]))
imgs.sort()
istarts = [i[0] for i in imgs]

def img_of(x):
    i = bisect.bisect_right(istarts, x) - 1
    if i >= 0 and x < imgs[i][1]:
        return imgs[i], x - imgs[i][0]
    return None

def sym(x):
    if x == 0:
        return None
    io = img_of(x)
    i = bisect.bisect_right(addrs, x) - 1
    s = None
    if i >= 0:
        v, name = syms[i]
        vio = img_of(v)
        if io and vio and vio[0] == io[0]:
            s = '%s + 0x%x' % (name, x - v)
    if io:
        name = io[0][2].split('/')[-1]
        base = '%s + 0x%x' % (name, io[1])
        return base + (' | ' + s if s else '')
    return s or '?'

samples = {}
cur = None
proc = None
pat = re.compile(r'^SMP (\S+)\[(\d+)\] slide (0x[0-9a-f]+) mh (0x[0-9a-f]+)')
tpat = re.compile(r'^SMP (\S+) t(\d+) pc (\S+) lr (\S+) sp (\S+) bt(.*)$')
for line in open(LOG, 'rb'):
    line = line.decode('utf-8', 'replace').rstrip('\r\n')
    if not line.startswith('SMP '):
        continue
    if line.startswith('SMP --- sample'):
        try:
            cur = int(line.split()[-1]); samples[cur] = []; proc = None
        except ValueError:
            pass
        continue
    if cur is None:
        continue
    m = pat.match(line)
    if m:
        proc = {'name': m.group(1), 'pid': int(m.group(2)), 'slide': int(m.group(3), 16), 'mh': int(m.group(4), 16), 'threads': []}
        samples[cur].append(proc)
        continue
    m = tpat.match(line)
    if m and proc is not None:
        th = m.group(2)
        vals = [m.group(3), m.group(4)]
        bt = m.group(6).split()
        proc['threads'].append((th, vals, bt))

want_s = None; want_p = None
if len(sys.argv) > 1 and sys.argv[1] not in ('-1', ''):
    want_s = set(int(x) for x in sys.argv[1].split(','))
if len(sys.argv) > 2 and sys.argv[2]:
    want_p = set(sys.argv[2].split(','))

def rv(x, slide):
    try:
        v = int(x, 16)
    except ValueError:
        return 0
    return v - slide if v else 0

for sn in sorted(samples):
    if want_s is not None and sn not in want_s:
        continue
    print('===== sample %d =====' % sn)
    for p in samples[sn]:
        if want_p is not None and p['name'] not in want_p:
            continue
        print('-- %s[%d] slide=%#x threads=%d' % (p['name'], p['pid'], p['slide'], len(p['threads'])))
        for th, vals, bt in p['threads']:
            pc = rv(vals[0], p['slide']); lr = rv(vals[1], p['slide'])
            if pc == 0:
                print('  t%s: (dead)' % th)
                continue
            print('  t%s pc %s' % (th, sym(pc)))
            print('     lr %s' % sym(lr))
            n = 0
            for b in bt:
                if b == '0x0':
                    break
                v = rv(b, p['slide'])
                print('     bt%02d %s' % (n, sym(v)))
                n += 1
