"""What Claude answers in a call. The first answer whose words are in what the user says is the good one.

    @when("grazie", "perfetto")
    async def thanks(call, text):
        await call.say("Quando vuoi.")
"""
import datetime
import re

from . import samples
from .chats import chat_id, plain, send
from .state import live, now
from .system import status

answers = []


class Enough(Exception):
    """Nothing more to say in this turn."""


def when(*words):
    """Each entry is a word or a phrase, without capitals and accents; "metti+sveglia" wants both."""
    def add(handler):
        answers.append((words, handler))
        return handler
    return add


async def answer(call, text):
    try:
        await choose(call, text)
    except Enough:
        pass


async def choose(call, text):
    if text is None:
        return await briefing(call, "")
    heard = plain(text).replace("’", "'")
    for words, handler in answers:
        if any(all(piece in heard for piece in word.split("+")) for word in words):
            return await handler(call, heard)
    await (guide if call.mode == "phone" else fallback)(call, heard)


async def fallback(call, text):
    await call.say("Va bene.", "Vuoi che guardi lo schermo del PC o una delle tue chat?")


# --- The PC -----------------------------------------------------------------------------------------------------------

@when("cestino")
async def empty_bin(call, text):
    if await call.ask("Svuoto il cestino?", "Clear-RecycleBin -Force", risk="high"):
        await call.doing("command", "Svuoto il cestino")
        await call.say("Fatto, liberati 3,1 GB.")
    else:
        await call.say("Va bene, il cestino resta com'è.")


@when("lent", "memoria", "non serve", "non servono", "chiudi+programmi", "libera")
async def close_programs(call, text):
    await call.doing("command", "Guardo i programmi aperti")
    if live.call["tidy"]:
        return await call.say("Ho già chiuso quello che non serviva: il resto della memoria è del rendering.")
    live.screen["taskManager"] = True
    await call.say("Tre programmi fermi occupano 4,8 GB.")
    try:
        allowed = await call.ask("Chiudo Chrome, Steam e Discord?", "Stop-Process -Name chrome, steam, Discord")
    finally:
        live.screen["taskManager"] = False
    if allowed:
        await call.doing("command", "Chiudo i programmi")
        live.call["tidy"], live.system["ram"] = True, live.system["ram"] - 15
        await call.say("Fatto, liberati 4,8 GB.", "Il rendering adesso va più veloce.")
    else:
        await call.say("Va bene, li lascio aperti.")


@when("cosa vedi", "guarda lo schermo", "sullo schermo", "cosa c'e")
async def look(call, text):
    if call.mode == "phone" or call.context.get("view") in ("phone", "camera"):
        return await guide(call, text)
    second = call.context.get("screen") == 1
    await call.doing("screen", f"Guardo lo schermo {2 if second else 1}")
    if second:
        await call.say("Qui ci sono le tre versioni della villa e, accanto, la musica.")
    else:
        await call.say("C'è il rendering della villa.", "È al 62 per cento e mancano 14 minuti.")


@when("come sta il pc", "come va il pc", "come sta andando il pc", "processore", "scheda grafica")
async def health(call, text):
    s = status()
    await call.doing("command", "Controllo il PC")
    await call.say(f"Il processore è al {s['cpu']:.0f} per cento e la memoria al {s['ram']:.0f}.",
                   "La scheda grafica lavora al massimo per il rendering." if s["gpu"] > 60 else "La scheda grafica è libera.")


# --- The chats --------------------------------------------------------------------------------------------------------

def named(call, text):
    """The chat the user talks about, or the one open on the phone."""
    for chat in live.chats["known"].values():
        if plain(chat["title"]) in text or plain(chat["project"]) in text:
            return chat
    return live.chats["known"].get(call.context.get("chat"))


