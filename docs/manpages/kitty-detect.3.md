# NAME

kitty.detect - does the terminal support the graphics protocol?

# SYNOPSIS

    pub const request: []const u8   // query ++ ESC [ c
    pub const Result = enum { supported, unsupported, incomplete };
    pub fn check(received: []const u8) Result

# DESCRIPTION

Independent of `TERM`. `request` is the graphics query (a 1x1 RGB pixel, action
`q`, id 31) followed by Primary Device Attributes (`CSI c`), which practically
every terminal answers. Replies arrive in order, so an attributes reply with no
graphics reply before it means the query was ignored.

```text
write(request) ---> terminal
read bytes ------> check(all bytes so far)
                    |-- incomplete  --> read more (on timeout: unsupported)
                    |-- supported   --> graphics reply "OK" before the CSI ?...c
                    `-- unsupported --> no reply, a non-OK reply, or another id
```

Pass everything read since writing `request`, from the start each time. The
answer is final only once the attributes reply (`CSI ? ... c`) is present, so
no reply remains to appear as typed input. Typed characters mixed in are
ignored (tested). A reply for a different image id is ignored.

The caller must put the terminal in raw mode, bound the wait, and give back
any non-reply bytes (`reply.Scanner` yields them as `.other`). Not a
multiplexer-aware check: inside tmux the query is answered by tmux, not the
outer terminal; wrap with `passthrough` yourself and read the outer replies.

# EXAMPLE

```zig
try w.writeAll(kitty.detect.request); try w.flush();
// loop: n += try readSome(buf[n..]); r = kitty.detect.check(buf[0..n]); stop unless .incomplete
```

Check a saved reply: `zig build scenes && zig-out/bin/scenes check FILE`
prints `supported`, `unsupported` or `incomplete`.

# SEE ALSO

kitty(3), kitty-graphics(3), kitty-reply(3)
