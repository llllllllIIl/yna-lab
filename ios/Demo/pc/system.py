"""The PC itself: who it is, pairing, CPU and memory, the power buttons, the app's log."""
import asyncio
import datetime
import ipaddress
import math
import re
import zlib

from server import HangUp, Refused, Response

from .state import app, area, elapsed, live, now, scenario

ID, NAME, CODE, TOKEN = "5b1d6a3e-7c42-4f0b-9d18-2a6e0c94f7b1", "PC-Casa", "123456", "demo"
OPEN = {"/health", "/pair", "/pairing", "/demo"}  # no token needed
NEW = ("/network", "/chats", "/notifications", "/voices", "/diagnostics", "/ws/events", "/ws/call", "/ws/audio", "/ws/video", "/media/seek", "/media/open")
LOCKED_FOR = 300  # seconds after five wrong codes
MOST_LOG = 2 << 20


@area("system")
def system():
    return {"api": 2, "version": "2.0.0+demo", "known": True, "awake": True, "delay": 0, "cpu": 34, "ram": 66, "gpu": 91,
            "shutdownAt": None, "adMute": True, "wrongCodes": 0, "lockedAt": None}


scenario("shutdown", start=lambda: shut_down_in(14))
scenario("old", system={"api": 1, "version": "1.4.0"})
scenario("unknown-phone", system={"known": False})
scenario("slow", system={"delay": 1.5})
scenario("asleep", system={"awake": False})


# --- Who may ask ------------------------------------------------------------------------------------------------------

def host_allowed(host):
    """An IP address, localhost, a single-label name, *.local or *.ts.net."""
    name = re.sub(r":\d+$", "", host).strip("[]").lower()
    try:
        return bool(ipaddress.ip_address(name))
    except ValueError:
        return bool(re.fullmatch(r"[a-z0-9-]+(\.local|(\.[a-z0-9-]+)*\.ts\.net)?", name))


@app.guard
async def check(r):
    if r.path.split("/")[1] == "demo":
        return None
    if not live.system["awake"]:
        raise HangUp
    if live.system["delay"]:
        await asyncio.sleep(live.system["delay"])
    if not host_allowed(r.headers.get("host", "")):
        return Response(status=403)
    if r.path not in OPEN and not (live.system["known"] and r.token == TOKEN):
        return Response({"error": "non abbinato"}, 401)
    if live.system["api"] < 2 and r.path.startswith(NEW):
        return Response(status=404)


# --- Identity and pairing ---------------------------------------------------------------------------------------------

@app.route("GET", "/health")
def health(r):
    answer = {"name": "YNA Lab", "version": live.system["version"], "hostname": NAME}
    return {**answer, "id": ID, "api": live.system["api"]} if live.system["api"] > 1 else answer


@app.route("POST", "/pair")
def pair(r):
    pc = live.system
    if pc["lockedAt"] is not None and elapsed() - pc["lockedAt"] < LOCKED_FOR:
        raise Refused(429, "troppi tentativi, riprova tra 5 minuti")
    if r.json.get("code") != CODE:
        pc["wrongCodes"] += 1
        if pc["wrongCodes"] >= 5:
            pc["wrongCodes"], pc["lockedAt"] = 0, elapsed()
        raise Refused(401, "codice errato")
    pc["wrongCodes"], pc["known"] = 0, True
    return {"token": TOKEN, "id": ID, "name": NAME} if pc["api"] > 1 else {"token": TOKEN}


@app.route("GET", "/pairing")
def pairing(r):
    host, _, port = r.headers.get("host", "").partition(":")
    if host != "localhost":
        return Response(status=403)
    link = f"ynalab://pair?v=1&id={ID}&name={NAME}&code={CODE}&p={port or 80}&h=127.0.0.1"
    page = (f'<!DOCTYPE html><html lang="it"><meta charset="utf-8"><title>YNA Lab, abbinamento</title>'
            f'<p>Codice di abbinamento: <b>{CODE}</b></p><p><a href="{link.replace("&", "&amp;")}">Collega questo telefono</a></p></html>')
    return Response(page.encode(), kind="text/html; charset=utf-8")


@app.route("GET", "/network")
def network(r):
    port = r.headers.get("host", "").rpartition(":")[2]
    return {"id": ID, "name": NAME, "port": int(port) if port.isdigit() else 80,
            "addresses": [{"host": "192.168.1.20", "kind": "lan"}, {"host": "pc-casa.local", "kind": "mdns"},
                          {"host": "100.101.102.103", "kind": "tailscale"}]}


# --- Status and actions -----------------------------------------------------------------------------------------------

def moving(name, width, speed):
    """A small wave around the usual value, which is also the first one."""
    t = elapsed() * speed
    return round(min(100, live.system[name] + width * (math.sin(t) + .4 * math.sin(2.7 * t))), 1)


def status():
    at = live.system["shutdownAt"]
    return {"hostname": NAME, "cpu": moving("cpu", 2.2, .5), "ram": moving("ram", .5, .13), "gpu": moving("gpu", 1.6, .31),
            "streaming": live.media["listeners"] > 0,
            # Seven decimals and the PC's own offset, as the real program writes it.
            "shutdownAt": at.strftime("%Y-%m-%dT%H:%M:%S.%f0") + at.strftime("%z")[:3] + ":" + at.strftime("%z")[3:] if at and at > now() else None}


def shut_down_in(minutes):
    live.system["shutdownAt"] = now() + datetime.timedelta(minutes=minutes)


@app.route("GET", "/status")
def get_status(r):
    return status()


@app.route("POST", "/actions/lock")
def lock(r):
    pass


@app.route("POST", "/actions/sleep")
def sleep(r):
    """The pretend PC stays awake, or whatever comes next would fail: the scenario "asleep" is for that."""
    return Response(status=202)


@app.route("POST", "/actions/shutdown")
def shutdown(r):
    minutes = r.json.get("delayMinutes", 0)
    if not isinstance(minutes, int) or not 0 <= minutes <= 120:
        raise Refused(400, "il ritardo deve essere tra 0 e 120 minuti")
    shut_down_in(minutes)


@app.route("POST", "/actions/cancel-shutdown")
def cancel_shutdown(r):
    live.system["shutdownAt"] = None


@app.route("GET", "/settings")
def settings(r):
    return {"adMute": live.system["adMute"]}


@app.route("POST", "/settings")
def set_settings(r):
    live.system["adMute"] = bool(r.json.get("adMute", live.system["adMute"]))
    return settings(r)


# --- The app's own log ------------------------------------------------------------------------------------------------

@app.route("POST", "/diagnostics/phone")
def diagnostics(r):
    size = len(r.body)
    if r.headers.get("content-encoding") == "gzip" and size <= MOST_LOG:
        try:
            size = len(zlib.decompressobj(31).decompress(r.body, MOST_LOG + 1))
        except zlib.error:
            raise Refused(400, "registro non leggibile")
    if size > MOST_LOG:
        raise Refused(413, "registro troppo grande")