@when("rispondi", "digli", "dille", "scrivi a", "manda a", "di' a", "di a ")
async def reply(call, text):
    chat = named(call, text)
    if not chat:
        return await call.say("A quale chat?")
    words = re.split(r"^.*?(?:rispondi|digli|dille|scrivi|manda|di'?)\b(?: a(?:lla)?(?: chat)? " + re.escape(plain(chat["title"])) + r")?[\s,:]*(?:di |che )?", text, maxsplit=1)[-1].strip(" .")
    if not words:
        return await call.say(f"Che cosa scrivo a {chat['title']}?")
    words = words[0].upper() + words[1:]
    if await call.ask(f"Mando a {chat['title']}: «{words}»?", f"A: {chat['title']}\n\n{words}"):
        send(chat, words)
        await call.say("Mandato.", "Ti avviso quando risponde.")
    else:
        await call.say("Va bene, non lo mando.")


@when("rendering", "testi", "backup", "montaggio", "cosa ha fatto+chat", "questa chat")
async def read(call, text):
    chat = named(call, text)
    if not chat:
        await call.doing("chats", "Leggo le tue chat")
        return await call.say("Non trovo questa chat sul PC.")
    await call.doing("chats", f"Leggo «{chat['title']}»")
    last = chat["talk"][-1]
    images = last["images"]
    call.show(chat["id"], images[0]["id"] if images else None)
    if chat["id"] == chat_id(samples.RENDERING) and images:
        await call.say("Tre versioni della villa.", "Nell'ora blu si vedono meglio le vetrate.")
    elif chat["state"] == "working":
        await call.say(f"Sta ancora lavorando: {chat['activity'][0].lower() + chat['activity'][1:]}.")
    elif chat["question"]:
        item = chat["question"]["items"][0]
        await call.say("Ti ha fatto una domanda.", item["text"])
    else:
        await call.say(*re.split(r"(?<=[.?!]) ", last["text"]))


@when("le chat", "mie chat", "novita", "cosa e successo", "cosa e' successo")
async def news(call, text):
    await call.doing("chats", "Leggo le tue chat")
    await call.say(*chat_news() or ["Non c'è niente di nuovo."])


def chat_news():
    said = []
    for chat in live.chats["known"].values():
        images = chat["talk"][-1]["images"]
        if chat["state"] == "working":
            said.append(f"{chat['title']} sta lavorando.")
        elif chat["unread"] and images:
            said.append(f"{chat['title']} ha {len(images)} immagini da mostrarti.")
        elif chat["question"]:
            said.append(f"{chat['title']} ti chiede: {chat['question']['items'][0]['text']}")
    return said


# --- The agenda and the alarms of the phone ---------------------------------------------------------------------------

DAYS = ["lunedi", "martedi", "mercoledi", "giovedi", "venerdi", "sabato", "domenica"]
WORDS = {"un quarto": 15, "mezza": 30, "mezzo": 30, "tre quarti": 45}
NUMBERS = ["mezzanotte", "una", "due", "tre", "quattro", "cinque", "sei", "sette", "otto", "nove", "dieci", "undici", "mezzogiorno"]
TIME = r"\b(?:alle?|all'|dalle)\s*(\d{1,2}|" + "|".join(NUMBERS) + r")(?:[:.](\d\d)| e (\d{1,2}|un quarto|mezz[ao]|tre quarti))?\b"
DAY = r"\b(?:per |di )?(oggi|dopodomani|domani|" + "|".join(DAYS) + r")\b"


def spoken_time(text, default):
    """The time in "alle 7 e mezza", as (hour, minute)."""
    found = re.search(TIME, text)
    if not found:
        return default
    hour, minutes, words = found.groups()
    hour = int(hour) if hour.isdigit() else NUMBERS.index(hour)
    return hour % 24, int(minutes or 0) if not words else int(words) if words.isdigit() else WORDS[words]


def clock(hour, minute):
    return f"{hour}:{minute:02d}" if minute else str(hour)


def at(hour, minute):
    return ("all'" if hour == 1 else "alle ") + clock(hour, minute)


