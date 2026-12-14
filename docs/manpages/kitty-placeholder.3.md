# NAME

kitty.placeholder - Unicode placeholder cells for virtual placements

# SYNOPSIS

    pub const char: u21 = 0x10EEEE;
    pub const Options = struct { image_id: u32, placement_id: ?u32 = null, columns: u32 };
    pub fn writeRow(w: *Io.Writer, o: Options, row: u32) Error!void
    pub const diacritics: [297]u21

# DESCRIPTION

Unicode placeholders (Kitty 0.28) let an image live in ordinary text, so
scrolling, tmux and editors move it. Procedure:

```text
1. graphics.writeImage(... .id = N, .columns = C, .rows = R, .virtual = true)
   (or transmit, then writePlace with .virtual = true)
2. for row in 0..R: writeRow(w, .{ .image_id = N, .columns = C }, row); newline
```

Each cell is U+10EEEE followed by combining marks for row and column (and a
third for the top 8 bits of an image id above 24 bits). The foreground colour
carries the image id (low 24 bits) and the underline colour the placement id.
Only the graphics commands need tmux wrapping; the cells are plain text.

# Options and writeRow

`image_id` non-zero. `placement_id` null: any placement of the image; at most
24 bits. `columns` at most 297. `row` counts from 0 and must be below 297.
`writeRow` sets the foreground (`38;5;N` for ids below 256, else `38;2;r;g;b`),
the underline colour (`58:5:N` or `58:2::r:g:b`, only if a placement id is set),
writes the cells, then resets with `39` (and `59`). It does not write a newline
or move the cursor; you place the cursor and advance rows. Style attributes
you had set (bold, etc.) are left alone; foreground and underline colours are
reset to default, not restored.

`error.InvalidPlaceholder`: id 0, `columns` or `row` over 297, placement over
24 bits (nothing written).

The `diacritics` table (from Kitty's rowcolumn-diacritics.txt) is public:
index n is the mark for the number n.

# EXAMPLE

```zig
try graphics.writeImage(w, png, .{ .format = .png, .id = 42, .columns = 2, .rows = 2, .virtual = true });
var row: u32 = 0;
while (row < 2) : (row += 1) {
    try placeholder.writeRow(w, .{ .image_id = 42, .columns = 2 }, row);
    try w.writeAll("\n");
}
```

# LIMITATIONS

Observed working in Kitty 0.45.0 and Ghostty 1.3.1 only. Terminals without
placeholder support print the private-use characters.

# SEE ALSO

kitty(3), kitty-graphics(3)
