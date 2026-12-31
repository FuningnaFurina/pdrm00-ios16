# M11 BT W2 gap: why `bluetoothd` cannot find the controller

Date: 2027-01-01. Research only: no patch, device, CI, boot or root-image change was made. Scripts/artifacts: `.tmp/bt-w2-gap/` (`va-aks.sh`, `va-exec-context.sh`, `find-apollo.py`, `read-bt-plist.py`, `gen-vh.py`, `build-vh.ps1`, `vh-cmdline.txt`, disassembly helpers).

## TL;DR

The failing boot (`logs/serial-vb-r2.txt`) did **not** use the good boot args. Its line 1054 is:

```
... sweetht=3 sweetbt=5 sweetinject=/usr/local/lib/libsweet-bt.dylib:bluetoothd,BlueTool sweetnull=backboardd,SpringBoard,bluetoothd,BlueTool
```

`sweetbt=5` stops the kernel Bluetooth sequence at step 5; it never runs step 6, so `SweetBluetoothPublish()` never registers the `bluetooth` IOKit service and never prints `THE RADIO IS UP`. `bluetoothd` therefore finds no `bluetooth` service, gets an all-zero address and exits `No bluetooth on this device.` before ever asking for BlueTool.

The other saved boot, `logs/serial-va-r2.txt` (line 1054), had `sweetbt=6 sweetbtlog=1` and **did** publish the node and print `THE RADIO IS UP` (lines 2266-2270), but it had **no** `sweetinject` / `sweetnull`: no `sweet-bt:` injection log, no `bluetoothd` stderr, and no transport environment. The two halves were never combined in one boot. The change needed is a new test image with **`sweetbt=6 sweetbtlog=1` + the vb inject/null args**.

## 1. The failure, in order (vb, all 7 launches)

The per-launch sequence is identical. First launch (`exec bluetoothd` at line 1462):

| vb line | emitted by | message | meaning |
|---|---|---|---|
| 2059 | `bluetoothd` | `could not find BT_DEVICE_ADDRESS env variable` | optional fast path absent; **not fatal** |
| 2061 | helper | `marconi-bt: Unable to match bluetooth service in device tree.` | expected: our node is not called `marconi-bt` |
| 2062 | helper | `marconi-bt: Not a valid MAC address (all 00s).` | zero address from that probe |
| 2063 | helper | `bluetooth: Unable to match bluetooth service in device tree.` | **fatal**: no IOService named `bluetooth` |
| 2064 | helper | `bluetooth: Not a valid MAC address (all 00s).` | zero address |
| 2065 | `bluetoothd` | `FindLocalMacAddress did not find bootargs for random address generation` | random/MAC fallback also failed |
| 2067 | `bluetoothd` | `com.apple.server.bluetooth: Not a valid MAC address (all 00s).` | server init rejects the address |
| 2068-2069 | `bluetoothd` | `bluetoothd:` / `No bluetooth on this device.` | exits 0; launchd `KeepAlive {SuccessfulExit=false}` restarts it |

The remaining launches start at vb lines 2327, 3306, 4051, 4199, 4226, 4248 (7 total), with the same error blocks at 2336+, 3320+, 4055+, 4203+, 4230+ and a last one around 4250. This is a launchd policy loop, not a crash. `BlueTool` is never exec'd (0 lines matching `exec BlueTool`), because `bluetoothd` dies before server attach / power-on.

For contrast, va (`sweetbt=6 sweetbtlog=1`, no inject/null) has 6 `exec bluetoothd` (1759, 2582, 3775, 4156, 4214, 4234) and AKS activity grouping 2583-2587, 3781-3785, 4157-4239. va has `0` `sweet-bt:` lines and no `|bluetoothd|` output because it did not inject or route stderr; its later relaunches are consistent with having no HCI transport environment, not evidence that node matching failed. va's kernel proof is:

