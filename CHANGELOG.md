# Changelog

## 0.2.1 (2026-12-13)

- Documentation: manual pages for every module in `docs/manpages/`.

## 0.2.0 (2026-12-08)

- `Delete.frame`: delete one animation frame by number. `Delete.frames` could
  not name one, and Kitty 0.45.0 then removes only the first. A `switch` over
  `Delete` needs the new value.
- README: more of what Kitty 0.45.0 and Ghostty 1.3.1 were seen to do.

## 0.1.0 (2026-12-08)

- Graphics query, transmission, placement, deletion, replies and tmux
  passthrough, taken from util-terminal.
- `detect`: a support check that does not depend on `TERM`.
- The rest of the protocol: file and temporary-file transfer, image numbers,
  offsets in a cell, relative placements, Unicode placeholders (`placeholder`),
  all delete forms (`writeDelete`) and animation (`animation`). Existing calls
  are unchanged; `Placement`, `Transmit`, `Medium` and `Reply` gained fields and
  values, so a `switch` over `Medium` needs the new ones.
