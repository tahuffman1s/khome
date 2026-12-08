# khome on eros

eros is the owner's own system for the PocketBook InkPad Lite (PB970): a mainline
Linux kernel with its own e-ink driver, and no PocketBook firmware. khome is its only
interface. The system itself (kernel, driver, root filesystem, the tests that run
this code against a fake device) lives in the eros repository; this folder is what
khome adds to run there.

| Path | What |
|---|---|
| `overlay/eros/` | The launcher (`khome.sh`, started as root by the root filesystem), the root helper (`helper.sh`), the compiled-Lua cache (`init.lua`, `bytecode.lua`, `precompile.lua`), the read-ahead list |
| `khome.conf.example` | The launcher's settings, copied to `eros/khome.conf` on the card |
| `package.py` | Makes `khome-eros-v<version>.zip` out of the pocketbook build |

The rest is in khome like any other device:

| Path | What |
|---|---|
| `frontend/device/eros/` | The device layer: `device.lua`, the screen (`framebuffer.lua`, `eink_h.lua`: the e-ink driver's calls), input (`input.lua`), frontlight and battery (`powerd.lua`), Wi-Fi through the root helper |
| `frontend/device.lua` | Picks it when `/etc/eros/release` exists (`KHOME_CHANGES.md`) |
| `plugins/khome.koplugin/khome_platform.lua` | `"eros"`: what khome does there (`Platform.isEros()`, `Platform.has`) |

eros runs the same ARM build as the `pocketbook` target, so there is no eros build of
the engine: CI builds `pocketbook`, then

    python3 platform/eros/package.py khome-pocketbook-v<version>.zip

leaves out what only works with PocketBook's firmware and adds the overlay, which only
adds files. The zip is laid out like the card: unpack it onto the card's first (FAT)
partition.
