# NAME

kitty.escape - control sequence introducer and terminator constants

# SYNOPSIS

    ESC "\x1b"   BEL "\x07"   CSI "\x1b["   OSC "\x1b]"
    DCS "\x1bP"  APC "\x1b_"  ST  "\x1b\\"

# DESCRIPTION

Comptime string constants (ECMA-48 5th ed. sections 5.3-5.4). APC introduces
the graphics protocol, ST ends it. They are usable in `++` at compile time:
`kitty.escape.APC ++ "Gi=1;OK" ++ kitty.escape.ST`.

# SEE ALSO

kitty(3), kitty-reply(3)
