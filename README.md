# CHIP8 Zig

[CHIP8](https://chip-8.github.io/links/) emulator written in [Zig](https://ziglang.org) language.
Works on Windows only.

## Building

- Download and unpack [SDL](https://www.libsdl.org) binaries for Windows.

- Run this command

```
zig build -Dsdl=<path to unpacked SDL>
```

- Executable will be at `zig-out/bin`.
