"""Just enough HTTP and WebSocket for the demo PC (demo_pc.py). Python standard library only."""
import asyncio
import base64
import hashlib
import json
import mimetypes
import struct
import traceback
import urllib.parse

REASONS = {200: "OK", 202: "Accepted", 204: "No Content", 304: "Not Modified", 400: "Bad Request", 401: "Unauthorized",
           403: "Forbidden", 404: "Not Found", 409: "Conflict", 413: "Content Too Large", 415: "Unsupported Media Type",
           429: "Too Many Requests", 500: "Internal Server Error", 503: "Service Unavailable"}
MOST = 32 << 20  # bytes in one request or in one WebSocket message


class Request:
    def __init__(self, method, target, headers, body):
        url = urllib.parse.urlsplit(target)
        self.method, self.path, self.headers, self.body = method, urllib.parse.unquote(url.path), headers, body
        self.query = {k: v[-1] for k, v in urllib.parse.parse_qs(url.query, keep_blank_values=True).items()}

    @property
    def json(self):
        """The body as an object; anything else is answered with 400."""
        try:
            value = json.loads(self.body or b"{}")
        except ValueError:
            raise Refused(400, "richiesta non valida")
        if not isinstance(value, dict):
            raise Refused(400, "richiesta non valida")
        return value

    def number(self, name, default, least, most):
        try:
            return min(most, max(least, int(self.query[name])))
        except (KeyError, ValueError):
            return default

    @property
    def token(self):
        return self.headers.get("authorization", "").removeprefix("Bearer ").strip() or self.query.get("token", "")


class Response:
    def __init__(self, body=b"", status=200, kind="application/json", headers=None):
        self.body = json.dumps(body, ensure_ascii=False).encode() if isinstance(body, (dict, list)) else body
        self.status, self.kind, self.headers = status, kind, headers or {}


class Refused(Exception):
    """Raised by a handler: the answer is this status with a sentence for the user."""

    def __init__(self, status, text):
        super().__init__(text)
        self.response = Response({"error": text}, status)


class HangUp(Exception):
    """Raised by a guard: the connection closes without an answer, like a PC that is asleep."""


def file(path, **headers):
    with open(path, "rb") as f:
        return Response(f.read(), kind=mimetypes.guess_type(path)[0] or "application/octet-stream", headers=headers)


