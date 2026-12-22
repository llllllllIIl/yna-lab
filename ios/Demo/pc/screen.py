"""The two monitors, the remote control of app 1.0 and the pictures sent by the iPhone. The new one is in video.py."""
import asyncio

from server import Refused, Response, file

from .state import app, area, live, scaled

SCREENS = [{"index": 0, "name": "Schermo 1", "x": 0, "y": 0, "width": 1920, "height": 1080, "primary": True},
           {"index": 1, "name": "Schermo 2", "x": 1920, "y": 0, "width": 1920, "height": 1080, "primary": False}]
NO_SCREEN = "schermo non trovato"
MOST_FRAME = 2 << 20


@area("screen")
def screen():
    """taskManager: the window with the open programs is over monitor 1. codec and state are for /ws/video."""
    return {"input": [], "taskManager": False, "codec": "h264", "state": "ok"}


def view(index):
    """What the monitor shows, as the name of a file."""
    return f"schermo-{index}" + ("-programmi" if index == 0 and live.screen["taskManager"] else "")


def picture(index, width):
    return file(scaled(view(index), width, 1920))


@app.route("GET", "/screens")
def screens(r):
    return Response(SCREENS)


@app.route("GET", "/screens/{index}/snapshot.jpg")
def snapshot(r, index):
    if index not in ("0", "1"):
        raise Refused(404, NO_SCREEN)
    return picture(int(index), r.number("maxWidth", 1280, 320, 3840))


@app.route("GET", "/demo/input")
def received(r):
    """What the phone did on the remote screen, oldest first, for the tests."""
    return Response(live.screen["input"])


@app.socket("/ws/screen")
async def watch(s):
    index, width = s.request.number("screen", 0, -1, 99), s.request.number("maxWidth", 1280, 320, 3840)
    if index not in (0, 1):
        return await s.send({"type": "error", "message": NO_SCREEN})
    done, touched, held = live.screen["input"], asyncio.Event(), None
    await s.send({"type": "screen", "index": index, "width": 1920, "height": 1080})

    async def show():
        """A picture a second, and one at once when the phone does something."""
        while True:
            touched.clear()
            await s.send(picture(index, width).body)
            await asyncio.sleep(.1)
            try:
                await asyncio.wait_for(touched.wait(), .9)
            except asyncio.TimeoutError:
                pass

    showing = asyncio.create_task(show())
    try:
        async for m in s:
            if not isinstance(m, dict) or "type" not in m:
                continue
            done.append({"screen": index, **m})
            if m["type"] == "settings":
                width = min(3840, max(320, int(m.get("maxWidth") or width)))
            held = m if m["type"] in ("down", "move") and (held or m["type"] == "down") else None if m["type"] == "up" else held
            touched.set()
    finally:
        showing.cancel()
        if held:  # the PC never keeps a button pressed after the connection drops
            done.append({"screen": index, "type": "up", "x": held.get("x"), "y": held.get("y")})


@app.route("POST", "/phone/frame")
def phone_frame(r):
    if r.headers.get("content-type", "").lower() != "image/jpeg":
        raise Refused(415, "serve un'immagine JPEG")
    if len(r.body) > MOST_FRAME:
        raise Refused(413, "immagine troppo grande")
