"""What all the areas share: the state of the pretend PC, its clock, the scenarios and the events for the phone.

An area declares its data once and finds it in `live`:

    @area("media")
    def media():
        return {"volume": 62}          # live.media["volume"]

A scenario is the usual PC with something different. Any module can add one with a line:

    scenario("music-ad", media={"isAd": True})
    scenario("working", start=rendering_at_work)      # a function called after the reset
"""
import asyncio
import datetime
import os
import time
import types

from server import App, Response

MEDIA = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "media")
app = App()
live = types.SimpleNamespace()
areas, scenarios, always, tasks = {}, {}, [], set()


def content(name):
    return os.path.join(MEDIA, "content", name)


def scaled(name, width, full):
    """The largest copy that fits; when none does, the smallest there is."""
    sizes = [(full, content(name + ".jpg"))] + [(w, content(f"{name}-{w}.jpg")) for w in (1280, 800, 320)]
    there = [(w, path) for w, path in sizes if os.path.exists(path)]
    return next((path for w, path in there if w <= width), there[-1][1])


# --- Scenarios --------------------------------------------------------------------------------------------------------

def area(name):
    def add(initial):
        areas[name] = initial
        return initial
    return add


def scenario(name, start=None, **changes):
    scenarios[name] = (start, changes)


def on_reset(action):
    """Called at the start of every scenario, for what goes on by itself."""
    always.append(action)
    return action


def reset(name):
    """The PC as it is at the start of a scenario."""
    start, changes = scenarios[name]
    for task in tasks:
        task.cancel()
    live.scenario, live.started = name, time.monotonic()
    live.morning = datetime.datetime.now().replace(hour=9, minute=41, second=0, microsecond=0).astimezone()
    for key, initial in areas.items():
        setattr(live, key, {**initial(), **changes.get(key, {})})
    events.forget()
    for action in always + [start] * bool(start):
        action()


scenario("normal")


@app.route("GET", "/demo")
def demo(r):
    return {"scenario": live.scenario, "scenarios": sorted(scenarios)}


@app.route("POST", "/demo")
async def choose(r):
    name = r.json.get("scenario", "normal")
    if name not in scenarios:
        return Response({"error": "scenario sconosciuto", "scenarios": sorted(scenarios)}, 404)
    reset(name)
    await app.hang_up()
    return demo(r)


# --- Clock and tasks --------------------------------------------------------------------------------------------------

def elapsed():
    """Seconds since the scenario started."""
    return time.monotonic() - live.started


def now():
    """It is 9:41 when a scenario starts, like in the status bar of the pictures."""
    return live.morning + datetime.timedelta(seconds=elapsed())


def stamp(moment=None):
    return (moment or now()).astimezone(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def ago(minutes):
    """A moment before the 9:41 of the start, however long the server has been running."""
    return stamp(live.morning - datetime.timedelta(minutes=minutes))


def spawn(coroutine):
    """Something that goes on by itself until it ends or the scenario changes."""
    task = asyncio.get_running_loop().create_task(coroutine)
    tasks.add(task)
    task.add_done_callback(tasks.discard)
    return task


# --- Events -----------------------------------------------------------------------------------------------------------

class Events:
    """The messages of /ws/events. Every one gets the next number; the numbers never go back, not even after a reset."""

    def __init__(self):
        self.seq, self.first, self.past, self.arrivals = 811, 812, [], []
        self.listeners = {}  # the queue of each phone: the topics it watches

    def forget(self):
        self.seq += 1
        self.first, self.past, self.arrivals = self.seq, [], []

    def publish(self, message, topic=None):
        """With a topic it goes only to the phones that watch it, and it is not repeated to those that come back."""
        self.seq += 1
        message = {"type": message["type"], "seq": self.seq, **message}
        if not topic:
            self.past.append(message)
        for queue, topics in self.listeners.items():
            if not topic or topic in topics:
                queue.put_nowait(message)

    def missed(self, since):
        """What happened after `since`, or None when nobody knows any more."""
        return [m for m in self.past if m["seq"] > since] if self.first <= since <= self.seq else None

    def on_arrival(self, action):
        """Called once, when the next phone connects."""
        self.arrivals.append(action)


events = Events()
publish = events.publish
