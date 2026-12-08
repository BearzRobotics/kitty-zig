# kitty-zig specification

- A pure-Zig library for the whole Kitty graphics protocol. No dependencies.
- No terminal I/O: encode to `std.Io.Writer`, parse replies from bytes.
- Reference: https://sw.kovidgoyal.net/kitty/graphics-protocol/
- Users: util-terminal and dksh.
- What is still missing is listed in README.md.
