"""Music, volume and the PC's sound."""
import array
import asyncio
import math
import struct

from server import Refused, Response, file

from .state import app, area, content, elapsed, live, on_reset, publish, scenario, spawn

SONGS = [
    {"title": "Strade di mezzanotte", "artist": "Costa Nord", "album": "Luci basse", "durationMs": 205_000, "cover": "copertina"},
    {"title": "Vetri appannati", "artist": "Lampare", "album": "Ultimo tram", "durationMs": 187_000, "cover": "copertina-2"},
    {"title": "Quota tremila", "artist": "Neve Rosa", "album": "Rifugi", "durationMs": 242_000, "cover": "copertina-3"},
]
LONG = {"title": "Notturno per due tram e una fermata che non arriva mai", "artist": "Orchestra delle Strade Bagnate", "album": "Lettere dal capolinea",
        "durationMs": 421_000, "cover": "copertina-2"}
AD = {"title": "Pubblicità", "artist": "Spotify", "album": "", "durationMs": 30_000, "cover": None}
NO_SOUND = "Non riesco a catturare l'audio del PC."


@area("media")
def media():
    return {"songs": SONGS, "index": 0, "playing": True, "position": 84_000, "at": 0, "shuffle": True, "repeat": "off", "volume": 62,
            "eq": {"gainsDb": [3, 5, 4, 1, -2, -3, -1, 2, 4, 3], "preset": "custom"}, "listeners": 0, "capture": True}


scenario("music-ad", media={"songs": [AD], "position": 9_000})
scenario("music-long", media={"songs": [LONG], "playing": False, "shuffle": False, "repeat": "track"})
scenario("music-none", media={"songs": []})
scenario("no-sound", media={"capture": False})


# --- What plays -------------------------------------------------------------------------------------------------------

def song():
    songs = live.media["songs"]
    return songs[live.media["index"] % len(songs)] if songs else None


def position():
    m = live.media
    return min(song()["durationMs"], int(m["position"] + (elapsed() - m["at"]) * 1000 * m["playing"]))


def now_playing():
    """As in GET /media, or None when nothing plays."""
    if not song():
        return None
    m, s = live.media, song()
    ad = s is AD
    return {"title": s["title"], "artist": s["artist"], "album": s["album"], "durationMs": s["durationMs"], "positionMs": position(),
            "isPlaying": m["playing"], "shuffle": m["shuffle"], "repeat": m["repeat"], "sourceApp": "Spotify", "hasArtwork": bool(s["cover"]),
            "isAd": ad, "artworkId": s["cover"], "canSeek": not ad, "canNext": not ad, "canPrevious": not ad, "canShuffle": not ad, "canRepeat": not ad}


def change(**new):
    """Every change goes to the phones that watch the music."""
    live.media.update({"position": position(), "at": elapsed(), **new} if song() else new)
    publish({"type": "media", "media": now_playing(), "volume": live.media["volume"]}, topic="media")


def skip(steps):
    change(index=live.media["index"] + steps, position=0)


@on_reset
def play_on():
    async def follow():
        while True:
            await asyncio.sleep(.5)
            if song() and live.media["playing"] and position() >= song()["durationMs"]:
                skip(live.media["repeat"] != "track")
    spawn(follow())


# --- Commands ---------------------------------------------------------------------------------------------------------

@app.route("GET", "/media")
def get_media(r):
    return now_playing()


@app.route("GET", "/media/artwork")
def artwork(r):
    wanted = r.query.get("id") or (song() or {}).get("cover")
    if wanted not in [s["cover"] for s in SONGS]:
        return Response({"error": "nessuna copertina"}, 404)
    return file(content(wanted + ".jpg"), **{"Cache-Control": "max-age=31536000"})


@app.route("POST", "/media/seek")
def seek(r):
    to = r.json.get("positionMs")
    if not isinstance(to, int):
        raise Refused(400, "posizione non valida")
    if not (now_playing() or {}).get("canSeek"):
        raise Refused(409, "Adesso non posso spostarmi nel brano.")
    change(position=min(max(0, to), song()["durationMs"]))


@app.route("POST", "/media/open")
def open_player(r):
    query = r.json.get("query", "")
    if not isinstance(query, str) or len(query) > 100:
        raise Refused(400, "ricerca troppo lunga")

    async def appear():
        await asyncio.sleep(1.5)
        if not song():
            change(songs=SONGS, index=0, playing=False, position=0, at=elapsed())
    spawn(appear())


COMMANDS = {
    "play": lambda m: change(playing=True),
    "pause": lambda m: change(playing=False),
    "toggle": lambda m: change(playing=not m["playing"]),
    "next": lambda m: skip(1),
    "previous": lambda m: skip(-1) if position() < 3000 else change(position=0),
    "shuffle": lambda m: change(shuffle=not m["shuffle"]),
    "repeat": lambda m: change(repeat={"off": "list", "list": "track", "track": "off"}[m["repeat"]]),
}
CAN = {"next": "canNext", "previous": "canPrevious", "shuffle": "canShuffle", "repeat": "canRepeat"}


@app.route("POST", "/media/{command}")
def command(r, name):
    if name not in COMMANDS:
        raise Refused(404, "comando sconosciuto")
    if song() and now_playing().get(CAN.get(name), True):
        COMMANDS[name](live.media)


@app.route("GET", "/volume")
def volume(r):
    return {"percent": live.media["volume"]}


@app.route("POST", "/volume")
def set_volume(r):
    percent = r.json.get("percent")
    if not isinstance(percent, int) or not 0 <= percent <= 100:
        raise Refused(400, "il volume deve essere tra 0 e 100")
    change(volume=percent)


