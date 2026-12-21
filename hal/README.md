# HakiosAudio HAL plug-in for the PDRM00 port

Sources copied from `oosexgang/hakios-xnu-kernel` (branch `common`, dirs
`userland/userland/src/{audio_plugin.c,audio_plugin.plist,hakios.audio.h}`), the reference
HakiOS port whose kernel-side ABI this repo's `sweet_audio.c` follows.

The CI workflow `.github/workflows/hal.yml` builds `HakiosAudio.driver` (a flat iOS bundle:
`HakiosAudio` + `Info.plist`) on a macOS runner with the iPhoneOS SDK.

Install target in the root image: `/System/Library/Audio/Plug-Ins/HAL/HakiosAudio.driver/`
(the directory contents = `HakiosAudio` and `Info.plist`, not under `Contents/`).
It also needs CoreAudio's `VirtualAudio.plugin` enabled in `/Library/Audio/Plug-Ins/HAL/`
(currently parked at `/Library/Audio/Plug-Ins/HAL.disabled/VirtualAudio.plugin`).

Local changes to the upstream copy (2026-12-20):

- `say()` now also writes every line to `/dev/console`, so the plug-in's log reaches the serial console
  and the kernel's 4 MiB ring (`sweet_ufs.c`), not only stderr of coreaudiod.
- `rectest.c`: a boot-time probe (built by the same workflow to `out/rectest`, installed as `/usr/bin/rectest`
  and started by a launchd job) that logs TCC state, asks `csops(CS_OPS_ENTITLEMENTS_BLOB)` what VoiceMemos,
  SpringBoard, tccd, mediaserverd, backboardd, launchd and itself carry as entitlements (XML blob present?
  `com.apple.private.tcc.allow`? `kTCCServiceMicrophone`?), reads `/dev/hakios-mic` directly for a second,
  then every 10 s in a child tries `AVAudioSession` (PlayAndRecord, active) and `AVAudioRecorder` for 3 s,
  with meters and a WAV analysis. Everything to stdout and `/dev/console`.
- `rectest_ent`: the same program ad-hoc signed by the workflow (`codesign --force --sign -
  --entitlements hal/rectest.entitlements`) with `com.apple.private.tcc.allow = [kTCCServiceMicrophone]`
  and `platform-application`; `rectest` starts a copy of it (logs prefixed `rectest ent`) when present,
  to see whether an entitled binary is granted the microphone by TCC where VoiceMemos is not.

`rectest [attempts] [probe_delay_seconds]` (added 2026-12-21): the program now prints its
start line and then sleeps `probe_delay` seconds (default 150; 0 restores the old behaviour)
before spawning `rectest_ent` or touching TCC, `/dev/hakios-mic` or AVAudioSession. Reason:
root5 (root4-vm + this job) stopped logging about 40-50 s after launch with no `rectest` line
anywhere, while the same image without the launchd job boots to the desktop; the first probe
(8 s after launch: reading `/dev/hakios-mic` triggers the kernel's `for_ios` path-up, then the
AVAudioSession child) is therefore a suspect. With the delay, a ring that shows the start line
and then stops at the probe time says the probe is the killer; a ring that shows only the start
line (or no rectest line at all) says launchd running the job is enough.
