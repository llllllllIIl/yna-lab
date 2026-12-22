"""/ws/call and the older /ws/chat. Here is how a call works; what Claude says is in conversation.py."""
import asyncio
import datetime
import re
import traceback
import uuid

from server import Response

from . import conversation, voices
from .state import app, area, live, now, scenario, spawn, stamp

GRACE = 60  # seconds a call waits for a phone that lost the connection
ANSWER = 10  # seconds the phone has for a request
TROUBLE = {
    "login": "Sul PC Claude non è collegato al tuo account: apri Claude e accedi.",
    "limit": "Hai finito l'uso di Claude per ora: riprende alle 14.",
    "network": "Il PC non riesce a collegarsi a Claude: controlla la connessione.",
    "missing": "Sul PC non trovo Claude: installalo e riprova.",
    "unknown": "Qualcosa è andato storto: riprova.",
}


@area("call")
def call():
    """patience: seconds to answer Claude's question; tidy: the useless programs are closed; received: for the tests."""
    return {"calls": {}, "patience": 120, "trouble": None, "running": False, "tidy": False, "received": []}


scenario("approval-expiring", call={"patience": 25})
for name in TROUBLE:
    scenario("call-" + name, call={"trouble": name})


class Trouble(Exception):
    """The turn ends with one of the errors of the contract."""


class Call:
    """One conversation. It survives the connection: its messages wait here for the phone to come back."""

    def __init__(self, hello):
        self.id, self.mode, self.voice, self.context = hello.get("callId"), hello.get("mode") or "pc", hello.get("voice"), {}
        self.seq, self.log, self.queue, self.leaving = 0, [], None, None
        self.known, self.sentences, self.questions, self.requests = set(), 0, 0, 0
        self.turn, self.asked, self.answers = None, {}, {}
        self.farewell = None  # set by an answer that hangs up

    # What reaches the phone.

    def emit(self, type, sound=None, /, repeat=True, **fields):
        self.seq += 1
        entry = {"type": type, "seq": self.seq, **fields}, sound
        if repeat:
            self.log.append(entry)
        if self.queue:
            self.queue.put_nowait(entry)

    def voiced(self, id, text):
        if self.voice and voices.installed():
            self.emit("audio", voices.murmur(text, self.voice), id=id, rate=voices.RATE)

    def next_sentence(self):
        self.sentences += 1
        return f"s{self.sentences}"

    # What conversation.py uses.

    async def say(self, *sentences):
        for text in sentences:
            await asyncio.sleep(.35 + len(text) / 250)  # Claude writes it
            id = self.next_sentence()
            self.emit("sentence", id=id, text=text)
            self.voiced(id, text)

    async def doing(self, kind, text, seconds=.9):
        self.emit("activity", kind=kind, text=text)
        await asyncio.sleep(seconds)

    async def ask(self, question, details, risk="normal"):
        """True when the user agrees. Without an answer in time Claude says it and the turn ends."""
        await asyncio.sleep(.4)
        self.questions += 1
        id, sentence, patience = f"p{self.questions}", self.next_sentence(), live.call["patience"]
        request = {"id": id, "sentence": sentence, "question": question, "details": details, "risk": risk,
                   "expiresAt": stamp(now() + datetime.timedelta(seconds=patience))}
        self.asked[id] = request
        answer = self.answers[id] = asyncio.get_running_loop().create_future()
        self.emit("permission_request", **request)
        self.voiced(sentence, question)
        try:
            allowed = bool(await asyncio.wait_for(answer, patience))
            self.resolve(id, "allowed" if allowed else "denied")
            return allowed
        except asyncio.TimeoutError:
            self.resolve(id, "expired")
            await self.say("Tempo scaduto, non l'ho fatto.")
            raise conversation.Enough

    def resolve(self, id, outcome):
        if self.asked.pop(id, None):
            self.emit("permission_resolved", id=id, outcome=outcome)

    async def phone(self, op, **args):
        """Asks the phone to do something: (result, None) or (None, error)."""
        self.requests += 1
        id = f"r{self.requests}"
        answer = self.answers[id] = asyncio.get_running_loop().create_future()
        self.emit("phone_request", id=id, op=op, args=args, expiresAt=stamp(now() + datetime.timedelta(seconds=ANSWER)))
        try:
            reply = await asyncio.wait_for(answer, ANSWER)
        except asyncio.TimeoutError:
            return None, "failed"
        return (reply.get("result") or {}, None) if reply.get("ok") else (None, reply.get("error") or "failed")

    def show(self, chat, image=None):
        self.emit("show_chat", chatId=chat, image=image)

    # What the phone sends.

    def start(self, text):
        self.turn = spawn(self.run(text))

    async def run(self, text):
        outcome, error = "done", None
        try:
            if live.call["trouble"]:
                await asyncio.sleep(.8)
                raise Trouble(live.call["trouble"])
            await conversation.answer(self, text)
        except Trouble as trouble:
            outcome, error = "error", str(trouble)
        except Exception:  # a mistake in conversation.py: the phone must not wait for ever
            traceback.print_exc()
            outcome, error = "error", "unknown"
        self.emit("turn_end", outcome=outcome, error=error, text=TROUBLE.get(error))
        if self.farewell:
            self.end(self.farewell)

    def interrupt(self):
        if self.turn and not self.turn.done():
            self.turn.cancel()
            for id in list(self.asked):
                self.resolve(id, "cancelled")
            self.emit("turn_end", outcome="interrupted", error=None, text=None)
        self.turn = None

    def receive(self, m):
        live.call["received"].append(m)
        kind, id = m.get("type"), m.get("id")
        self.context.update(m.get("context") or {})
        if kind == "say":
            fresh = id not in self.known
            if fresh:
                self.known.add(id)
                self.interrupt()
            self.emit("heard", id=id)
            if fresh:
                self.start(str(m.get("text") or ""))
        elif kind == "interrupt":
            self.interrupt()
        elif kind in ("permission_response", "phone_result") and id in self.answers and not self.answers[id].done():
            self.answers[id].set_result(m.get("allow") is True if kind == "permission_response" else m)

    # Coming, going and coming back.

    def attach(self, last, resumed):
        if self.leaving:
            self.leaving.cancel()
        self.queue = asyncio.Queue()
        for entry in self.log if resumed else []:
            if entry[0]["seq"] > last:
                self.queue.put_nowait(entry)
        running = bool(self.turn and not self.turn.done())
        self.emit("ready", repeat=False, resumed=resumed, running=running, approvals=list(self.asked.values()))
        return self.queue

    def end(self, text=None):
        """The phone hung up, or the PC does it and says why."""
        live.call["calls"].pop(self.id, None)
        if self.turn:
            self.turn.cancel()
        if text:
            self.emit("ended", text=text)

    async def wait_for_return(self):
        await asyncio.sleep(GRACE)
        self.end()


