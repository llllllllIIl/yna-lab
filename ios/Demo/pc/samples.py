"""The made-up conversations of the PC. Times are minutes before 9:41."""

RENDERING, BACKUP, TEXTS, HOLIDAYS = 0, 1, 2, 3
DAY = 1440

# id: file, width, height, caption
IMAGES = {
    "11": ("prova", 800, 500, "Prova dal giardino"),
    "12": ("ora-blu", 1600, 1000, "Ora blu"),
    "13": ("notte", 1600, 1000, "Notte"),
    "14": ("alba", 1600, 1000, "Alba"),
    "31": ("scena-1", 800, 600, "Scena 7, il lago"),
    "32": ("scena-2", 800, 600, "Scena 24, la cresta"),
}

WHICH_VERSION = {"id": "q1", "items": [{"header": "Versione", "text": "Quale porto in 4K?", "multi": False, "options": [
    {"label": "Ora blu", "detail": "Le vetrate risaltano di più"},
    {"label": "Notte", "detail": "Luci interne e piscina"},
    {"label": "Alba", "detail": "Luce calda sul legno"}]}]}
WHICH_TONE = {"id": "q2", "items": [{"header": "Tono", "text": "Tono ironico o più diretto?", "multi": False, "options": [
    {"label": "Ironico", "detail": "Battute leggere, frasi brevi"},
    {"label": "Più diretto", "detail": "Vantaggi e prezzi in primo piano"}]}]}


def user(at, text):
    return {"role": "user", "at": at, "text": text}


def claude(at, text, seconds=None, tools=None, images=()):
    return {"role": "claude", "at": at, "text": text, "work": {"seconds": seconds, "tools": tools} if seconds else None, "images": images}


THREE_VERSIONS = claude(2, "Ecco le tre versioni, stessa inquadratura e stessi materiali.", 840, 37, ("12", "13", "14"))


FASTER_GALLERY = """La galleria adesso si apre in **un secondo**, anche con poca rete.

## Cosa la rallentava
- Le foto pesavano *6 MB* l'una
- Venivano caricate tutte insieme
  - anche quelle in fondo alla pagina

| Pagina | Prima | Adesso |
|---|---:|---:|
| Galleria | 14,2 s | 1,1 s |
| Casa sul lago | 9,8 s | 0,9 s |

## Come aggiungere una foto
1. Mettila nella cartella `foto/nuove`
2. Avvia questo comando:

```
npm run foto -- --larghezza 1600
```

> Le foto originali restano dove sono.

Le misure sono spiegate nella [guida](https://esempio.it/guida/foto)."""


def scenes():
    """A long conversation, to scroll back through more than one page."""
    places = ["il molo", "la cucina", "la strada di notte", "il mercato", "la stazione", "il tetto", "il lago", "la cresta innevata"]
    moments = ["all'alba", "a mezzogiorno", "al tramonto"]
    notes = ["la musica entra a metà", "ho tolto due inquadrature mosse", "il taglio cade sul passo", "ho abbassato il rumore di fondo", "manca solo il titolo"]
    talk = []
    for i in range(1, 25):
        at = DAY + 70 + (25 - i) * 9
        talk.append(user(at, f"Passiamo alla scena {i}: {places[(i - 1) % 8]}, {moments[i % 3]}."))
        talk.append(claude(at - 5, f"Scena {i} montata: {14 + i * 7 % 23} secondi, {notes[i % 5]}.", 240 + i * 5, 9 + i % 7))
    return talk