def spoken_day(text):
    """The day in the text, tomorrow when there is none, and how to say it."""
    today, found = now().date(), re.search(DAY, text)
    word = found[1] if found else "domani"
    if word in DAYS:
        day = today + datetime.timedelta(days=(DAYS.index(word) - today.weekday() - 1) % 7 + 1)
        return day, word.replace("di", "dì") if word != "domenica" and word != "sabato" else word
    return today + datetime.timedelta(days={"oggi": 0, "domani": 1, "dopodomani": 2}[word]), word


async def refused(call, error, what):
    await call.say({"not_authorized": f"Sul telefono non ho il permesso di usare {what}: si accende nelle impostazioni dell'app.",
                    "not_found": "Non l'ho trovato sul telefono."}.get(error, "Il telefono non ci è riuscito."))


async def events_on(call, first, last):
    found, error = await call.phone("agenda_list", **{"from": first.isoformat(), "to": last.isoformat()})
    return sorted((found or {}).get("events") or [], key=lambda e: e["start"]), error


async def event_named(call, text):
    today = now().date()
    await call.doing("agenda", "Leggo l'agenda", .4)
    events, error = await events_on(call, today, today + datetime.timedelta(days=7))
    if error:
        await refused(call, error, "l'agenda")
        return None
    named = next((e for e in events if any(len(w) > 3 and w in text for w in re.findall(r"\w+", plain(e["title"])))), None)
    if not named:
        await call.say("Non trovo questo appuntamento nei prossimi sette giorni.")
    return named


@when("svegliami", "sveglia+metti", "sveglia+imposta", "sveglia+aggiungi", "sveglia+punta", "sveglia+crea")
async def add_alarm(call, text):
    hour, minute = spoken_time(text, (7, 0))
    working = "feriali" in text or "lavorativi" in text
    weekdays = [2, 3, 4, 5, 6] if working else [1, 2, 3, 4, 5, 6, 7] if "ogni giorno" in text or "tutti i giorni" in text else []
    often = ", nei giorni feriali" if working else ", tutti i giorni" if weekdays else ""
    if not await call.ask(f"Metto la sveglia {at(hour, minute)}{often}?", f"{hour:02d}:{minute:02d}\n{often.strip(', ') or 'una volta sola'}"):
        return await call.say("Va bene, niente sveglia.")
    await call.doing("agenda", "Metto la sveglia", .3)
    _, error = await call.phone("alarm_add", hour=hour, minute=minute, weekdays=weekdays, label="Sveglia")
    if error:
        return await refused(call, error, "le sveglie")
    await call.say(f"Fatto, ti sveglio {at(hour, minute)}{often}.")


@when("svegli")
async def alarms(call, text):
    if any(word in text for word in ("portami", "apri le", "vai alle")):
        return await open_section(call, text)
    await call.doing("agenda", "Leggo le sveglie", .4)
    found, error = await call.phone("alarms_list")
    if error:
        return await refused(call, error, "le sveglie")
    every = found.get("alarms") or []
    if not every:
        return await call.say("Non hai nessuna sveglia.")
    wanted = spoken_time(text, None)
    alarm = next((a for a in every if (a["hour"], a["minute"]) == wanted), every[0])
    when_ = clock(alarm["hour"], alarm["minute"])
    if "cancella" in text or "togli" in text or "elimina" in text:
        if await call.ask(f"Cancello la sveglia delle {when_}?", f"{when_} {alarm['label']}", risk="high"):
            _, error = await call.phone("alarm_delete", id=alarm["id"])
            await (refused(call, error, "le sveglie") if error else call.say("Fatto, l'ho cancellata."))
        else:
            await call.say("Va bene, la lascio.")
    elif "spegni" in text or "disattiva" in text or "accendi" in text or "attiva" in text:
        on = "spegni" not in text and "disattiva" not in text
        if await call.ask(f"{'Riaccendo' if on else 'Spengo'} la sveglia delle {when_}?", f"{when_} {alarm['label']}"):
            _, error = await call.phone("alarm_set_enabled", id=alarm["id"], enabled=on)
            await (refused(call, error, "le sveglie") if error else call.say("Fatto."))
        else:
            await call.say("Va bene, resta com'è.")
    else:
        on = [clock(a["hour"], a["minute"]) for a in every if a["enabled"]]
        await call.say("Hai la sveglia alle " + " e alle ".join(on) + "." if on else "Le tue sveglie sono tutte spente.")