@app.route("GET", "/demo/call")
def received(r):
    """What the phone sent during the calls, oldest first, for the tests."""
    return Response(live.call["received"])


@app.route("POST", "/demo/call/drop")
async def drop(r):
    """The connection falls, as when the phone changes network; the call waits for the phone."""
    await app.hang_up()
    return Response({"ok": True})


@app.socket("/ws/call")
async def talk(s):
    hello = await s.receive()
    if not isinstance(hello, dict) or hello.get("type") != "hello" or not hello.get("callId"):
        return
    calls, id = live.call["calls"], hello["callId"]
    resumed = id in calls
    for other in [c for c in calls.values() if c.id != id]:
        other.end("È iniziata un'altra chiamata.")
    live.call["received"].append(hello)
    call = calls[id] = calls.get(id) or Call(hello)
    call.context.update(hello.get("context") or {})
    queue = call.attach(int(hello.get("lastSeq") or 0), resumed)

    async def deliver():
        while True:
            message, sound = await queue.get()
            await s.send(message)
            if sound:
                await s.send(sound)
            if message["type"] == "ended":
                return await s.close()

    delivering = asyncio.create_task(deliver())
    if call.mode == "briefing" and not resumed:
        call.start(None)
    try:
        async for m in s:
            if isinstance(m, dict) and m.get("type") == "bye":
                live.call["received"].append(m)
                return call.end()
            if isinstance(m, dict):
                call.receive(m)
    finally:
        delivering.cancel()
        if call.queue is queue:
            call.queue = None
            if calls.get(id) is call and live.call["calls"] is calls:
                call.leaving = spawn(call.wait_for_return())


# --- App 1.0 ----------------------------------------------------------------------------------------------------------

class OldRun:
    """The same conversation in the messages of /ws/chat."""
    context, mode = {}, "pc"

    def __init__(self, socket, question):
        self.socket, self.answers = socket, {}
        self.mode = "phone" if question.get("mode") == "call-phone" else "pc"

    async def say(self, *sentences):
        for text in sentences:
            await asyncio.sleep(.6)
            await self.socket.send({"type": "assistant_text", "text": text})

    async def doing(self, kind, text):
        await self.socket.send({"type": "tool_use", "name": {"command": "Bash", "files": "Read"}.get(kind, kind), "summary": text})
        await asyncio.sleep(.8)

    async def ask(self, question, details, risk="normal"):
        id = str(uuid.uuid4())
        answer = self.answers[id] = asyncio.get_running_loop().create_future()
        await self.socket.send({"type": "permission_request", "id": id, "toolName": "Bash", "summary": details})
        try:
            return await asyncio.wait_for(answer, live.call["patience"])
        except asyncio.TimeoutError:
            return False

    async def phone(self, op, **args):
        return None, "failed"  # app 1.0 cannot do it

    def show(self, chat, image=None):
        pass


@app.socket("/ws/chat")
async def chat(s):
    pc, run, work = live.call, None, None

    async def answer(question):
        session = question.get("sessionId") or str(uuid.uuid4())
        await s.send({"type": "started", "sessionId": session})
        await conversation.answer(run, str(question.get("text") or ""))
        await s.send({"type": "done", "sessionId": session, "isError": False})

    def finished(_):
        pc["running"] = False

    try:
        async for m in s:
            kind = m.get("type") if isinstance(m, dict) else None
            if kind == "user_message" and pc["running"]:
                await s.send({"type": "busy"})
            elif kind == "user_message" and m.get("sessionId") and not re.fullmatch(r"[0-9a-fA-F-]{36}", str(m["sessionId"])):
                await s.send({"type": "error", "message": "sessione non valida"})
            elif kind == "user_message":
                pc["running"], run = True, OldRun(s, m)
                work = asyncio.create_task(answer(m))
                work.add_done_callback(finished)
            elif kind == "stop" and work and not work.done():
                work.cancel()
                await s.send({"type": "done", "sessionId": None, "isError": False, "stopped": True})
            elif kind == "permission_response" and run and m.get("id") in run.answers and not run.answers[m["id"]].done():
                run.answers[m["id"]].set_result(m.get("allow") is True)
    finally:
        if work:
            work.cancel()
