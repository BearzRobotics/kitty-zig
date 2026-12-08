# Changelog

## 0.1.0 (not yet released)

- Graphics query, transmission, placement, deletion, replies and tmux
  passthrough, taken from util-terminal.
- `detect`: a support check that does not depend on `TERM`.
- The rest of the protocol: file and temporary-file transfer, image numbers,
  offsets in a cell, relative placements, Unicode placeholders (`placeholder`),
  all delete forms (`writeDelete`) and animation (`animation`). Existing calls
  are unchanged; `Placement`, `Transmit`, `Medium` and `Reply` gained fields and
  values, so a `switch` over `Medium` needs the new ones.