ADD = r"^.*?\b(?:aggiungi|metti|segna|fissa|crea|inserisci|appuntamento|ricordami)\b"


@when("aggiungi", "fissa", "segna", "metti+agenda", "crea+appuntamento", "inserisci")
async def add_event(call, text):
    (hour, minute), (day, spoken) = spoken_time(text, (15, 0)), spoken_day(text)
    title = re.sub(TIME + "|" + DAY + r"|\b(?:in|nell'|all')\s?agenda\b", " ", text)
    title = re.sub(ADD, "", title)
    title = re.sub(r"^\W*(?:un|una|uno|il|la)?\s*(?:appuntamento\b)?\s*(?:dal|dalla|dall'|per|di|il|la)?\s+", "", " " + title)
    title = re.sub(r"\s+", " ", title).strip(" ,.") or "appuntamento"
    title = ("Appuntamento " + title if title.startswith("con ") else title[0].upper() + title[1:])
    start = datetime.datetime.combine(day, datetime.time(hour, minute))
    end = start + datetime.timedelta(hours=1)
    if not await call.ask(f"Metto in agenda {title}, {spoken} {at(hour, minute)}?", f"{title}\nDa {start:%d/%m/%Y %H:%M} a {end:%d/%m/%Y %H:%M}"):
        return await call.say("Va bene, non lo aggiungo.")
    await call.doing("agenda", "Scrivo in agenda", .3)
    _, error = await call.phone("agenda_add", title=title, start=f"{start:%Y-%m-%dT%H:%M}", end=f"{end:%Y-%m-%dT%H:%M}", priority="important" in text,
                                notes=None, reminderMinutes=30)
    if error:
        return await refused(call, error, "l'agenda")
    await call.say(f"Fatto, {title} è in agenda {spoken} {at(hour, minute)}.")


@when("sposta")
async def move_event(call, text):
    event, time = await event_named(call, text), spoken_time(text, None)
    if not event:
        return
    if not time:
        return await call.say("A che ora lo sposto?")
    start = datetime.datetime.fromisoformat(event["start"])
    moved = start.replace(hour=time[0], minute=time[1])
    end = moved + (datetime.datetime.fromisoformat(event["end"]) - start)
    if await call.ask(f"Sposto {event['title']} {at(*time)}?", f"{event['title']}\nInizio: {moved:%d/%m/%Y %H:%M}"):
        _, error = await call.phone("agenda_update", id=event["id"], start=f"{moved:%Y-%m-%dT%H:%M}", end=f"{end:%Y-%m-%dT%H:%M}")
        await (refused(call, error, "l'agenda") if error else call.say("Fatto, l'ho spostato."))
    else:
        await call.say("Va bene, resta dov'è.")


@when("cancella", "elimina")
async def delete_event(call, text):
    event = await event_named(call, text)
    if not event:
        return
    if await call.ask(f"Cancello dall'agenda {event['title']}?", f"{event['title']}\n{event['start'].replace('T', ' ')}", risk="high"):
        _, error = await call.phone("agenda_delete", id=event["id"])
        await (refused(call, error, "l'agenda") if error else call.say("Fatto, l'ho cancellato."))
    else:
        await call.say("Va bene, lo lascio.")


# --- The app ----------------------------------------------------------------------------------------------------------

SECTIONS = [("svegli", "alarms", "le sveglie"), ("agenda", "agenda", "l'agenda"), ("calendario", "agenda", "l'agenda"), ("music", "music", "la musica"),
            ("foto", "photos", "le foto"), ("chat", "claude", "le chat"), ("claude", "claude", "le chat"), ("pc", "pc", "il PC"), ("computer", "pc", "il PC")]