```
logs/serial-va-r2.txt:2266  SWEET BT: the chip's address: its own (the ADT has none for Bluetooth)
logs/serial-va-r2.txt:2268  SweetBluetooth: the registry entry "bluetooth" is published
logs/serial-va-r2.txt:2269  SWEET BT: THE RADIO IS UP for iOS: H4 at com.sweet.bluetooth, registry entry "bluetooth"
logs/serial-va-r2.txt:2270  SWEET BT: done: steps 1..6
```

vb ends `SWEET BT: done: steps 1..5` at line 3701, with no publish/up lines. The direct source evidence is `.tmp/mkvariants.ps1` lines 10-11: `va` replaces `sweetbt=5` with `sweetbt=6 sweetbtlog=1`; `vb` appends `$inject $nulls` to the unchanged `$base` (which ends in `sweetbt=5`). The "sweetbt=6 + inject + sweetnull" command in the handoff was a splice of those two variants; no such image was booted.

## 2. Where the address comes from (PDRM00 bluetoothd)

Binary: `/root/work/ios16/stage/usr/sbin/bluetoothd` (md5 `72616c96969fa8fba5c6ee7767f6ac92`, 8,948,576 B); Mach-O `__TEXT` vmaddr `0x100000000`, file offset 0. Addresses below are VAs.

`FindLocalMacAddress` (around `0x1000267d4`) does, in this order:

1. `getenv("BT_DEVICE_ADDRESS")` at `0x1000268a4` (GOT `0x1007f5868`, cstr `0x1006c6d30`). If present and `strlen == 0x11`, `sscanf("%02hhx:...")`; if absent it logs `could not find BT_DEVICE_ADDRESS env variable` and **continues**. This is a fast path, not the normal device-tree path.
2. `ReadBluetoothAddressFromIORegistry("marconi-bt")` (`0x100027920..0x100027c2c`):
   - `IOServiceNameMatching(name)` + `IOServiceGetMatchingService`.
   - On a match: `IORegistryEntrySearchCFProperty(service, "IODeviceTree", CFSTR("local-mac-address"), kCFAllocatorDefault, kIORegistryIterateRecursively)`; expects 6-byte CFData; formats it and `setenv("BT_DEVICE_ADDRESS", str, 1)`; logs `%s: Got local-mac-address: %s`.
   - On no match: logs `%s: Unable to match bluetooth service in device tree.` and `%s: Not a valid MAC address (all 00s).` (logs at `0x100027b4c` and `0x100027ba8`).
   - `marconi-bt` is probed first and will always fail on this device; that is harmless.
3. The same helper is then called with `"bluetooth"`. This is the one that must match.
4. If both fail, `FindLocalMacAddress` logs `did not find bootargs for random address generation`, the server check (`com.apple.server.bluetooth`) rejects the zero address, and the daemon reaches `errx(0, "No bluetooth on this device.")` around `0x10002704c`.
5. Separately, after a valid address, a presence gate around `0x100026af4` still requires one of: `access("/dev/cu.bluetooth")`, `access("/dev/uart.bluetooth")`, or an IOService named `marconi-bt` / `bluetooth` (failure at `0x100027510`). So merely injecting `BT_DEVICE_ADDRESS` cannot make a `sweetbt=5` boot work.

Injection (`0196`) does work and is not the cause: vb's `|bluetoothd| sweet-bt: bluetoothd: BT_HCI_TRANSPORT=H4:POSIX:com.sweet.bluetooth,115200 BT_BAUDRATE=115200` and the `stack-stopped handler filled` lines are present for every launch. It only sets the HCI transport environment; the IOKit node still has to exist.

## 3. What already creates the node (no new kernel code needed)

`/root/work/w3/xnu/iokit/Kernel/arm/SweetBluetooth.cpp` (source comments lines 8-16): reads a service named `bluetooth` and `local-mac-address`; "Published by sweet_bt.c (sweetbt=6), once."

- line 53 `service->setName("bluetooth")`
- line 58 `service->setProperty("local-mac-address", data)` (6-byte OSData)
- line 64 `SweetBluetoothSupportedCommands` (64-byte OSData, raw `bt_commands`)
- line 75 `transport-speed` (4-byte OSData little-endian 115200; OSNumber broke Apollo boot 74)
- line 77 `compatible = "qca,qca6390"`, line 78 `SweetBluetoothReady = false`
- line 79 `attach(platform)`, 83 `start(platform)`, 88 `registerService()`, 91 log `SweetBluetooth: the registry entry "bluetooth" is published`

