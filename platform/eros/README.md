# khome on eros

eros is the owner's own system for the PocketBook InkPad Lite (PB970): a mainline
Linux kernel with its own e-ink driver, and no PocketBook firmware. khome is its only
interface. The system itself (kernel, driver, root filesystem, the tests that run
this code against a fake device) lives in the eros repository; this folder is what
khome adds to run there.

| Path | What |
|---|---|
| `overlay/eros/` | The launcher (`khome.sh`, started as root by the root filesystem), the root helper (`helper.sh`), the start-up hook (`init.lua`, loaded through `LUA_INIT`), compiled-Lua support, the read-ahead list |
| `overlay/frontend/device/eros/` | The device layer: screen, input, frontlight (`powerd.lua`), Wi-Fi |
| `overlay/ffi/` | The e-ink driver's calls (`eros_eink_h.lua`, `framebuffer_eros.lua`) and the input devices (`input_eros.lua`) |
| `khome.conf.example` | The launcher's settings, copied to `eros/khome.conf` on the card |
| `package.py` | Makes `khome-eros-v<version>.zip` out of the pocketbook build |

eros runs the same ARM build as the `pocketbook` target, so there is no eros build of
the engine: CI builds `pocketbook`, then

    python3 platform/eros/package.py khome-pocketbook-v<version>.zip

leaves out what only works with PocketBook's firmware and adds the overlay. The overlay
only adds files: nothing of khome or KOReader is replaced, and the device is chosen by
`init.lua` at start, not by `frontend/device.lua`. The zip is laid out like the card:
unpack it onto the card's first (FAT) partition.
