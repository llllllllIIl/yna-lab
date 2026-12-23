"""Claude's chats on the PC, the replies sent from the phone and the notifications."""
import asyncio
import os
import re
import unicodedata

from server import Refused, Response, file

from . import samples
from .state import ago, app, area, content, elapsed, events, live, publish, scaled, scenario, spawn, stamp

MOST = 100  # rows in one answer


def chat_id(number):
    return f"00000000-0000-4000-8000-{number:012d}"


def message(chat, role, text, at, work=None, images=()):
    chat["talk"].append({"id": f"{int(chat['id'][-12:]):08d}-0000-4000-9000-{len(chat['talk']) + 1:012d}", "role": role, "text": text, "at": at,
                         "work": work, "images": [image(i) for i in images]})


def image(number):
    _, width, height, caption = samples.IMAGES[number]
    return {"id": number, "width": width, "height": height, "caption": caption}


@area("chats")
def chats():
    known = {}
    for number, title, project, state, activity, since, updated, unread, question, talk in samples.CHATS:
        chat = known[chat_id(number)] = {"id": chat_id(number), "title": title, "project": project, "state": state, "activity": activity,
                                         "since": ago(since), "updatedAt": ago(updated), "unread": unread, "question": question, "talk": []}
        for m in talk:
            message(chat, m["role"], m["text"], ago(m["at"]), m.get("work"), m.get("images", ()))
    notices = [{"id": f"n{len(samples.NOTICES) - i}", "kind": kind, "chat": {"id": chat_id(number), "title": known[chat_id(number)]["title"]},
                "text": text, "at": ago(at), "images": [image(p) for p in images], "read": read}
               for i, (kind, number, text, at, images, read) in enumerate(samples.NOTICES)]
    return {"known": known, "notices": notices, "tickets": {}, "outcome": "answered",
            "settings": {"images": True, "question": True, "approval": True, "done": False, "failed": True, "muted": []}}


scenario("quiet", chats={"known": {}, "notices": []}, media={"songs": []}, system={"cpu": 4, "ram": 31, "gpu": 2})
scenario("working", start=lambda: rendering_at_work())
scenario("reply-uncertain", chats={"outcome": "uncertain"})
scenario("reply-failed", chats={"outcome": "failed"})


def rendering_at_work():
    """Rendering finishes three seconds after a phone connects."""
    chat = known(chat_id(samples.RENDERING))
    chat["talk"].pop()
    chat.update(state="working", activity="Crea la terza versione", since=ago(14), updatedAt=ago(0), unread=False, question=None)
    live.chats["notices"] = [n for n in live.chats["notices"] if n["read"] or n["chat"]["id"] != chat["id"]]

    async def end():
        await asyncio.sleep(3)
        last = samples.THREE_VERSIONS
        finish(chat, last["text"], last["images"], samples.WHICH_VERSION, last["work"])
    events.on_arrival(lambda: spawn(end()))


# --- Chats ------------------------------------------------------------------------------------------------------------

def known(id):
    if id not in live.chats["known"]:
        raise Refused(404, "chat non trovata")
    return live.chats["known"][id]


def public(chat):
    """The Chat of the contract."""
    talk = chat["talk"]
    shown = talk[-1]["images"] if talk[-1]["role"] == "claude" else []
    last = {m["role"]: m["text"] for m in talk}
    return {"id": chat["id"], "title": chat["title"], "project": chat["project"], "state": chat["state"], "activity": chat["activity"],
            "since": chat["since"], "updatedAt": chat["updatedAt"], "lastUser": last.get("user"), "lastClaude": last.get("claude"),
            "images": len(shown), "thumbnails": [i["id"] for i in shown[:4]], "unread": chat["unread"],
            "reply": ways(chat), "question": chat["question"]}


def ways(chat):
    """A question asked by the desktop app is answered only there; Rendering runs in a terminal, where a note gets through."""
    if chat["state"] == "closed":
        return ["resume", "copy"]
    if chat["id"] == chat_id(samples.RENDERING):
        return ["note", "copy"]
    return ["screen", "note", "copy"] if chat["state"] in ("asks", "needs_approval") else ["note", "copy", "screen"]