@when("apri", "portami", "vai a", "vai alla", "vai alle", "vai nel")
async def open_section(call, text):
    section = next(((id, name) for word, id, name in SECTIONS if word in text), None)
    if not section:
        return await call.say("Posso aprirti le chat, il PC, l'agenda, le sveglie, la musica o le foto.")
    _, error = await call.phone("app_open", section=section[0])
    await (refused(call, error, "l'app") if error else call.say(f"Ecco {section[1]}."))


@when("impegni", "agenda", "cosa ho", "appuntament", "giornata")
async def today(call, text):
    day = now().date() + datetime.timedelta(days="domani" in text)
    await call.doing("agenda", "Leggo l'agenda", .4)
    events, error = await events_on(call, day, day)
    if error:
        return await refused(call, error, "l'agenda")
    await call.say(*day_in_words(events, "Domani" if "domani" in text else "Oggi"))


def day_in_words(events, day):
    left = [e for e in events if not e.get("done")]
    if not left:
        return [f"{day} non hai impegni."]
    count = "un impegno" if len(left) == 1 else f"{len(left)} impegni"
    important = next((e for e in left if e.get("priority")), left[0])
    others = [e for e in left if e is not important][:2]
    said = [f"{day} hai {count}.", f"{'Il più importante è' if important.get('priority') else 'Il primo è'} {event_in_words(important)}."]
    return said + ([f"Poi {' e '.join(map(event_in_words, others))}."] if others else [])


def event_in_words(event):
    time = datetime.datetime.fromisoformat(event["start"])
    return f"{event['title']} {at(time.hour, time.minute)}"


@when("briefing", "buongiorno")
async def briefing(call, text):
    events, day = call.context.get("agenda"), now().date()
    if not events:
        await call.doing("agenda", "Leggo l'agenda", .4)
        events, _ = await events_on(call, day, day)
    await call.say("Buongiorno!", *day_in_words(sorted(events, key=lambda e: e["start"]), "Oggi"))
    await call.doing("chats", "Leggo le tue chat")
    await call.say(*chat_news()[:3], "Vuoi cominciare da qualcosa?")


# --- Talking ----------------------------------------------------------------------------------------------------------

@when("racconta", "storia", "spiega", "a lungo")
async def story(call, text):
    """Long enough to interrupt it."""
    await call.say(
        "Certo.", "Un rendering comincia da un raggio di luce.", "Il computer lo fa partire dalla macchina fotografica, non dal sole.",
        "Il raggio attraversa la stanza finché incontra qualcosa.", "Se incontra il vetro, una parte passa e una parte rimbalza.",
        "Se incontra il legno, si sparge in tutte le direzioni.", "A ogni rimbalzo perde un po' di forza e prende un po' di colore.",
        "Per un solo punto dell'immagine servono centinaia di raggi.", "Quando sono pochi, la figura è piena di granelli.",
        "Per questo all'inizio la villa sembra coperta di sabbia.", "Poi i raggi aumentano e la sabbia sparisce.",
        "A duemila campioni non si vede quasi più.", "Le vetrate sono la parte più lenta, perché la luce ci entra e ne esce molte volte.",
        "Ecco perché mancano ancora quattordici minuti.")


@when("riattacca", "chiudi la chiamata", "a dopo", "arrivederci")
async def goodbye(call, text):
    await call.say("Va bene, a dopo.")
    call.farewell = "Chiamata finita."


@when("grazie", "perfetto")
async def thanks(call, text):
    await call.say("Quando vuoi.")


@when("mi senti", "ciao", "pronto")
async def greeting(call, text):
    await call.say("Ti sento bene, dimmi pure.")


async def guide(call, text):
    """Claude looks at the iPhone and says where to touch."""
    if call.context.get("view") not in ("phone", "camera"):
        return await call.say("Ci penso io.", "Fammi vedere lo schermo e ti dico dove toccare.")
    await call.doing("phone", "Guardo il tuo iPhone")
    await call.say("Vedo.", "Tocca «Raccolte» in basso, poi scorri fino a «Anni» e scegli il 2025.")
