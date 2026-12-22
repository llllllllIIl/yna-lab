"""/ws/events: everything that changes on the PC while the app is open."""
import asyncio

from .chats import open_chats, unread
from .media import now_playing
from .state import app, events, live
from .system import status

EVERY = 2  # seconds between two "status"


def hello():
    return {"type": "hello", "seq": events.seq, "unread": unread(), "chats": open_chats(), "status": status(),
            "media": now_playing(), "volume": live.media["volume"]}


@app.socket("/ws/events")
async def listen(s):
    queue, topics = asyncio.Queue(), set()
    since = s.request.number("since", 0, 0, 1 << 60)
    missed = events.missed(since) if since else []
    for message in [{"type": "reset"}] if missed is None else missed:
        queue.put_nowait(message)
    queue.put_nowait(hello())
    events.listeners[queue] = topics

    async def deliver():
        while True:
            await s.send(await queue.get())

    async def measure():
        while True:
            if "status" in topics:
                events.seq += 1
                queue.put_nowait({"type": "status", "seq": events.seq, "status": status()})
            await asyncio.sleep(EVERY)

    work = [asyncio.create_task(deliver()), asyncio.create_task(measure())]
    arrivals, events.arrivals = events.arrivals, []
    for action in arrivals:
        action()
    try:
        async for message in s:
            if isinstance(message, dict) and message.get("type") == "watch":
                topics.clear()
                topics.update(message.get("topics") or [])
    finally:
        del events.listeners[queue]
        for task in work:
            task.cancel()
