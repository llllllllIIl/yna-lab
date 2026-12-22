#!/usr/bin/env python3
"""A pretend YNA Lab PC for the simulator: it speaks the language of docs/api.md with made-up data.

    demo_pc.py [port]
"""
import asyncio
import datetime
import os
import sys

from server import App, Response, file

HERE = os.path.dirname(os.path.abspath(__file__))
MEDIA = os.path.join(HERE, "media")
NOW = datetime.datetime.now(datetime.timezone.utc)
app = App()


def ago(minutes):
    return (NOW - datetime.timedelta(minutes=minutes)).isoformat(timespec="seconds").replace("+00:00", "Z")


def content(name):
    return os.path.join(MEDIA, "content", name)


# --- The PC -----------------------------------------------------------------------------------------------------------

state = {"volume": 64, "adMute": True, "playing": True, "position": 74_000, "shutdownAt": None,
         "eq": {"gainsDb": [6, 5, 4, 2, 0, -1, 0, 1, 2, 1], "preset": "bass"}}


@app.route("GET", "/health")
def health(r):
    return {"name": "YNA Lab", "version": "2.0.0+demo", "hostname": "PC-CASA"}


@app.route("POST", "/pair")
def pair(r):
    return {"token": "demo"} if r.json.get("code") == "123456" else Response({"error": "codice errato"}, 401)


@app.route("GET", "/status")
def status(r):
    return {"hostname": "PC-CASA", "cpu": 14.0, "ram": 42.0, "gpu": 8.0, "streaming": False, "shutdownAt": state["shutdownAt"]}


@app.route("POST", "/actions/{name}")
def action(r, name):
    state["shutdownAt"] = (NOW + datetime.timedelta(minutes=r.json.get("delayMinutes", 5))).isoformat() if name == "shutdown" else None


@app.route("GET", "/screens")
def screens(r):
    return [{"index": 0, "name": "Schermo 1", "x": 0, "y": 0, "width": 1920, "height": 1080, "primary": True},
            {"index": 1, "name": "Schermo 2", "x": -1920, "y": 0, "width": 1920, "height": 1080, "primary": False}]


@app.route("GET", "/screens/{index}/snapshot.jpg")
def snapshot(r, index):
    return file(content(f"schermo-{index}.jpg"))


@app.socket("/ws/screen")
async def screen(s):
    index = s.request.query.get("screen", "0")
    await s.send({"type": "screen", "index": int(index), "width": 1920, "height": 1080})
    await s.send(file(content(f"schermo-{index}.jpg")).body)
    while await s.receive() is not None:
        pass


# --- Music ------------------------------------------------------------------------------------------------------------

@app.route("GET", "/media")
def media(r):
    return {"title": "Midnight Drive", "artist": "Night Owls", "album": "Città di notte", "durationMs": 225_000, "positionMs": state["position"],
            "isPlaying": state["playing"], "shuffle": False, "repeat": "list", "sourceApp": "Spotify", "hasArtwork": True, "isAd": False}


@app.route("GET", "/media/artwork")
def artwork(r):
    return file(content("copertina.jpg"))


@app.route("POST", "/media/{command}")
def media_command(r, command):
    if command in ("play", "pause", "toggle"):
        state["playing"] = command == "play" or (command == "toggle" and not state["playing"])


@app.route("GET", "/volume")
def volume(r):
    return {"percent": state["volume"]}


@app.route("POST", "/volume")
def set_volume(r):
    state["volume"] = r.json["percent"]


@app.route("GET", "/settings")
def settings(r):
    return {"adMute": state["adMute"]}


@app.route("POST", "/settings")
def set_settings(r):
    state["adMute"] = r.json["adMute"]
    return {"adMute": state["adMute"]}


@app.route("GET", "/audio/eq")
def eq(r):
    return state["eq"] | {"bands": [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000], "presets": ["flat", "bass", "vocal", "treble"]}


@app.route("POST", "/audio/eq")
def set_eq(r):
    state["eq"] = {k: r.json[k] for k in ("gainsDb", "preset")}


# --- Claude -----------------------------------------------------------------------------------------------------------

@app.route("GET", "/sessions")
def sessions(r):
    return [{"id": f"00000000-0000-4000-8000-00000000000{i}", "cwd": "C:\\Lavori\\" + t, "title": t, "updatedAt": ago(m), "messageCount": n}
            for i, (t, m, n) in enumerate([("Rendering", 2, 48), ("Backup delle foto", 6, 131), ("Testi per il sito", 18, 22), ("Montaggio vacanze", 1500, 75)])]


@app.socket("/ws/chat")
async def chat(s):
    while (m := await s.receive()) is not None:
        if m.get("type") == "user_message":
            await s.send({"type": "started", "sessionId": "00000000-0000-4000-8000-000000000001"})
            await s.send({"type": "assistant_text", "text": "Tre programmi occupano sei giga di memoria. Se vuoi li chiudo io."})
            await s.send({"type": "done", "sessionId": "00000000-0000-4000-8000-000000000001", "isError": False})


if __name__ == "__main__":
    asyncio.run(app.serve(int(sys.argv[1]) if len(sys.argv) > 1 else 8765))