def open_chats():
    chats = [public(c) for c in live.chats["known"].values() if c["state"] != "closed"]
    return sorted(chats, key=lambda c: c["updatedAt"], reverse=True)


def plain(text):
    """Without capitals and accents, for searching."""
    return "".join(c for c in unicodedata.normalize("NFD", text.lower()) if not unicodedata.combining(c))


@app.route("GET", "/chats")
def get_chats(r):
    closed = sorted((public(c) for c in live.chats["known"].values() if c["state"] == "closed"), key=lambda c: c["updatedAt"], reverse=True)
    before = r.query.get("before")
    # The open ones are all in the first page.
    chats = [c for c in closed if c["updatedAt"] < before] if before else open_chats() + closed
    words = plain(r.query.get("query", ""))
    found = [c for c in chats if words in plain("\n".join([c["title"]] + [m["text"] for m in known(c["id"])["talk"]]))]
    return Response(found[:r.number("limit", 40, 1, MOST)])


@app.route("GET", "/chats/{id}/messages")
def messages(r, id):
    chat, limit = known(id), r.number("limit", 40, 1, MOST)
    ids = [m["id"] for m in chat["talk"]]
    end = ids.index(r.query["before"]) if r.query.get("before") in ids else len(ids)
    return {"chat": public(chat), "messages": chat["talk"][max(0, end - limit):end], "more": end > limit}


@app.route("GET", "/chats/{id}/images/{image}")
def picture(r, id, number):
    if number not in [i["id"] for m in known(id)["talk"] for i in m["images"]]:
        raise Refused(404, "immagine non trovata")
    name, full, _, _ = samples.IMAGES[number]
    path = scaled(name, r.number("w", full, 1, full), full)
    tag = f'"{os.path.basename(path)}"'
    if r.headers.get("if-none-match") == tag:
        return Response(status=304, headers={"ETag": tag})
    return file(path, ETag=tag)


def show(chat):
    publish({"type": "chat", "chat": public(chat)})


def finish(chat, text, images=(), question=None, work=None, state=None):
    """Claude ends a turn: the answer appears and, when it is worth it, a notification too."""
    message(chat, "claude", text, stamp(), work, images)
    chat.update(state="asks" if question else state or "done", activity=None, since=stamp(), updatedAt=stamp(), unread=True, question=question)
    show(chat)
    kind = "images" if images else "question" if question else "done"
    notify(kind, chat, {"images": f"Ha {len(images)} immagini da mostrarti", "done": "Ha finito"}.get(kind) or question["items"][0]["text"], images)


@app.route("POST", "/chats/{id}/read")
def read(r, id):
    chat = known(id)
    if chat["unread"]:
        chat["unread"] = False
        show(chat)
    mark_read([n["id"] for n in live.chats["notices"] if n["chat"]["id"] == id])


@app.route("POST", "/chats/{id}/open")
def open_on_pc(r, id):
    if known(id)["state"] == "closed":
        raise Refused(409, "Questa chat non è aperta sul PC.")


# --- Replies ----------------------------------------------------------------------------------------------------------

@app.route("POST", "/chats/{id}/reply")
def reply(r, id):
    chat, body = known(id), r.json
    text, client = str(body.get("text") or "").strip(), str(body.get("clientId") or "")
    if not text or not client:
        raise Refused(400, "la risposta è vuota")
    if client not in live.chats["tickets"]:
        live.chats["tickets"][client] = send(chat, text, body.get("via") or "auto", client)
    return Response(live.chats["tickets"][client], 202)


def send(chat, text, via="auto", client=""):
    """Starts a delivery; the rest arrives as events."""
    ways = public(chat)["reply"]
    via = ways[0] if via == "auto" else via
    if via == "screen":
        raise Refused(409, "Apri la chat sul PC e scrivi dallo schermo.")
    if via not in ways:
        raise Refused(409, "Questa chat è aperta sul PC: rispondi con una nota o in una copia." if via == "resume" else "In questo modo adesso non si può.")
    if via == "copy":
        copy = {**chat, "id": chat_id(100 + len(live.chats["known"])), "title": chat["title"] + " (copia)", "state": "closed", "talk": list(chat["talk"])}
        chat = live.chats["known"][copy["id"]] = copy
    ticket = {"deliveryId": f"d{len(live.chats['tickets']) + 1}-{int(elapsed() * 1000)}", "via": via}
    spawn(deliver(chat, text, ticket, client))
    return ticket