# number, title, project, state, activity, minutes since the state began, minutes since the last change, unread, question, messages
CHATS = [
    (RENDERING, "Rendering", "rendering", "asks", None, 2, 2, True, WHICH_VERSION, [
        user(96, "Prepara la villa al tramonto, vista dal giardino"),
        claude(78, "Ecco una prima prova. Il cemento è ancora troppo lucido: lo sistemo prima delle versioni finali.", 1080, 41, ("11",)),
        user(70, "Meglio. Allarga un po' la piscina e togli i riflessi dal cemento"),
        claude(52, "Fatto. La piscina arriva fino alla terrazza e il cemento adesso è opaco.", 960, 28),
        user(16, "Fammi tre versioni della villa con luci diverse"),
        THREE_VERSIONS]),
    (TEXTS, "Testi per il sito", "testi", "asks", None, 18, 18, True, WHICH_TONE, [
        user(31, "Mi servono i testi per la pagina dello studio: tre titoli e una descrizione breve"),
        claude(29, "Va bene. A chi si rivolge la pagina?"),
        user(24, "A coppie che stanno ristrutturando casa"),
        claude(18, "Ho preparato due strade per la pagina. Dimmi quale preferisci e scrivo i testi definitivi.", 320, 12)]),
    (BACKUP, "Backup delle foto", "backup", "working", "Copia le foto di agosto", 4, 0, False, None, [
        user(64, "Copia le foto del telefono sul disco esterno e controlla che ci siano tutte"),
        claude(47, "Le prime 5.210 foto sono al sicuro. Ho confrontato ogni copia con l'originale.", 1010, 52),
        user(41, "Riesci a mettere da parte i doppioni?"),
        claude(33, "Ne ho trovati 312, quasi tutti scatti ravvicinati. Sono in una cartella a parte: non ho cancellato niente.", 455, 19),
        user(4, "Perfetto. Vai avanti con le foto di agosto e con i video")]),
    (HOLIDAYS, "Montaggio vacanze", "montaggio", "done", None, 1500, 1500, False, None, [
        *scenes(),
        user(DAY + 64, "Scegli due fotogrammi per la copertina"),
        claude(DAY + 60, "Ecco i due fotogrammi. Quando vuoi riprendiamo dal finale.", 210, 8, ("31", "32"))]),
    (4, "Ricette della settimana", "casa", "closed", None, 2 * DAY, 2 * DAY - 100, False, None, [
        user(2 * DAY - 90, "Cinque cene veloci, senza forno"),
        claude(2 * DAY - 100, "Lunedì pasta e ceci, martedì frittata alle zucchine, mercoledì insalata di farro, giovedì salmone in padella, venerdì piadine.")]),
    (5, "Documenti di casa", "documenti", "closed", None, 3 * DAY, 3 * DAY, False, None, [
        user(3 * DAY + 50, "Dai un nome chiaro ai documenti scansionati e mettili in ordine"),
        claude(3 * DAY, "Mi sono fermato: tre file chiedono una password. Gli altri 214 hanno un nome e una cartella.", 2900, 23)]),
    (6, "Viaggio in Sicilia", "viaggi", "closed", None, 6 * DAY, 6 * DAY, False, None, [
        user(6 * DAY + 30, "Sette giorni in Sicilia a maggio, senza correre"),
        claude(6 * DAY, "Due basi bastano: quattro notti a Ortigia e tre a Cefalù. In mezzo Noto, la riserva di Vendicari e l'Etna.", 260, 14)]),
    (7, "Sito dello studio", "sito-studio", "closed", None, 11 * DAY, 11 * DAY, False, None, [
        user(11 * DAY + 45, "La galleria del sito è lenta sul telefono"),
        claude(11 * DAY, FASTER_GALLERY, 1500, 61)]),
    (8, "Bolletta della luce", "casa", "closed", None, 17 * DAY, 17 * DAY, False, None, [
        user(17 * DAY + 9, "Perché questa bolletta è più alta del solito?"),
        claude(17 * DAY, "Copre tre mesi invece di due. Il consumo al giorno è sceso del 4 per cento.", 75, 3)]),
    (9, "Appunti di storia", "scuola", "closed", None, 34 * DAY, 34 * DAY, False, None, [
        user(34 * DAY + 20, "Riassumi gli appunti sul Rinascimento in una pagina"),
        claude(34 * DAY, "Ecco la pagina: le città, i mecenati, la prospettiva. In fondo ho messo sei domande per ripassare.", 140, 5)]),
]

# kind, chat, text, minutes ago, images, read
NOTICES = [
    ("images", RENDERING, "Ha 3 immagini da mostrarti", 2, ("12", "13", "14"), False),
    ("question", TEXTS, "Tono ironico o più diretto?", 18, (), False),
    ("approval", BACKUP, "Chiede di creare una cartella sul disco esterno", 58, (), True),
    ("images", HOLIDAYS, "Ha 2 immagini da mostrarti", DAY + 60, ("31", "32"), True),
    ("failed", 5, "Si è fermata: tre file chiedono una password", 3 * DAY, (), True),
    ("done", 6, "Ha finito", 6 * DAY, (), True),
]

# words of the reply, what Claude answers
ANSWERS = [
    ("ora blu", "Ho messo in coda l'ora blu in 4K. Sarà pronta tra circa 20 minuti."),
    ("notte", "Ho messo in coda la notte in 4K. Sarà pronta tra circa 20 minuti."),
    ("alba", "Ho messo in coda l'alba in 4K. Sarà pronta tra circa 20 minuti."),
    ("ironic", "Vada per l'ironia. Il primo titolo è: «La casa dei tuoi sogni, senza l'incubo del cantiere»."),
    ("dirett", "Tono diretto. Il primo titolo è: «Ristrutturi casa? Prima guardala finita»."),
    ("", "Ricevuto, ho aggiornato il lavoro come hai chiesto."),
]