`/root/work/w3/xnu/bsd/dev/sweet_bt.c`:

- line 654 `memcpy(bt_commands, event + 7, sizeof(bt_commands));` (raw snapshot; no `|= 0x0c` here; Apollo did not need the plan's optional octet-18 tweak)
- lines 676-685: reads chip address via HCI `0x1009`, rejects zero/group address, logs `the chip's address: its own (the ADT has none for Bluetooth)` (va:2266)
- line 1082 `SweetBluetoothPublish(bt_address, bt_commands)`; 1089 `SweetBluetoothSetReady(true)`; 1097 `THE RADIO IS UP ...`
- this block, including `ctl_register(&registration, &bt_control)` and publish, is step 6; `sweetbt=5` ends after step 5 and never reaches it.

`SweetBluetooth.cpp:9-14` states the HCI traffic itself does not go through IOKit; it goes through kernel control `com.sweet.bluetooth` (env set by 0196). Both pieces are required: node + `local-mac-address` (from `sweetbt=6`) and `BT_HCI_TRANSPORT` (from 0196).

## 4. BlueTool path

- `/System/Library/LaunchDaemons/com.apple.BlueTool.plist` (root30/stage): `Label com.apple.BlueTool`, `ProgramArguments ["/usr/sbin/BlueTool","-R"]`, `MachServices {"com.apple.BlueTool": true}`, `UserName mobile`, `ThrottleInterval 0`, `POSIXSpawnType Adaptive`, `EnablePressuredExit true`, no `EnvironmentVariables`. launchd starts it on demand over XPC; it is not exec'd at boot by itself.
- `bluetoothd` asks BlueTool (XPC `com.apple.BlueTool`) to run its builtin boot/init scripts once the controller is present and power-on begins. Apollo boot 66-77: without a BlueTool stand-in, `bluetoothd` keeps relaunching; Apple's BlueTool logs `Device not open yet, use 'device' to open it.` and exits.
- `root31` already carries the full stand-in (`sha256 69f6334eec573535a1efb1aab289e2f940d4de240cbe5e550cb658d5419269a1`, same as `.tmp/bt-w2-inject-impl/dist/libsweet-bt.dylib`): `take_over_main(bluetool_main)` replaces BlueTool's LC_MAIN (entryoff `0x1c110`), answers boot/init/deepsleep on `com.apple.BlueTool`, and has the H4 table slot (+0x60) that the kernel leaves empty. The same `sweetinject=...:bluetoothd,BlueTool` selector arms both hooks.
- Therefore in vb BlueTool never runs **because bluetoothd never reaches attach/power-on**, not because the BlueTool hook is missing.

Apollo precedent (same PDRM00 bluetoothd/BlueTool binaries; `%TEMP%\bt-plan\apollo\NOTES.md` lines 735-760, 918-950): boot 78 used `sweetbt=6 sweetbtlog=1 sweetinject=...bluetoothd,BlueTool sweetnull=...` and reached full success (BlueTool stand-in answering boot/init/deepsleep, scans/pairing). Earlier boot 68 with the same node + inject reached `Server attached, going into msg loop`; its third launch printed `bluetooth: Got local-mac-address: 00:00:00:00:5a:ad` (`NOTES.md:946`), after the first two launches died during the ~18-20 s firmware load ("Not a valid MAC address (all 00s)"). Apollo's final recipe is exactly the two halves we have not combined.

## 5. Recommended minimal fix: test boot `vh` (boot-arg only, no code change)

Do **not** add a kernel patch or a new node. The existing `0190` endpoint plus the existing `0196` injection are sufficient; the missing piece is passing `sweetbt=6` to the boot that already has the injection.

`vh` = vb cmdline with one replacement, `sweetbt=5` -> `sweetbt=6 sweetbtlog=1`. Exact 568-char cmdline is in `.tmp/bt-w2-gap/vh-cmdline.txt` (generated from vb line 1054):

```
... sweetht=3 sweetbt=6 sweetbtlog=1 sweetinject=/usr/local/lib/libsweet-bt.dylib:bluetoothd,BlueTool sweetnull=backboardd,SpringBoard,bluetoothd,BlueTool
```

Suggested one-line change to `.tmp/mkvariants.ps1` (add a variant; do not replace va/vb):

```powershell
# after line 11 (vb), or appended to $variants:
@{ n = 'vh'; c = ($base -replace 'sweetbt=5', 'sweetbt=6 sweetbtlog=1') + " $inject $nulls" }
```

Then either run `.tmp/mkvariants.ps1` (it builds all variants) or run the draft `.tmp/bt-w2-gap/build-vh.ps1` (PS syntax checked, not run here), which reads vb line 1054, asserts the 568-char cmdline, and invokes:

```powershell
python ref-tools\mkpayload.py research\artifacts\k69\kernel.development.sweet port\pdrm00\adt\pdrm00.adt port\pdrm00\shim\payload-vh.bin --cmdline $vh
python tools\make-r3-offline.py --template backup-pdrm00\bk\recovery-current-TWRP.img --ramdisk port\pdrm00\shim\payload-vh.bin --out port\pdrm00\shim\m2-vh.img --step 6 --delay 25
```

Boot it the same way as vb: from TWRP `fastboot boot port\pdrm00\shim\m2-vh.img` (no flashing) and capture serial into a new log, e.g. `logs/serial-vh-r2.txt`. Do not modify root31, do not flash boot/system/super.

Expected `vh` serial sequence (compare `logs/serial-va-r2.txt:2266-2270`):

1. `SWEET BT: the chip's address: its own (the ADT has none for Bluetooth)`
2. `SweetBluetooth: the registry entry "bluetooth" is published`
3. `SWEET BT: THE RADIO IS UP for iOS: H4 at com.sweet.bluetooth, registry entry "bluetooth"`
4. `SWEET BT: done: steps 1..6`
5. on the next `exec bluetoothd`: `|bluetoothd| sweet-bt: bluetoothd: BT_HCI_TRANSPORT=H4:POSIX:com.sweet.bluetooth,115200 ...`
6. `|bluetoothd| bluetooth: Got local-mac-address: xx:xx:xx:xx:xx:xx` (and **no** `bluetooth: Unable to match ...`; the `marconi-bt:` warning may remain and is harmless)
7. `Server attached, going into msg loop`; then BlueTool starts (`|BlueTool|` / XPC stand-in lines), `H4: connected`, `answered here`, `Stack initialization complete`.

Because the chip takes ~18-20 s to load firmware, **ignore the first 1-2 bluetoothd launches**; judge only after `the registry entry "bluetooth" is published`. Early `No bluetooth on this device` lines are expected (Apollo saw the same).

Quick checks after boot:

```bash
grep -nE 'sweetbt=|THE RADIO IS UP|registry entry .bluetooth. is published|steps 1\.\.|exec bluetoothd|exec BlueTool|Got local-mac-address|Unable to match bluetooth service|No bluetooth on this device|Server attached|H4: connected' logs/serial-vh-r2.txt
```

Do **not** add `sweetbtbaud=115200` to `vh`: this kernel (`k69` = patches up to 0196) has no `sweetbtbaud` parser (the 0144/0145 speed work was not ported); the built-in default is 115200 (`sweet_bt.c:36`). The plan's G2 example includes it, but passing it here is a no-op at best. `va` already brought the endpoint up at 115200 without it.

## 6. Alternatives considered (why not first)

- **(a) Add a `bluetooth` node to ADT (`mkadt.py`)**: not needed; `SweetBluetooth.cpp` already publishes an IOService named `bluetooth` once `sweetbt=6` runs; `va` proves it (2268). An ADT node would be static, would still need the dynamic MAC, and is heavier.
- **(b) `BT_DEVICE_ADDRESS` env / boot-arg**: the string is only `getenv` with no boot-arg fallback; launchd plists do not set it; boot args are not automatically exported to daemons. Even if 0196 added `setenv("BT_DEVICE_ADDRESS", ...)`, the presence gate at `0x100026af4` still needs the IOService (or `/dev/cu.bluetooth`/`/dev/uart.bluetooth`). It cannot substitute for the missing node.
- **(c) Patch bluetoothd check / 0196 hook to bypass**: the 0196 hook could fake the MAC env, but not the node or HCI endpoint; bypassing the presence gate would also bypass the kernel's H4 worker (`sweetbt=5` never starts `bt_control_worker`). Unnecessary once `sweetbt=6` works. `sweetbtpatch=1` is an older stopgap for a different failure; not needed here.
- **(d) Add properties to existing node**: already done in `SweetBluetooth.cpp:58-78`; the node itself is absent because step 6 did not run.

## 7. Risks and fallback

- **Risk: `vh` crashes or stalls earlier than vb.** Both pieces have run separately: va ran through `done: steps 1..6` with `sweetbt=6 sweetbtlog=1` (and stayed alive long enough for 6 bluetoothd launches); vb ran with inject+null. If `vh` fails at boot, capture the last 100 lines and bisect: (1) vb + only `sweetbt=6 sweetbtlog=1`, keep `sweetnull`; (2) drop `sweetbtlog=1`; (3) run `vh` without `sweetnull` to see whether the logging wrapper is the trigger. No code change is needed before these tests.
- **Risk: publish happens but `bluetooth` still not matched.** If `vh` logs `registry entry "bluetooth" is published` and bluetoothd still says `bluetooth: Unable to match bluetooth service in device tree.`, the delivery mechanism (IOService plane vs device tree) differs from Apollo; do not immediately add an ADT node. First check whether the node is registered before bluetoothd's probe; if it is, fallback is a minimal 0197 adding a `bluetooth` child under the device-tree root (or exposing `local-mac-address` there) using the same publish data. Keep as last resort; no such patch was written.
- **Risk: BlueTool still loops after attach.** If `Server attached` appears and BlueTool execs but logs `Device not open yet` / `H4: connected` never appears, that is the known Apollo BlueTool gate, not the node gap. root31's dylib already has the stand-in (boot 78 recipe); verify the `sweetinject` selector includes `BlueTool` and the dylib hash above matches. `sweetbtool=0` would disable the stand-in and is not appropriate for the test.
- **Risk: stale success from va only.** va's lack of `sweetnull` hides bluetoothd's stderr; do not cite va alone as end-to-end success. Apollo boot 78 is the end-to-end precedent; `vh` is the first PDRM00 boot to combine both conditions.

## 8. Commands and artifacts

Scripts are read-only unless noted; all live under `.tmp/bt-w2-gap/`:

- `read-bt-plist.py` (parses `com.apple.bluetoothd.plist` / `com.apple.BlueTool.plist`); `va-aks.sh`, `va-exec-context.sh` (evidence above); `find-apollo.py` (searches Apollo NOTES; output used for boot 78 / line 946).
- `gen-vh.py` -> `vh-cmdline.txt` (already generated; vh cmdline, 568 chars); `build-vh.ps1` (draft; syntax OK; not executed, writes only `port/pdrm00/shim/payload-vh.bin` and `m2-vh.img` when run by the main agent).
- disassembly helpers used earlier for offsets: `disas.py`, `ann.py`, `funcs.py`, `findcf.py`, `scan-*.sh`.

Not modified: `xnu/patches`, `root31`, `root30`, device, repo source files, CI.

## 9. Open items for the main agent

1. Build and boot `vh` (only if not already done); do not conflate va and vb logs.
2. Check for `Got local-mac-address` before `Server attached`; if present, the gap is closed and the remaining work is Apollo's BlueTool/H4 stage (already in root31).
3. Optionally update the plan note: the "sweetbt=6 + inject + sweetnull" command was not what vb booted; the boot-arg G2 test needs `vh`.
