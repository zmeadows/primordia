# Primordia

Install rustup, a native linker, and Just. Rustup uses the toolchain pinned in
`rust-toolchain.toml`. Building the native app on Linux requires Wayland
development files (`libwayland-dev` on Ubuntu). Running it requires a Vulkan
loader and compatible driver, plus the runtime libraries for Wayland or X11.

- `just` runs the release app. `just run-debug` runs the debug app.
- `just check` checks formatting and lints native and browser targets.
  `just test` runs ordinary tests. `just test-gpu` requires native GPU hardware.
- For the browser, put [Trunk 0.22.2](https://github.com/trunk-rs/trunk/releases/tag/v0.22.2)
  on PATH. Run `just run-web` and open the loopback URL in a browser with
  hardware WebGPU enabled. Deployed builds need HTTPS.

See `just --list` for the build, formatting, and cleanup recipes.
