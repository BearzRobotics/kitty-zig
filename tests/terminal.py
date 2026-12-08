#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later WITH Simple-Library-Usage-exception
"""Run a scene in the terminal this is started in and record its replies.

    zig build scenes
    tests/terminal.py detect|media|frames|delete [LOG]

Replies go to LOG (default: shown after Enter). The pictures stay on screen
until Enter is pressed, to be compared with their labels.
"""
import os, select, struct, subprocess, sys, tempfile, termios, tty, zlib

SIDE = 64


def png(rgb):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    row = b"\0" + bytes(rgb) * SIDE
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", SIDE, SIDE, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(row * SIDE)) + chunk(b"IEND", b""))


def put(path, data):
    with open(path, "wb") as f:
        f.write(data)


def main():
    scene = sys.argv[1]
    log = sys.argv[2] if len(sys.argv) > 2 else None
    exe = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "zig-out", "bin", "scenes")
    shm = "/dev/shm/kitty-zig-test"
    with tempfile.TemporaryDirectory() as d:
        put(d + "/square.png", png((90, 90, 255)))
        put(d + "/tty-graphics-protocol.png", png((90, 255, 90)))
        put(d + "/offset.rgb", b"x" * 4096 + bytes((255, 90, 90)) * SIDE * SIDE)
        put(d + "/square.png.raw", png((255, 255, 255)))
        put(d + "/square.png.z", zlib.compress(png((255, 255, 255))))
        put(shm, png((180, 120, 60)))
        data = subprocess.run([exe, scene, d], check=True, capture_output=True).stdout

        old = termios.tcgetattr(0)
        got = b""
        try:
            tty.setraw(0)
            # The device attributes reply marks the end of the graphics replies.
            # The support request ends with that very query already.
            os.write(1, b"\x1b[2J" + data + (b"" if scene == "detect" else b"\x1b[c"))
            while b"\x1b[?" not in got or not got.endswith(b"c"):
                if not select.select([0], [], [], 5)[0]:
                    break
                got += os.read(0, 4096)
        finally:
            termios.tcsetattr(0, termios.TCSADRAIN, old)
        lines = [r.split(b"\x1b\\")[0].decode(errors="replace") for r in got.split(b"\x1b_G")[1:]]
        if scene == "detect":
            put(d + "/replies", got)
            result = subprocess.run([exe, "check", d + "/replies"], check=True, capture_output=True).stdout
            lines.append("detect.check: " + result.decode().strip())
        if scene == "media":
            gone = not os.path.exists(d + "/tty-graphics-protocol.png")
            lines.append("temporary file deleted: %s" % gone)
    if os.path.exists(shm):
        os.unlink(shm)
    if log:
        put(log, ("\n".join(lines) + "\n").encode())
    os.write(1, b"\x1b[23;1HEnter to leave")
    sys.stdin.readline()
    os.write(1, b"\x1b_Ga=d,d=A,q=2\x1b\\\x1b[2J\x1b[H")
    if not log:
        print("\n".join(lines))


main()