async def deliver(chat, text, ticket, client):
    def tell(state, words=None):
        publish({"type": "delivery", "id": ticket["deliveryId"], "clientId": client, "chatId": chat["id"], "state": state, "text": words})

    after = "closed" if chat["state"] == "closed" else "done"
    tell("sent")
    await asyncio.sleep(.4)
    if live.chats["outcome"] == "failed":
        return tell("failed", "Il messaggio non è partito: riprova.")
    if live.chats["outcome"] == "uncertain":
        await asyncio.sleep(2.6)
        return tell("uncertain", "Forse non è arrivato: controlla la chat sul PC.")
    tell("delivered")
    message(chat, "user", text, stamp())
    withdraw(chat)
    chat.update(state="working", activity="Legge la tua risposta", since=stamp(), updatedAt=stamp(), unread=False, question=None)
    show(chat)
    await asyncio.sleep(.4)
    tell("working")
    await asyncio.sleep(1.4)
    finish(chat, next(answer for words, answer in samples.ANSWERS if words in plain(text)), state=after)
    tell("answered")


# --- Notifications ----------------------------------------------------------------------------------------------------

def unread():
    return sum(not n["read"] for n in live.chats["notices"])


def notify(kind, chat, text, images=()):
    settings = live.chats["settings"]
    if not settings[kind] or chat["id"] in settings["muted"]:
        return
    notice = {"id": f"n{len(live.chats['notices']) + 1}-{int(elapsed() * 1000)}", "kind": kind, "chat": {"id": chat["id"], "title": chat["title"]},
              "text": text, "at": stamp(), "images": [image(i) for i in images], "read": False}
    live.chats["notices"].insert(0, notice)
    publish({"type": "notification", "notification": notice, "unread": unread()})


def withdraw(chat):
    """An answered question does not need its notification any more."""
    for notice in [n for n in live.chats["notices"] if n["chat"]["id"] == chat["id"] and n["kind"] in ("question", "approval") and not n["read"]]:
        live.chats["notices"].remove(notice)
        publish({"type": "notification_withdrawn", "id": notice["id"], "unread": unread()})
    mark_read([n["id"] for n in live.chats["notices"] if n["chat"]["id"] == chat["id"]])


def mark_read(ids):
    fresh = [n for n in live.chats["notices"] if n["id"] in ids and not n["read"]]
    for n in fresh:
        n["read"] = True
    if fresh:
        publish({"type": "read", "ids": [n["id"] for n in fresh], "unread": unread()})


@app.route("GET", "/notifications")
def notifications(r):
    return Response(live.chats["notices"][:r.number("limit", 50, 1, MOST)])


@app.route("POST", "/notifications/read")
def read_notifications(r):
    ids = [n["id"] for n in live.chats["notices"]] if r.json.get("all") else r.json.get("ids")
    if not isinstance(ids, list):
        raise Refused(400, "servono gli id")
    mark_read(ids)


@app.route("GET", "/notifications/settings")
def notice_settings(r):
    return live.chats["settings"]


@app.route("POST", "/notifications/settings")
def set_notice_settings(r):
    live.chats["settings"].update({k: v for k, v in r.json.items() if k in live.chats["settings"]})


# --- Sessions, for app 1.0 --------------------------------------------------------------------------------------------

def session(chat):
    return {"id": chat["id"], "cwd": "C:\\Lavori\\" + chat["project"], "title": chat["title"], "updatedAt": chat["updatedAt"], "messageCount": len(chat["talk"])}


@app.route("GET", "/sessions")
def sessions(r):
    newest = sorted(live.chats["known"].values(), key=lambda c: c["updatedAt"], reverse=True)
    return Response([session(c) for c in newest][:r.number("limit", 50, 1, MOST)])


@app.route("GET", "/sessions/{id}")
def one_session(r, id):
    if not re.fullmatch(r"[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", id):
        raise Refused(400, "id non valido")
    chat = known(id)
    return {"summary": session(chat), "messages": [{"role": "assistant" if m["role"] == "claude" else "user", "text": m["text"], "timestamp": m["at"]}
                                                   for m in chat["talk"]]}