class Socket:
    """One WebSocket connection. send(dict | str | bytes); receive() gives dict or bytes, None when the phone hangs up."""

    def __init__(self, reader, writer, request):
        self.reader, self.writer, self.request, self.lock = reader, writer, request, asyncio.Lock()
        self.closed = False

    async def _frame(self, opcode, data):
        n = len(data)
        size = bytes([n]) if n < 126 else b"\x7e" + struct.pack(">H", n) if n < 65536 else b"\x7f" + struct.pack(">Q", n)
        async with self.lock:
            if self.closed:
                raise ConnectionResetError("closed")
            self.closed = opcode == 8
            self.writer.write(bytes([0x80 | opcode]) + size + data)
            await self.writer.drain()

    async def send(self, message):
        if isinstance(message, bytes):
            return await self._frame(2, message)
        await self._frame(1, (message if isinstance(message, str) else json.dumps(message, ensure_ascii=False)).encode())

    async def _read_frame(self):
        a, b = await self.reader.readexactly(2)
        n = b & 127
        if n > 125:
            n = int.from_bytes(await self.reader.readexactly(2 if n == 126 else 8), "big")
        if n > MOST:
            raise ConnectionResetError("message too large")
        mask = await self.reader.readexactly(4) if b & 128 else None
        data = await self.reader.readexactly(n)
        if mask and n:
            whole = (mask * (n // 4 + 1))[:n]
            data = (int.from_bytes(data, "big") ^ int.from_bytes(whole, "big")).to_bytes(n, "big")
        return a & 128, a & 15, data

    async def receive(self):
        parts, kind = [], 1
        try:
            while True:
                last, opcode, data = await self._read_frame()
                if opcode == 8:
                    await self._frame(8, data[:2])
                    return None
                if opcode == 9:
                    await self._frame(10, data)
                if opcode > 7:
                    continue
                kind = opcode or kind
                parts.append(data)
                if not last:
                    continue
                whole, parts = b"".join(parts), []
                if kind == 2:
                    return whole
                try:
                    message = json.loads(whole)
                except ValueError:
                    continue
                if isinstance(message, dict):
                    return message
        except (asyncio.IncompleteReadError, ConnectionError):
            return None

    async def __aiter__(self):
        while (message := await self.receive()) is not None:
            yield message

    async def close(self, code=1000):
        try:
            await self._frame(8, struct.pack(">H", code))
        except ConnectionError:
            pass


class App:
    def __init__(self):
        self.routes, self.sockets, self.guards, self.connected = [], {}, [], set()

    def route(self, method, path):
        """path may hold {names}; the handler gets the request and the matched parts."""
        def add(handler):
            self.routes.append((method, path.strip("/").split("/"), handler))
            return handler
        return add

    def socket(self, path):
        def add(handler):
            self.sockets[path] = handler
            return handler
        return add

    def guard(self, check):
        """check(request) runs before every request, WebSockets included; a Response it returns is the answer."""
        self.guards.append(check)
        return check

    async def hang_up(self):
        """Closes every open WebSocket."""
        for s in list(self.connected):
            await s.close()
            s.writer.close()

    async def _answer(self, request):
        try:
            for check in self.guards:
                refusal = await check(request)
                if refusal:
                    return refusal
            if request.path in self.sockets:
                return None if "sec-websocket-key" in request.headers else Response({"error": "serve un WebSocket"}, 400)
            parts = request.path.strip("/").split("/")
            for method, pattern, handler in self.routes:
                if method == request.method and len(pattern) == len(parts) and all(p == q or p[:1] == "{" for p, q in zip(pattern, parts)):
                    result = handler(request, *[q for p, q in zip(pattern, parts) if p[:1] == "{"])
                    result = await result if asyncio.iscoroutine(result) else result
                    return result if isinstance(result, Response) else Response(status=204) if result is None else Response(result)
            return Response({"error": "non trovato"}, 404)
        except Refused as refused:
            return refused.response
        except HangUp:
            raise
        except Exception:
            traceback.print_exc()
            return Response({"error": "errore del PC di prova"}, 500)

    async def _socket(self, reader, writer, request):
        key = hashlib.sha1((request.headers["sec-websocket-key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()
        writer.write(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + base64.b64encode(key) + b"\r\n\r\n")
        s = Socket(reader, writer, request)
        self.connected.add(s)
        try:
            await self.sockets[request.path](s)
            await s.close()
        finally:
            self.connected.discard(s)

    async def _connection(self, reader, writer):
        try:
            while True:
                line = (await reader.readline()).decode("latin-1").split()
                if len(line) < 3:
                    return
                headers = {}
                while (h := (await reader.readline()).decode("latin-1").strip()):
                    k, _, v = h.partition(":")
                    headers[k.lower()] = v.strip()
                size = int(headers.get("content-length") or 0)
                if size > MOST:
                    return
                if headers.get("expect", "").lower() == "100-continue":
                    writer.write(b"HTTP/1.1 100 Continue\r\n\r\n")
                request = Request(line[0], line[1], headers, await reader.readexactly(size))
                r = await self._answer(request)
                if r is None:
                    return await self._socket(reader, writer, request)
                last = headers.get("connection", "").lower() == "close"
                extra = "".join(f"{k}: {v}\r\n" for k, v in r.headers.items()) + ("Connection: close\r\n" if last else "")
                endless = hasattr(r.body, "__aiter__")
                length = "Connection: close\r\n" if endless else "" if r.status in (204, 304) else f"Content-Length: {len(r.body)}\r\n"
                kind = "" if r.status in (204, 304) else f"Content-Type: {r.kind}\r\n"
                writer.write(f"HTTP/1.1 {r.status} {REASONS.get(r.status, 'Status')}\r\n{kind}{length}{extra}\r\n".encode())
                if endless:
                    try:
                        async for chunk in r.body:
                            writer.write(chunk)
                            await writer.drain()
                    finally:
                        await r.body.aclose()
                    return
                if r.status not in (204, 304):
                    writer.write(r.body)
                await writer.drain()
                if last:
                    return
        except (ConnectionError, HangUp, asyncio.IncompleteReadError, ValueError):
            pass
        except Exception:
            traceback.print_exc()
        finally:
            writer.close()

    async def serve(self, port, ready=None):
        """Only for this computer. Port 0 takes a free one; ready(port) is called when the server listens."""
        server = await asyncio.start_server(self._connection, "127.0.0.1", port, limit=1 << 22)
        port = server.sockets[0].getsockname()[1]
        print(f"demo PC on http://127.0.0.1:{port}", flush=True)
        if ready:
            ready(port)
        async with server:
            await server.serve_forever()
