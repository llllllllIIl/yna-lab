"""/ws/video: a monitor as H.264 or JPEG, its pointer, and the mouse and the keyboard of the phone."""
import asyncio
import base64
import struct
import time

from .screen import SCREENS, picture, view
from .state import app, content, live, scenario

H264, JPEG = 1, 2
FPS = 30
LATE = 8  # pictures not shown yet by the phone: over these the PC sends fewer
INPUT = ("move", "button", "wheel", "text", "key")
KEEPS = ("ok", "elevated")  # the states with pictures
WRITE = (1, .211, .756, .637, .814)  # monitor 2, where "Rispondi a Claude" is: the pointer becomes a bar

scenario("screen-jpeg", screen={"codec": "jpeg"})  # the PC cannot make H.264, whatever the phone asks
for name in ("locked", "elevated", "missing", "retry"):
    scenario("screen-" + name, screen={"state": name})

ARROW = """
#
##
#.#
#..#
#...#
#....#
#.....#
#......#
#.......#
#........#
#.....#####
#..#..#
#.# #..#
##  #..#
#    #..#
     #..#
      ##"""
BAR = """
### ###
#..#..#
###.###
""" + "  #.#\n" * 11 + """###.###
#..#..#
### ###"""


def shape(id, art, hot):
    """32 x 32 pixels, four bytes each: # is black, a dot is white."""
    rows = [row.ljust(32) for row in art.strip("\n").split("\n")]
    pixels = "".join(rows).ljust(32 * 32)
    rgba = b"".join({"#": b"\0\0\0\xff", ".": b"\xff\xff\xff\xff"}.get(p, bytes(4)) for p in pixels)
    return {"type": "cursorShape", "id": id, "w": 32, "h": 32, "hotX": hot[0], "hotY": hot[1], "rgba": base64.b64encode(rgba).decode()}


SHAPES = {1: shape(1, ARROW, (0, 0)), 2: shape(2, BAR, (3, 8))}
clips = {}


def clip(name):
    """The pictures of a clip, one Annex B piece each; only the first one can be decoded by itself."""
    if name not in clips:
        with open(content(name + ".h264"), "rb") as f:
            start = b"\0\0\0\1\x09"  # every picture begins with this mark
            clips[name] = [start + piece for piece in f.read().split(start)[1:]]
    return clips[name]


class Watcher:
    """One phone that looks at one monitor."""

    def __init__(self, socket, index):
        self.socket, self.index, self.codec = socket, index, H264
        if "jpeg" in (socket.request.query.get("codec"), live.screen["codec"]):
            self.codec = JPEG
        self.sent = self.shown = 0
        self.fresh, self.touched = True, asyncio.Event()
        self.known, self.shape, self.held, self.done = set(), None, [], live.screen["input"]

    async def point(self, x, y):
        """The pointer goes there; its shape follows when it is another one."""
        screen, left, top, right, bottom = WRITE
        id = 2 if self.index == screen and left < x < right and top < y < bottom else 1
        if id != self.shape:
            await self.socket.send({"type": "cursorShape", "id": id} if id in self.known else SHAPES[id])
            self.shape = id
            self.known.add(id)
        size = SCREENS[self.index]
        await self.socket.send({"type": "cursor", "x": min(size["width"] - 1, int(x * size["width"])), "y": min(size["height"] - 1, int(y * size["height"])),
                                "visible": True})

    async def send(self, key, data):
        self.sent += 1
        await self.socket.send(struct.pack("<BBHIq", self.codec, key, 1, self.sent, time.monotonic_ns() // 1000) + data)

    async def wait(self, seconds):
        try:
            await asyncio.wait_for(self.touched.wait(), seconds)
        except asyncio.TimeoutError:
            pass

    async def film(self):
        name, at, due = None, 0, time.monotonic()
        while True:
            if name != view(self.index) or self.fresh:
                name, at, self.fresh = view(self.index), 0, False
            pictures = clip(name)
            await self.send(at == 0, pictures[at])
            at = (at + 1) % len(pictures)
            due = max(due + 1 / FPS, time.monotonic() - .1)
            await asyncio.sleep(max(0, due - time.monotonic()))
            if self.sent - self.shown > LATE:
                self.touched.clear()
                await self.wait(.5)

    async def pictures(self):
        """One a second, and one at once when the phone does something."""
        while True:
            self.touched.clear()
            await self.send(1, picture(self.index, 3840).body)
            await asyncio.sleep(.1)
            await self.wait(.9)

    async def receive(self, m):
        kind = m.get("type")
        if kind == "ack":
            self.shown = max(self.shown, min(self.sent, int(m.get("seq") or 0)))
            if self.codec == JPEG:
                return
        elif kind == "ping":
            await self.socket.send({"type": "pong", "t": m.get("t"), "kbps": 8000, "rtt": 6, "queue": self.sent - self.shown})
            return
        elif kind == "refresh":
            self.fresh = True
        elif kind in INPUT and live.screen["state"] == "ok":
            self.done.append({"screen": self.index, **m})
            if kind == "move":
                await self.point(*(min(1, max(0, float(m.get(a) or 0))) for a in "xy"))
            elif kind == "button":
                self.held = [b for b in self.held if b != m.get("button")] + [m.get("button")] * (m.get("down") is True)
        self.touched.set()

    def release(self):
        """The PC never keeps a button pressed after the connection ends."""
        self.done += [{"screen": self.index, "type": "button", "button": b, "down": False} for b in self.held]


@app.socket("/ws/video")
async def video(s):
    index, state = s.request.number("screen", 0, -1, 99), live.screen["state"]
    showing, watcher = None, None
    if index not in range(len(SCREENS)) or state == "missing":
        await s.send({"type": "state", "state": "missing"})
    else:
        watcher, size = Watcher(s, index), SCREENS[index]
        await s.send({"type": "video", "epoch": 1, "codec": "jpeg" if watcher.codec == JPEG else "h264", **{k: size[k] for k in ("x", "y", "width", "height")},
                      "videoWidth": size["width"], "videoHeight": size["height"]})
        await s.send({"type": "state", "state": state})
        if state in KEEPS:
            await watcher.point(.42, .5)
            showing = asyncio.create_task(watcher.pictures() if watcher.codec == JPEG else watcher.film())
    try:
        async for m in s:
            if watcher and isinstance(m, dict):
                await watcher.receive(m)
    finally:
        if showing:
            showing.cancel()
        if watcher:
            watcher.release()