@app.route("GET", "/audio/eq")
def eq(r):
    return {**live.media["eq"], "bands": [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000], "presets": ["flat", "bass", "vocal", "treble"]}


@app.route("POST", "/audio/eq")
def set_eq(r):
    gains = r.json.get("gainsDb")
    if not isinstance(gains, list) or len(gains) != 10 or not all(isinstance(g, (int, float)) and -12 <= g <= 12 for g in gains):
        raise Refused(400, "servono 10 valori tra -12 e +12 dB")
    live.media["eq"] = {"gainsDb": gains, "preset": r.json.get("preset") or "custom"}


# --- The PC's sound: ten seconds of soft chords, again and again ------------------------------------------------------

RATE, PCM, AAC = 44100, 882, 1024  # samples per second, audio frames in a packet
LOOP = PCM * AAC // 2
CHORDS = [(174.61, 220.00, 261.63, 329.63), (164.81, 196.00, 246.94, 293.66), (146.83, 220.00, 261.63, 349.23), (130.81, 196.00, 246.94, 329.63)]
prepared = {}


def chords(rate=RATE, loop=LOOP):
    """Interleaved 16-bit samples, about -20 dBFS. Every note makes a whole number of turns, so the two ends meet."""
    wave = [math.sin(a) + .22 * math.sin(2 * a) + .06 * math.sin(3 * a) for a in (math.tau * i / 2048 for i in range(2048))]
    left, right = [0.0] * loop, [0.0] * loop
    fade = loop // len(CHORDS) // 2
    rise = [.5 - .5 * math.cos(math.pi * i / fade) for i in range(fade)]
    for k, chord in enumerate(CHORDS):
        first, last = k * loop // len(CHORDS), (k + 1) * loop // len(CHORDS) + fade
        shape = rise + [1.0] * (last - first - 2 * fade) + rise[::-1]
        turns = [round(f * loop / rate) * 2048 for f in chord]
        notes = [[wave[(t * i // loop) & 2047] for i in range(first, last)] for t in turns]
        for i, e, a, b, c, d in zip(range(first, last), shape, *notes):
            i %= loop
            left[i] += e * (a + .8 * b + .5 * c + .3 * d)
            right[i] += e * (a + .5 * b + .8 * c + .5 * d)
    gain = .1 * 32767 / math.sqrt(sum(x * x + y * y for x, y in zip(left, right)) / loop / 2)
    out = array.array("h", bytes(4 * loop))
    out[0::2] = array.array("h", [int(x * gain) for x in left])
    out[1::2] = array.array("h", [int(x * gain) for x in right])
    return out.tobytes()


def packets(codec):
    if codec == "pcm16":
        samples = chords()
        return [samples[i:i + 4 * PCM] for i in range(0, len(samples), 4 * PCM)]
    data, at, frames = file(content("loop.aac")).body, 0, []
    while at < len(data):  # without the ADTS headers
        size = (data[at + 3] & 3) << 11 | data[at + 4] << 3 | data[at + 5] >> 5
        frames.append(data[at + (7 if data[at + 1] & 1 else 9):at + size])
        at += size
    return frames


def sounding():
    return bool(song()) and live.media["playing"]


@app.socket("/ws/audio")
async def audio(s):
    media, codec = live.media, "aac" if s.request.query.get("codec") == "aac" else "pcm16"
    if not media["capture"]:
        publish({"type": "notice", "code": "audio", "text": NO_SOUND})
        return await s.send({"type": "error", "message": NO_SOUND})
    if codec not in prepared:
        prepared[codec] = await asyncio.to_thread(packets, codec)
    loop, size, sounds = asyncio.get_running_loop(), AAC if codec == "aac" else PCM, prepared[codec]

    async def play():
        start, sent, number, turn, lost = loop.time(), 0, 0, 0, 0  # `sent` counts audio frames
        while True:
            sound = sounding()
            frames = size if sound else RATE // 5
            await s.send(struct.pack("<BBHIq", 1, lost | (0 if sound else 2), frames, number, sent * 1000 // RATE) + (sounds[turn % len(sounds)] if sound else b""))
            sent, number, turn, lost = sent + frames, number + 1, turn + sound, 0
            wait = start + sent / RATE - loop.time()
            if wait < -1:  # the phone was too slow: what it missed is gone
                start, lost = start - wait, 1
            await asyncio.sleep(max(0, wait))

    await s.send({"type": "format", "codec": codec, "sampleRate": RATE, "channels": 2, "framesPerPacket": size})
    media["listeners"] += 1
    playing = asyncio.create_task(play())
    try:
        async for _ in s:  # the phone has nothing to say here
            pass
    finally:
        playing.cancel()
        media["listeners"] -= 1


@app.route("GET", "/audio/stream.mp3")
def mp3(r):
    if not live.media["capture"]:
        raise Refused(503, NO_SOUND)
    size = 576  # one frame: 24 ms at 192 kbit/s
    silence = b"\xff\xfb\xb4\x00" + bytes(size - 4)

    async def body():
        media, loop = live.media, asyncio.get_running_loop()
        sound, start, sent = file(content("loop.mp3")).body, loop.time(), 0
        media["listeners"] += 1
        try:
            while True:
                at = sent * size % len(sound)
                yield sound[at:at + size] if sounding() else silence
                sent += 1
                await asyncio.sleep(max(0, start + (sent - 40) * .024 - loop.time()))  # a second ahead
        finally:
            media["listeners"] -= 1

    return Response(body(), kind="audio/mpeg", headers={"Cache-Control": "no-store"})
