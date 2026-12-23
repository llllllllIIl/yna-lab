#!/usr/bin/env python3
"""The pretend PC against docs/api.md: every route, the order of the messages, the scenarios. Standard library only."""
import asyncio
import base64
import gzip
import http.client
import json
import os
import re
import socket
import struct
import threading
import time
import unittest
import uuid
from unittest import mock

import demo_pc  # noqa: F401 (adds the routes)
from pc import state

TIME = r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ"
RENDERING, BACKUP, TEXTS, CLOSED = (f"00000000-0000-4000-8000-{n:012d}" for n in (0, 1, 2, 4))
port = 0


def setUpModule():
    listening = threading.Event()

    def ready(number):
        global port
        port = number
        listening.set()

    async def main():
        state.reset("normal")
        await state.app.serve(0, ready)
    threading.Thread(target=lambda: asyncio.run(main()), daemon=True).start()
    assert listening.wait(10)


def ask(method, path, body=None, token="demo", headers=None):
    """(status, body, headers); JSON is decoded."""
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
    data = body if isinstance(body, (bytes, type(None))) else json.dumps(body).encode()
    c.request(method, path, data, {**({"Authorization": "Bearer " + token} if token else {}), **(headers or {})})
    r = c.getresponse()
    data = r.read()
    c.close()
    return r.status, json.loads(data) if "json" in r.headers.get("Content-Type", "") else data, r.headers


def get(path):
    status, body, _ = ask("GET", path)
    assert status == 200, (path, status, body)
    return body


def picture(name):
    with open(state.content(name + ".jpg"), "rb") as f:
        return f.read()


def begin(name):
    status, body, _ = ask("POST", "/demo", {"scenario": name}, token=None)
    assert status == 200, body


