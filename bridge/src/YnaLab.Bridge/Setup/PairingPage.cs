using System.Net;

namespace YnaLab.Bridge.Setup;

/// <summary>What the page shows while a phone is awaited. Address and QrSvg are null when the PC has no network.</summary>
public sealed record PairingView(string PcName, string Code, TimeSpan Left, string Stamp, string? Address, string? QrSvg);

/// <summary>
/// The page at http://localhost:8765/pairing: a line of light that draws the PC around the QR code and reaches
/// the phone when it is paired. Everything is inside the page; the nonce is the one of its Content-Security-Policy.
/// </summary>
public static class PairingPage
{
    // One line in a space of 1280 x 800: along the floor, up and around the monitor, down again, around the phone.
    private const string Monitor =
        "M-3000 560H738A14 14 0 0 0 752 546V490A14 14 0 0 0 738 476H578A18 18 0 0 1 560 458V130A18 18 0 0 1 578 112H1014"
        + "A18 18 0 0 1 1032 130V458A18 18 0 0 1 1014 476H854A14 14 0 0 0 840 490V546A14 14 0 0 0 854 560H1090";
    private const string Phone =
        "M1090 560A14 14 0 0 0 1104 546V334A26 26 0 0 1 1130 308H1194A26 26 0 0 1 1220 334V546A14 14 0 0 0 1234 560H2600";

    private static readonly string Css = Resource("pairing.css");
    private static readonly string Js = Resource("pairing.js");

    public static string Waiting(PairingView view, string nonce)
    {
        var time = $"{(int)view.Left.TotalMinutes}:{view.Left.Seconds:00}";
        var body = view.QrSvg is null || view.Address is null
            ? $"""
                <section class="how">
                  <h1>Questo PC non è collegato a nessuna rete</h1>
                  <p class="lead">Collegalo al Wi-Fi, al cavo o all’hotspot dell’iPhone. Il codice da inquadrare compare qui da solo.</p>
                </section>
                """
            : $"""
                <section class="how">
                  <h1>Collega l’iPhone a questo PC</h1>
                  <ol>
                    <li>Apri <strong>YNA Lab</strong> sull’iPhone.</li>
                    <li>Tocca <strong>Inquadra il codice</strong> e punta la fotocamera su questo schermo.</li>
                    <li>Conferma, e hai finito.</li>
                  </ol>
                </section>
                <div class="qr">{view.QrSvg}</div>
                <section class="hand">
                  <h2>Oppure scrivi questo codice</h2><h2>e questo indirizzo</h2>
                  <p class="code">{view.Code}</p><p class="address">{Html(view.Address)}</p>
                  <p class="small">Il codice cambia tra <time>{time}</time></p>
                </section>
                <p class="name phone"><b>iPhone</b><span>In attesa</span></p>
                """;
        return Document("Collega l’iPhone", nonce, $"""
            <main data-stamp="{Html(view.Stamp)}" data-seconds="{(int)Math.Ceiling(view.Left.TotalSeconds)}">
            {Light($"""
                {Tube(Monitor, "url(#fade)")}
                <path d="{Phone}" stroke="#3A5890" stroke-width="4"/><path d="{Phone}" stroke="#050B1C" stroke-width="2"/>
                <path class="glimmer" d="{Phone}" stroke="#7FD8FF" stroke-width="2" stroke-linecap="round"/>
                """)}
            <p class="brand">YNA Lab</p>
            {body}
            <p class="name pc"><b>{Html(view.PcName)}</b><span>Questo PC</span></p>
            <p class="notice" role="status" hidden>Il programma YNA Lab su questo PC non risponde. Riprovo…</p>
            </main>
            <script nonce="{nonce}">{Js}</script>
            """);
    }

