"""The PC's own voices: a download, a sample and the sound of the sentences in a call."""
import array
import asyncio
import io
import math
import re
import wave

from server import Refused, Response

from .state import app, area, live, publish, scenario, spawn

TOTAL, RATE = 145_295_768, 24_000
# id, name, description, pitch in hertz
VOICES = [
    ("F1", "Donna 1", "Calma e chiara", 205), ("F2", "Donna 2", "Vivace", 228), ("F3", "Donna 3", "Morbida", 192),
    ("F4", "Donna 4", "Decisa", 214), ("F5", "Donna 5", "Giovane", 240),
    ("M1", "Uomo 1", "Caldo e tranquillo", 112), ("M2", "Uomo 2", "Profondo", 94), ("M3", "Uomo 3", "Brillante", 131),
    ("M4", "Uomo 4", "Pacato", 104), ("M5", "Uomo 5", "Giovane", 142),
]


@area("voices")
def voices():
    return {"state": "missing", "done": 0, "error": None}


scenario("voices-missing")
scenario("voices-ready", voices={"state": "installed", "done": TOTAL})
scenario("voices-failed", voices={"state": "failed", "done": TOTAL // 5, "error": "La connessione si è interrotta."})
scenario("voices-installing", voices={"state": "downloading", "done": TOTAL * 35 // 100}, start=lambda: spawn(download(60)))


def install():
    v = live.voices
    return {"state": v["state"], "done": v["done"], "total": TOTAL, "error": v["error"]}


def installed():
    return live.voices["state"] == "installed"


async def download(seconds):
    """The whole download takes this long."""
    v = live.voices
    while v["state"] == "downloading":
        publish({"type": "voices", "install": install()})
        await asyncio.sleep(.5)
        if v["state"] == "downloading":
            v["done"] = min(TOTAL, v["done"] + int(TOTAL * .5 / seconds))
            if v["done"] == TOTAL:
                v["state"] = "installed"
                publish({"type": "voices", "install": install()})


@app.route("GET", "/voices")
def get_voices(r):
    return {"install": install(), "voices": [{"id": id, "name": name, "description": text, "installed": installed(), "sizeMb": 145}
                                             for id, name, text, _ in VOICES]}


@app.route("POST", "/voices/install")
def start_install(r):
    if live.voices["state"] in ("missing", "failed"):
        live.voices.update(state="downloading", done=0, error=None)
        spawn(download(6))
    return Response(status=202)


@app.route("DELETE", "/voices")
def remove(r):
    live.voices.update(state="missing", done=0, error=None)
    publish({"type": "voices", "install": install()})


@app.route("GET", "/voices/{id}/sample")
def sample(r, id):
    if id not in [v[0] for v in VOICES]:
        raise Refused(404, "voce sconosciuta")
    if not installed():
        raise Refused(409, "Le voci non sono ancora sul PC.")
    out = io.BytesIO()
    with wave.open(out, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(murmur("Ciao, sono la voce che senti durante le chiamate.", id))
    return Response(out.getvalue(), kind="audio/wav")


# --- A voice without words --------------------------------------------------------------------------------------------

FORMANTS = {"a": (800, 1200), "e": (500, 1900), "i": (300, 2300), "o": (500, 900), "u": (320, 800)}
tables = {}


def table(vowel, pitch):
    """One turn of the sound of a vowel at this pitch."""
    if (vowel, pitch) not in tables:
        loud = [(h, sum(math.exp(-((h * pitch - f) / 170) ** 2) for f in FORMANTS[vowel]) / h ** .4 + .25 / h) for h in range(1, 3000 // pitch)]
        turn = [sum(a * math.sin(math.tau * h * i / 512) for h, a in loud) for i in range(512)]
        top = max(map(abs, turn))
        tables[vowel, pitch] = [x / top for x in turn]
    return tables[vowel, pitch]


def murmur(text, voice):
    """One vowel sound for each syllable, with the pauses of the text: enough to hear it and to move a mouth.
    16-bit mono samples, 24 kHz."""
    pitch = next((p for id, _, _, p in VOICES if id == voice), 150)
    plain = text.lower().translate(str.maketrans("àèéìòù", "aeeiou"))
    out, phase = array.array("h"), 0
    for k, part in enumerate(re.findall(r"[aeiou]+|[,;:.!?]", plain)):
        long = RATE * 15 // 100
        if part[0] not in FORMANTS:
            out.extend([0] * long)
            continue
        sound = table(part[0], pitch)
        step = int((1 + .06 * math.sin(k * 1.9) - .002 * k) * pitch * 512 * 65536 / RATE)
        out.extend([int(9000 * math.sin(math.pi * i / long) ** .7 * sound[(phase + i * step >> 16) & 511]) for i in range(long)])
        phase += long * step
    return out.tobytes()