class Phone:
    """A WebSocket of the phone."""

    def __init__(self, path):
        self.s = socket.create_connection(("127.0.0.1", port), timeout=8)
        self.data = b""
        self.s.sendall((f"GET {path} HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer demo\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                        f"Sec-WebSocket-Key: {base64.b64encode(os.urandom(16)).decode()}\r\nSec-WebSocket-Version: 13\r\n\r\n").encode())
        while b"\r\n\r\n" not in self.data:
            more = self.s.recv(4096)
            if not more:
                raise EOFError
            self.data += more
        head, _, self.data = self.data.partition(b"\r\n\r\n")
        self.status = int(head.split()[1])

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.s.close()

    def read(self, n):
        while len(self.data) < n:
            more = self.s.recv(1 << 16)
            if not more:
                raise EOFError
            self.data += more
        out, self.data = self.data[:n], self.data[n:]
        return out

    def next(self):
        """A dict, bytes, or None when the PC closes."""
        a, n = self.read(2)
        n = int.from_bytes(self.read(2 if n == 126 else 8), "big") if n > 125 else n
        data = self.read(n)
        return None if a & 15 == 8 else data if a & 15 == 2 else json.loads(data) if a & 15 == 1 else (a & 15, data)

    def until(self, kind, **fields):
        """Everything up to the first message of this type with these fields."""
        seen = []
        while True:
            m = self.next()
            assert m is not None, ("closed before", kind, seen)
            seen.append(m)
            if isinstance(m, dict) and m["type"] == kind and all(m.get(k) == v for k, v in fields.items()):
                return seen

    def frame(self, first, data):
        mask, n = os.urandom(4), len(data)
        size = bytes([0x80 | n]) if n < 126 else b"\xfe" + struct.pack(">H", n) if n < 65536 else b"\xff" + struct.pack(">Q", n)
        self.s.sendall(bytes([first]) + size + mask + bytes(b ^ mask[i & 3] for i, b in enumerate(data)))

    def send(self, message):
        self.frame(0x81, json.dumps(message).encode())


def call(mode="pc", id=None, last=0, voice=None, context=None):
    phone = Phone("/ws/call")
    phone.send({"type": "hello", "v": 2, "callId": id or str(uuid.uuid4()), "mode": mode, "lastSeq": last, "model": "smart", "voice": voice, "context": context or {}})
    return phone


def say(phone, text):
    phone.send({"type": "say", "id": str(uuid.uuid4()), "text": text})


def spoken(messages):
    return [m["text"] for m in messages if isinstance(m, dict) and m["type"] == "sentence"]


class Test(unittest.TestCase):
    maxDiff = None

    def setUp(self):
        begin("normal")

    def shape(self, value, keys):
        self.assertEqual(set(value), set(keys.split()))


class Access(Test):
    def test_token(self):
        for path in ("/status", "/chats", "/media", "/voices", "/screens", "/ws/events"):
            self.assertEqual(ask("GET", path, token=None)[:2], (401, {"error": "non abbinato"}), path)
        self.assertEqual(ask("GET", "/status?token=demo", token=None)[0], 200)
        self.assertEqual(ask("GET", "/nothing")[0], 404)

    def test_health_and_pairing(self):
        status, body, _ = ask("GET", "/health", token=None)
        self.shape(body, "name version hostname id api")
        self.assertEqual((status, body["api"], body["hostname"]), (200, 2, "PC-Casa"))
        good = {"code": "123456", "deviceName": "iPhone"}
        self.assertEqual(ask("POST", "/pair", good, token=None)[1], {"token": "demo", "id": body["id"], "name": "PC-Casa"})
        for _ in range(5):
            self.assertEqual(ask("POST", "/pair", {"code": "000000"}, token=None)[0], 401)
        self.assertEqual(ask("POST", "/pair", good, token=None)[0], 429)
        self.shape(get("/network"), "id name port addresses")

    def test_foreign_host(self):
        self.assertEqual(ask("GET", "/health", headers={"Host": "example.com"})[0], 403)

    def test_two_at_once_and_large_messages(self):
        with Phone("/ws/screen?screen=1") as a, Phone("/ws/video?screen=0") as b:
            a.frame(0x01, b'{"type":"text","te')
            a.frame(0x89, b"hi")
            a.frame(0x80, b'xt":"' + b"a" * 70000 + b'"}')
            b.send({"type": "text", "erase": 0, "text": "ciao"})
            while (m := a.next()) != (10, b"hi"):
                self.assertIsNotNone(m)
            b.until("video")
            time.sleep(.3)
            self.assertEqual(sorted((i["screen"], len(i["text"])) for i in get("/demo/input")), [(0, 4), (1, 70000)])


class System(Test):
    def test_status_and_actions(self):
        s = get("/status")
        self.shape(s, "hostname cpu ram gpu streaming shutdownAt")
        self.assertTrue(30 < s["cpu"] < 38 and 64 < s["ram"] < 68 and 88 < s["gpu"] < 94 and s["shutdownAt"] is None)
        self.assertEqual([ask("POST", "/actions/" + a)[0] for a in ("lock", "sleep")], [204, 202])
        self.assertEqual(ask("POST", "/actions/shutdown", {"delayMinutes": 121})[0], 400)
        self.assertEqual(ask("POST", "/actions/shutdown", {"delayMinutes": 5})[0], 204)
        self.assertTrue(get("/status")["shutdownAt"])
        self.assertEqual(ask("POST", "/actions/cancel-shutdown")[0], 204)
        self.assertIsNone(get("/status")["shutdownAt"])

    def test_settings_and_log(self):
        self.assertEqual(get("/settings"), {"adMute": True})
        self.assertEqual(ask("POST", "/settings", {"adMute": False})[1], {"adMute": False})
        self.assertEqual(ask("POST", "/diagnostics/phone", gzip.compress(b'{"a":1}\n'), headers={"Content-Encoding": "gzip"})[0], 204)
        self.assertEqual(ask("POST", "/diagnostics/phone", gzip.compress(bytes(3 << 20)), headers={"Content-Encoding": "gzip"})[0], 413)

    def test_phone_frame(self):
        self.assertEqual(ask("POST", "/phone/frame?source=screen", b"\xff\xd8", headers={"Content-Type": "image/jpeg"})[0], 204)
        self.assertEqual(ask("POST", "/phone/frame", b"x", headers={"Content-Type": "image/png"})[0], 415)
        self.assertEqual(ask("POST", "/phone/frame", bytes((2 << 20) + 1), headers={"Content-Type": "image/jpeg"})[0], 413)


class Chats(Test):
    def test_list(self):
        chats = get("/chats")
        for c in chats:
            self.shape(c, "id title project state activity since updatedAt lastUser lastClaude images thumbnails unread reply question")
            self.assertIn(c["state"], ("working", "needs_approval", "asks", "done", "closed"))
            self.assertRegex(c["since"] + c["updatedAt"], f"^{TIME}{TIME}$")
        self.assertEqual([c["title"] for c in chats[:4]], ["Backup delle foto", "Rendering", "Testi per il sito", "Montaggio vacanze"])
        self.assertEqual(chats[1]["thumbnails"], ["12", "13", "14"])
        self.assertEqual([c["title"] for c in get("/chats?query=SICILIA")], ["Viaggio in Sicilia"])
        self.assertEqual(len(get("/chats?limit=2")), 2)
        self.assertEqual([c["state"] for c in get(f"/chats?before={chats[4]['updatedAt']}")], ["closed"] * 5)

    def test_messages_and_pictures(self):
        page = get(f"/chats/{RENDERING}/messages?limit=2")
        self.shape(page, "chat messages more")
        self.assertTrue(page["more"])
        self.shape(page["messages"][1], "id role text at work images")
        self.assertEqual([i["caption"] for i in page["messages"][1]["images"]], ["Ora blu", "Notte", "Alba"])
        older = get(f"/chats/{RENDERING}/messages?before={page['messages'][0]['id']}")
        self.assertEqual((len(older["messages"]), older["more"]), (4, False))
        for chat in get("/chats"):
            for i in [i for m in get(f"/chats/{chat['id']}/messages?limit=100")["messages"] for i in m["images"]]:
                path = f"/chats/{chat['id']}/images/{i['id']}"
                whole, small = ask("GET", path), ask("GET", path + "?w=400")
                self.assertEqual((whole[0], whole[1][:2], whole[2]["Content-Type"]), (200, b"\xff\xd8", "image/jpeg"))
                self.assertLess(len(small[1]), len(whole[1]))
                self.assertEqual(ask("GET", path, headers={"If-None-Match": whole[2]["ETag"]})[0], 304)
        self.assertEqual(ask("GET", f"/chats/{RENDERING}/images/99")[0], 404)
        self.assertEqual(ask("GET", f"/chats/{uuid.uuid4()}/messages")[0], 404)

    def test_reply(self):
        with Phone("/ws/events") as phone:
            phone.until("hello")
            body = {"text": "Vai con l'ora blu", "via": "auto", "clientId": "c1"}
            status, ticket, _ = ask("POST", f"/chats/{RENDERING}/reply", body)
            self.assertEqual((status, ticket["via"]), (202, "note"))
            self.assertEqual(ask("POST", f"/chats/{RENDERING}/reply", body)[1], ticket)
            seen = phone.until("delivery", state="answered")
            self.assertEqual([m["state"] for m in seen if m["type"] == "delivery"], ["sent", "delivered", "working", "answered"])
            self.assertEqual([m["seq"] for m in seen], sorted(m["seq"] for m in seen))
        self.assertIn("ora blu", get(f"/chats/{RENDERING}/messages")["messages"][-1]["text"])
        self.assertEqual(ask("POST", f"/chats/{RENDERING}/reply", {"text": "a", "via": "resume", "clientId": "c2"})[0], 409)
        self.assertEqual(ask("POST", f"/chats/{CLOSED}/reply", {"text": "a", "clientId": "c3"})[1]["via"], "resume")
        self.assertEqual([ask("POST", f"/chats/{c}/open")[0] for c in (RENDERING, CLOSED)], [204, 409])

    def test_notifications(self):
        notices = get("/notifications")
        for n in notices:
            self.shape(n, "id kind chat text at images read")
        self.assertEqual([n["kind"] for n in notices[:2]], ["images", "question"])
        with Phone("/ws/events") as phone:
            self.assertEqual(phone.until("hello")[0]["unread"], 2)
            self.assertEqual(ask("POST", f"/chats/{RENDERING}/read")[0], 204)
            self.assertEqual(phone.until("read")[-1]["unread"], 1)
        self.assertEqual(ask("POST", "/notifications/read", {"all": True})[0], 204)
        self.assertTrue(all(n["read"] for n in get("/notifications")))
        self.shape(get("/notifications/settings"), "images question approval done failed muted")
        self.assertEqual(ask("POST", "/notifications/settings", {"done": True})[0], 204)
        self.assertTrue(get("/notifications/settings")["done"])

    def test_sessions(self):
        self.shape(get("/sessions")[0], "id cwd title updatedAt messageCount")
        self.shape(get(f"/sessions/{TEXTS}")["messages"][0], "role text timestamp")
        self.assertEqual([ask("GET", "/sessions/" + i)[0] for i in ("x", str(uuid.uuid4()))], [400, 404])


class Events(Test):
    def test_hello_and_topics(self):
        with Phone("/ws/events") as phone:
            hello = phone.next()
            self.shape(hello, "type seq unread chats status media volume")
            self.assertEqual(len(hello["chats"]), 4)
            phone.send({"type": "watch", "topics": ["status", "media"]})
            phone.until("status")
            ask("POST", "/volume", {"percent": 40})
            self.assertEqual(phone.until("media")[-1]["volume"], 40)

    def test_coming_back(self):
        with Phone("/ws/events") as phone:
            seq = phone.next()["seq"]
        ask("POST", f"/chats/{RENDERING}/read")
        with Phone(f"/ws/events?since={seq}") as phone:
            self.assertEqual([m["type"] for m in phone.until("hello")], ["chat", "read", "hello"])
        with Phone("/ws/events?since=3") as phone:
            self.assertEqual(phone.next(), {"type": "reset"})


class Media(Test):
    def test_song_and_commands(self):
        m = get("/media")
        self.shape(m, "title artist album durationMs positionMs isPlaying shuffle repeat sourceApp hasArtwork isAd artworkId canSeek canNext canPrevious canShuffle canRepeat")
        self.assertEqual((m["title"], m["durationMs"]), ("Strade di mezzanotte", 205000))
        for _ in range(3):
            self.assertEqual(ask("GET", f"/media/artwork?id={get('/media')['artworkId']}")[1][:2], b"\xff\xd8")
            self.assertEqual(ask("POST", "/media/next")[0], 204)
        for c in ("pause", "previous", "shuffle", "repeat", "play", "toggle"):
            self.assertEqual(ask("POST", "/media/" + c)[0], 204)
        self.assertEqual(ask("POST", "/media/dance")[0], 404)
        self.assertEqual(ask("POST", "/media/seek", {"positionMs": 63000})[0], 204)
        self.assertEqual(get("/media")["positionMs"], 63000)
        self.assertEqual([ask("POST", "/media/open", {"query": "a" * n})[0] for n in (0, 101)], [204, 400])
        self.assertEqual([ask("POST", "/volume", {"percent": n})[0] for n in (30, 101)], [204, 400])
        self.assertEqual(get("/volume"), {"percent": 30})
        self.assertEqual(ask("GET", "/media/artwork?id=none")[0], 404)

    def test_equalizer(self):
        self.shape(get("/audio/eq"), "gainsDb preset bands presets")
        self.assertEqual([ask("POST", "/audio/eq", {"gainsDb": g, "preset": "bass"})[0] for g in ([0] * 10, [0] * 9, [13] * 10)], [204, 400, 400])

    def test_audio(self):
        for codec, frames in (("pcm16", 882), ("aac", 1024)):
            with Phone("/ws/audio?codec=" + codec) as phone:
                self.assertEqual(phone.next(), {"type": "format", "codec": codec, "sampleRate": 44100, "channels": 2, "framesPerPacket": frames})
                start = time.monotonic()
                for number in range(50):
                    packet = phone.next()
                    self.assertEqual(struct.unpack_from("<BBHI", packet), (1, 0, frames, number))
                    if codec == "pcm16":
                        self.assertEqual(len(packet), 16 + 4 * frames)
                self.assertAlmostEqual(time.monotonic() - start, 49 * frames / 44100, delta=.25)
                self.assertTrue(get("/status")["streaming"])
                ask("POST", "/media/pause")
                while not (packet := phone.next())[1] & 2:
                    pass
                self.assertEqual(len(packet), 16)
                ask("POST", "/media/play")

    def test_mp3(self):
        c = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
        c.request("GET", "/audio/stream.mp3?token=demo")
        r = c.getresponse()
        data = r.read(576 * 4)
        self.assertEqual((r.status, r.headers["Content-Type"]), (200, "audio/mpeg"))
        self.assertEqual({data[i:i + 3] for i in range(0, len(data), 576)}, {b"\xff\xfb\xb4"})
        c.close()


class Voices(Test):
    def test_install(self):
        v = get("/voices")
        self.shape(v["install"], "state done total error")
        self.shape(v["voices"][0], "id name description installed sizeMb")
        self.assertEqual([ask("GET", f"/voices/{i}/sample")[0] for i in ("F1", "Z9")], [409, 404])
        with Phone("/ws/events") as phone:
            phone.next()
            self.assertEqual(ask("POST", "/voices/install")[0], 202)
            self.assertEqual(phone.until("voices")[-1]["install"]["state"], "downloading")
        begin("voices-ready")
        self.assertEqual(ask("GET", "/voices/F1/sample")[1][:4], b"RIFF")
        self.assertEqual(ask("DELETE", "/voices")[0], 204)
        self.assertEqual(get("/voices")["install"]["state"], "missing")


class Screens(Test):
    def test_pictures(self):
        self.shape(get("/screens")[1], "index name x y width height primary")
        self.assertEqual(ask("GET", "/screens/1/snapshot.jpg?maxWidth=1280")[1][:2], b"\xff\xd8")
        self.assertEqual(ask("GET", "/screens/5/snapshot.jpg")[0], 404)

    def test_old_socket(self):
        with Phone("/ws/screen?screen=9") as phone:
            self.assertEqual(phone.next(), {"type": "error", "message": "schermo non trovato"})
            self.assertIsNone(phone.next())
        with Phone("/ws/screen?screen=0") as phone:
            self.assertEqual(phone.next(), {"type": "screen", "index": 0, "width": 1920, "height": 1080})
            self.assertEqual(phone.next()[:2], b"\xff\xd8")
            for m in ({"type": "down", "x": .1, "y": .2}, {"type": "move", "x": .3, "y": .2}):
                phone.send(m)
            time.sleep(.2)
        time.sleep(.2)
        self.assertEqual([i["type"] for i in get("/demo/input")], ["down", "move", "up"])

    def pictures(self, phone, many):
        out = []
        while len(out) < many:
            m = phone.next()
            if isinstance(m, bytes):
                out.append((struct.unpack_from("<BBHIq", m), m[16:]))
                phone.send({"type": "ack", "seq": out[-1][0][3]})
        return out

    def test_video(self):
        with Phone("/ws/video?screen=0&codec=h264") as phone:
            self.assertEqual(phone.next(), {"type": "video", "epoch": 1, "codec": "h264", "x": 0, "y": 0, "width": 1920, "height": 1080, "videoWidth": 1920, "videoHeight": 1080})
            self.assertEqual(phone.next(), {"type": "state", "state": "ok"})
            pointer = phone.next()
            self.shape(pointer, "type id w h hotX hotY rgba")
            self.assertEqual(len(base64.b64decode(pointer["rgba"])), 32 * 32 * 4)
            self.shape(phone.next(), "type x y visible")
            start = time.monotonic()
            film = self.pictures(phone, 45)
            self.assertAlmostEqual(time.monotonic() - start, 1.5, delta=.4)
            self.assertEqual([f[0][:4] for f in film[:2]], [(1, 1, 1, 1), (1, 0, 1, 2)])
            kinds = [p[4] & 31 for p in re.split(b"(?=\0\0\0\1)", film[0][1])[1:]]
            self.assertEqual(kinds[:3], [9, 7, 8])
            phone.send({"type": "refresh"})
            self.assertTrue(any(f[0][1] for f in self.pictures(phone, 10)))
            phone.send({"type": "ping", "t": 5.5})
            self.shape(phone.until("pong", t=5.5)[-1], "type t kbps rtt queue")
            for m in ({"type": "move", "x": .5, "y": .5}, {"type": "button", "button": "left", "down": True}, {"type": "wheel", "dx": 0, "dy": -34},
                      {"type": "text", "erase": 2, "text": "ciao"}, {"type": "key", "key": "ctrl+shift+left", "count": 1}):
                phone.send(m)
            self.assertEqual(phone.until("cursor")[-1], {"type": "cursor", "x": 960, "y": 540, "visible": True})
            time.sleep(.2)
        time.sleep(.2)
        done = get("/demo/input")
        self.assertEqual([i["type"] for i in done], ["move", "button", "wheel", "text", "key", "button"])
        self.assertFalse(done[-1]["down"])

    def test_video_without_acks_slows_down(self):
        with Phone("/ws/video?screen=1") as phone:
            start, count = time.monotonic(), 0
            while time.monotonic() - start < 1.5:
                count += isinstance(phone.next(), bytes)
            self.assertLess(count, 14)

    def test_pointer_over_a_field(self):
        with Phone("/ws/video?screen=1&codec=jpeg") as phone:
            self.assertEqual(phone.until("video")[-1]["codec"], "jpeg")
            header, data = self.pictures(phone, 1)[0]
            self.assertEqual((header[:2], data[:2]), ((2, 1), b"\xff\xd8"))
            for y, id in ((.78, 2), (.2, 1), (.78, 2)):
                phone.send({"type": "move", "x": .4, "y": y})
                known = phone.until("cursorShape")[-1]
                self.assertEqual(known["id"], id)
            self.assertNotIn("rgba", known)


class Calls(Test):
    def test_question_and_card(self):
        with call() as phone:
            self.assertEqual(phone.next(), {"type": "ready", "seq": 1, "resumed": False, "running": False, "approvals": []})
            say(phone, "Cosa ha fatto la chat Rendering?")
            seen = phone.until("turn_end")
            self.assertEqual([m["type"] for m in seen], ["heard", "activity", "show_chat", "sentence", "sentence", "turn_end"])
            self.assertEqual((seen[2]["chatId"], seen[2]["image"], seen[-1]["outcome"]), (RENDERING, "12", "done"))
            self.assertEqual([m["seq"] for m in seen], list(range(2, 8)))

    def test_what_the_phone_sent_and_a_drop(self):
        with call(id="call-1") as phone:
            say(phone, "Ciao")
            phone.until("turn_end")
            self.assertEqual([m["type"] for m in get("/demo/call")], ["hello", "say"])
            ask("POST", "/demo/call/drop")
        with call(id="call-1", last=99) as phone:
            self.assertTrue(phone.next()["resumed"])

    def test_every_chat_by_name(self):
        for name, words in (("i testi per il sito", "Tono ironico o più diretto?"), ("il backup delle foto", "Sta ancora lavorando: copia le foto di agosto."),
                            ("il montaggio", "Ecco i due fotogrammi.")):
            with call() as phone:
                say(phone, f"A che punto è {name}?")
                self.assertIn(words, spoken(phone.until("turn_end")))

    def test_approval(self):
        for allow, words in ((True, "Fatto, liberati 4,8 GB."), (False, "Va bene, li lascio aperti.")):
            begin("normal")
            with call() as phone:
                say(phone, "Il PC è lento, chiudi quello che non serve")
                request = phone.until("permission_request")[-1]
                self.shape(request, "type seq id sentence question details risk expiresAt")
                self.assertEqual(ask("GET", "/screens/0/snapshot.jpg")[1], picture("schermo-0-programmi-1280"))
                phone.send({"type": "permission_response", "id": request["id"], "allow": allow})
                seen = phone.until("turn_end")
                self.assertEqual(seen[0]["outcome"], "allowed" if allow else "denied")
                self.assertIn(words, spoken(seen))
            self.assertEqual(get("/status")["ram"] < 55, allow)

    def test_approval_without_an_answer(self):
        for patience, end in ((120, "interrupted"), (.3, "done")):
            begin("normal")
            state.live.call["patience"] = patience
            with call() as phone:
                say(phone, "Chiudi i programmi che non servono")
                phone.until("permission_request")
                if end == "interrupted":
                    phone.send({"type": "interrupt"})
                resolved = phone.until("permission_resolved")[-1]
                self.assertEqual(resolved["outcome"], "cancelled" if end == "interrupted" else "expired")
                self.assertEqual(phone.until("turn_end")[-1]["outcome"], end)
            self.assertEqual(ask("GET", "/screens/0/snapshot.jpg")[1], picture("schermo-0-1280"))

    def test_two_phones(self):
        """Both hear of a reply; each one looks at its own monitor; the second call ends the first."""
        with Phone("/ws/events") as one, Phone("/ws/events") as two, Phone("/ws/video?screen=0") as left, Phone("/ws/video?screen=1&codec=jpeg") as right:
            self.assertEqual((left.next()["x"], right.next()["x"]), (0, 1920))
            ask("POST", f"/chats/{RENDERING}/reply", {"text": "Alba", "clientId": "both"})
            seen = [[m["type"] for m in phone.until("delivery", state="answered")] for phone in (one, two)]
            self.assertEqual(seen[0], seen[1])
            for phone, codec in ((left, 1), (right, 2)):
                while not isinstance(m := phone.next(), bytes):
                    pass
                self.assertEqual(m[0], codec)
            with call() as first, call() as second:
                self.assertTrue(first.until("ended")[-1]["text"])
                say(second, "Grazie")
                self.assertEqual(spoken(second.until("turn_end")), ["Quando vuoi."])

    def test_phone_requests(self):
        with call() as phone:
            say(phone, "Aggiungi dentista domani alle 15")
            phone.send({"type": "permission_response", "id": phone.until("permission_request")[-1]["id"], "allow": True})
            request = phone.until("phone_request")[-1]
            self.assertEqual((request["op"], request["args"]["title"], request["args"]["start"][10:]), ("agenda_add", "Dentista", "T15:00"))
            phone.send({"type": "phone_result", "id": request["id"], "ok": True, "result": {"id": "1"}})
            self.assertEqual(spoken(phone.until("turn_end")), ["Fatto, Dentista è in agenda domani alle 15."])
            say(phone, "Svegliami alle 7 e mezza nei giorni feriali")
            phone.send({"type": "permission_response", "id": phone.until("permission_request")[-1]["id"], "allow": True})
            request = phone.until("phone_request")[-1]
            self.assertEqual((request["op"], request["args"]), ("alarm_add", {"hour": 7, "minute": 30, "weekdays": [2, 3, 4, 5, 6], "label": "Sveglia"}))
            phone.send({"type": "phone_result", "id": request["id"], "ok": False, "error": "not_authorized"})
            self.assertIn("permesso", spoken(phone.until("turn_end"))[0])
            say(phone, "Apri la musica")
            self.assertEqual(phone.until("phone_request")[-1]["args"], {"section": "music"})

    def test_briefing_interrupt_and_goodbye(self):
        agenda = [{"id": "1", "title": "Dentista", "start": "2026-12-22T15:00", "end": "2026-12-22T15:30", "priority": True, "done": False}]
        with call("briefing", context={"agenda": agenda}) as phone:
            seen = spoken(phone.until("turn_end"))
            self.assertEqual(seen[:3], ["Buongiorno!", "Oggi hai un impegno.", "Il più importante è Dentista alle 15."])
            say(phone, "Racconta come funziona un rendering")
            phone.until("sentence")
            phone.send({"type": "interrupt"})
            self.assertEqual(phone.until("turn_end")[-1]["outcome"], "interrupted")
            say(phone, "A dopo")
            phone.until("ended")
            self.assertIsNone(phone.next())

    def test_coming_back(self):
        id = str(uuid.uuid4())
        with call(id=id) as phone:
            say(phone, "Chiudi i programmi che non servono")
            request = phone.until("permission_request")[-1]
        with call(id=id, last=2) as phone:
            seen = phone.until("ready")
            self.assertEqual([m["seq"] for m in seen[:-1]], list(range(3, request["seq"] + 1)))
            self.assertEqual((seen[-1]["resumed"], seen[-1]["running"], seen[-1]["approvals"][0]["id"]), (True, True, request["id"]))
            phone.send({"type": "bye"})

    def test_pc_voice(self):
        begin("voices-ready")
        with call(voice="F1") as phone:
            say(phone, "Ciao")
            phone.until("sentence")
            sound, samples = phone.next(), phone.next()
            self.assertEqual((sound["type"], sound["id"], sound["rate"]), ("audio", "s1", 24000))
            self.assertGreater(len(samples), 24000)

    def test_app_1(self):
        with Phone("/ws/chat") as phone:
            phone.send({"type": "user_message", "text": "Chiudi i programmi che non servono", "mode": "call-pc"})
            id = phone.until("permission_request")[-1]["id"]
            with Phone("/ws/chat") as other:
                other.send({"type": "user_message", "text": "Ciao"})
                self.assertEqual(other.next(), {"type": "busy"})
            phone.send({"type": "permission_response", "id": id, "allow": True})
            self.assertFalse(phone.until("done")[-1]["isError"])


class Scenarios(Test):
    def test_all_answer(self):
        names = ask("GET", "/demo", token=None)[1]["scenarios"]
        paths = ("/health", "/status", "/chats", "/notifications", "/media", "/voices", "/screens", "/settings")
        odd = {"unknown-phone": {401}, "old": {200, 404}, "quiet": {200, 204}, "music-none": {200, 204}}
        for name in names:
            begin(name)
            if name == "asleep":
                with self.assertRaises((ConnectionError, http.client.HTTPException)):
                    ask("GET", "/health")
                continue
            some = paths[:2] if name == "slow" else paths
            self.assertLessEqual({ask("GET", p)[0] for p in some[1:]}, odd.get(name, {200}), name)
            self.assertEqual(ask("GET", "/health")[0], 200, name)
        self.assertEqual(ask("POST", "/demo", {"scenario": "no"}, token=None)[0], 404)

    def test_working(self):
        begin("working")
        with Phone("/ws/events") as phone:
            hello = phone.next()
            self.assertEqual({c["id"]: c["state"] for c in hello["chats"]}[RENDERING], "working")
            notice = phone.until("notification")[-1]["notification"]
            self.assertEqual((notice["kind"], len(notice["images"])), ("images", 3))

    def test_quiet_old_ad(self):
        begin("quiet")
        with Phone("/ws/events") as phone:
            hello = phone.next()
            self.assertEqual((hello["chats"], hello["media"], hello["unread"]), ([], None, 0))
        begin("old")
        self.assertNotIn("api", get("/health"))
        begin("music-none")
        self.assertEqual(ask("GET", "/media")[0], 204)
        ask("POST", "/media/open", {"query": ""})
        time.sleep(1.8)
        self.assertEqual(get("/media")["title"], "Strade di mezzanotte")
        begin("music-ad")
        self.assertTrue(get("/media")["isAd"])
        self.assertEqual(ask("POST", "/media/seek", {"positionMs": 1})[0], 409)

    def test_troubles(self):
        begin("call-limit")
        with call() as phone:
            say(phone, "Ciao")
            end = phone.until("turn_end")[-1]
            self.assertEqual((end["outcome"], end["error"], bool(end["text"])), ("error", "limit", True))
        begin("normal")
        with mock.patch("pc.conversation.answer", side_effect=KeyError("title")), mock.patch("traceback.print_exc"), call() as phone:
            say(phone, "Ciao")
            self.assertEqual(phone.until("turn_end")[-1]["error"], "unknown")
        begin("reply-failed")
        with Phone("/ws/events") as phone:
            phone.next()
            ask("POST", f"/chats/{BACKUP}/reply", {"text": "a", "clientId": "c"})
            self.assertTrue(phone.until("delivery", state="failed")[-1]["text"])
        begin("no-sound")
        with Phone("/ws/audio") as phone:
            self.assertEqual(phone.next()["type"], "error")
            self.assertIsNone(phone.next())

    def test_screens(self):
        for name in ("locked", "missing", "retry", "elevated"):
            begin("screen-" + name)
            with Phone("/ws/video") as phone:
                phone.until("state", state=name)
                phone.send({"type": "key", "key": "a"})
                if name == "elevated":
                    while not isinstance(phone.next(), bytes):
                        pass
            self.assertEqual(get("/demo/input"), [])
        begin("screen-jpeg")
        with Phone("/ws/video?codec=h264") as phone:
            self.assertEqual(phone.next()["codec"], "jpeg")


if __name__ == "__main__":
    unittest.main()