    public static string Paired(string pcName, string phoneName, string nonce) => Document("iPhone collegato", nonce, $"""
        <main class="done">
        {Light($"""
            {Tube(Monitor, "url(#light)")}
            {Tube(Phone, "url(#light)", "arrive")}
            {Tube("M736 300L782 346L866 250", "url(#light)", "check")}
            """)}
        <p class="brand">YNA Lab</p>
        <section class="how">
          <h1>Collegato</h1>
          <p class="lead">Ora puoi usare questo PC dal telefono. Questa pagina si può chiudere.</p>
          <a class="button" href="/pairing?altro=1">Collega un altro telefono</a>
        </section>
        <p class="name pc"><b>{Html(pcName)}</b><span>Questo PC</span></p>
        <p class="name phone"><b>{Html(phoneName)}</b><span>Collegato</span></p>
        </main>
        """);

    private static string Document(string title, string nonce, string body) => $"""
        <!DOCTYPE html>
        <html lang="it">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width">
        <title>{title} - YNA Lab</title>
        <style nonce="{nonce}">{Css}</style>
        </head>
        <body>
        {body}
        </body>
        </html>
        """;

    private static string Light(string lines) => $"""
        <svg class="light" viewBox="0 0 1280 800" aria-hidden="true">
        <defs>
        <linearGradient id="light" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="1280" y2="0"><stop stop-color="#2F7BFF"/><stop offset="1" stop-color="#22D3FF"/></linearGradient>
        <linearGradient id="fade" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="1280" y2="0"><stop stop-color="#2F7BFF"/><stop offset=".81" stop-color="#22C4FF"/><stop offset=".86" stop-color="#22D3FF" stop-opacity="0"/></linearGradient>
        <linearGradient id="core" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="1280" y2="0"><stop stop-color="#EAF8FF"/><stop offset=".81" stop-color="#EAF8FF"/><stop offset=".86" stop-color="#EAF8FF" stop-opacity="0"/></linearGradient>
        <radialGradient id="screen" gradientUnits="userSpaceOnUse" cx="0" cy="0" r="1" gradientTransform="translate(796 280) scale(330 200)"><stop stop-color="#1450C8" stop-opacity=".6"/><stop offset="1" stop-color="#0A2A6E" stop-opacity="0"/></radialGradient>
        <radialGradient id="floor" gradientUnits="userSpaceOnUse" cx="0" cy="0" r="1" gradientTransform="translate(300 560) scale(760 200)"><stop stop-color="#1450C8" stop-opacity=".42"/><stop offset=".5" stop-color="#0E3A94" stop-opacity=".16"/><stop offset="1" stop-color="#0E3A94" stop-opacity="0"/></radialGradient>
        <filter id="far" filterUnits="userSpaceOnUse" x="-1200" y="-100" width="3700" height="1000"><feGaussianBlur stdDeviation="13"/></filter>
        <filter id="near" filterUnits="userSpaceOnUse" x="-1200" y="-100" width="3700" height="1000"><feGaussianBlur stdDeviation="4"/></filter>
        </defs>
        <rect x="-500" y="560" width="1900" height="240" fill="url(#floor)"/>
        <rect x="560" y="112" width="472" height="364" rx="18" fill="url(#screen)"/>
        {lines}
        </svg>
        """;

    /// <summary>A lit tube: a wide halo, a near one, the coloured light and its white core.</summary>
    private static string Tube(string path, string colour, string? animation = null)
    {
        var core = colour == "url(#fade)" ? "url(#core)" : "#EAF8FF";
        return $"""
            <g{(animation is null ? "" : $" class=\"{animation}\"")}><path d="{path}" stroke="{colour}" stroke-width="13" opacity=".6" filter="url(#far)"/><path d="{path}" stroke="{colour}" stroke-width="7" opacity=".8" filter="url(#near)"/><path d="{path}" stroke="{colour}" stroke-width="4"/><path d="{path}" stroke="{core}" stroke-width="1.8"/></g>
            """;
    }

    private static string Html(string text) => WebUtility.HtmlEncode(text);

    private static string Resource(string name)
    {
        using var stream = typeof(PairingPage).Assembly.GetManifestResourceStream(name)!;
        using var reader = new StreamReader(stream);
        return reader.ReadToEnd();
    }
}
