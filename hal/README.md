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
