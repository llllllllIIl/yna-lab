"""Just enough HTTP and WebSocket for the demo PC (demo_pc.py). Python standard library only."""
import asyncio
import base64
import hashlib
import json
import mimetypes
import struct
import urllib.parse

REASONS = {200: "OK", 202: "Accepted", 204: "No Content", 400: "Bad Request", 401: "Unauthorized", 404: "Not Found", 503: "Unavailable"}


class Request:
    def __init__(self, method, target, headers, body):
        url = urllib.parse.urlsplit(target)
        self.method, self.path, self.headers, self.body = method, urllib.parse.unquote(url.path), headers, body
        self.query = {k: v[-1] for k, v in urllib.parse.parse_qs(url.query).items()}

    @property
    def json(self):
        return json.loads(self.body or b"{}")

    @property
    def token(self):
        return self.headers.get("authorization", "").removeprefix("Bearer ") or self.query.get("token", "")


class Response:
    def __init__(self, body=b"", status=200, kind="application/json", headers=None):
        self.body = json.dumps(body, ensure_ascii=False).encode() if isinstance(body, (dict, list)) else body
        self.status, self.kind, self.headers = status, kind, headers or {}


def file(path, **headers):
    with open(path, "rb") as f:
        return Response(f.read(), kind=mimetypes.guess_type(path)[0] or "application/octet-stream", headers=headers)


class Socket:
    """One WebSocket connection. send(dict | str | bytes); receive() gives dict or bytes, None when the phone hangs up."""

    def __init__(self, reader, writer, request):
        self.reader, self.writer, self.request, self.lock = reader, writer, request, asyncio.Lock()

    async def _frame(self, opcode, data):
        n = len(data)
        size = bytes([n]) if n < 126 else b"\x7e" + struct.pack(">H", n) if n < 65536 else b"\x7f" + struct.pack(">Q", n)
        async with self.lock:
            self.writer.write(bytes([0x80 | opcode]) + size + data)
            await self.writer.drain()

    async def send(self, message):
        if isinstance(message, bytes):
            return await self._frame(2, message)
        await self._frame(1, (message if isinstance(message, str) else json.dumps(message, ensure_ascii=False)).encode())

    async def receive(self):
        parts, kind = [], 1
        while True:
            try:
                a, b = await self.reader.readexactly(2)
                n = b & 127
                if n > 125:
                    n = int.from_bytes(await self.reader.readexactly(2 if n == 126 else 8), "big")
                mask = await self.reader.readexactly(4) if b & 128 else bytes(4)
                data = bytes(c ^ mask[i & 3] for i, c in enumerate(await self.reader.readexactly(n)))
            except (asyncio.IncompleteReadError, ConnectionError):
                return None
            opcode = a & 15
            if opcode == 8:
                await self._frame(8, data[:2])
                return None
            if opcode == 9:
                await self._frame(10, data)
            if opcode > 7:
                continue
            kind = opcode or kind
            parts.append(data)
            if a & 128:
                whole = b"".join(parts)
                return whole if kind == 2 else json.loads(whole)

    async def close(self):
        await self._frame(8, struct.pack(">H", 1000))


class App:
    def __init__(self):
        self.routes, self.sockets = [], {}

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

    async def _answer(self, request):
        parts = request.path.strip("/").split("/")
        for method, pattern, handler in self.routes:
            if method == request.method and len(pattern) == len(parts) and all(p == q or p[:1] == "{" for p, q in zip(pattern, parts)):
                result = handler(request, *[q for p, q in zip(pattern, parts) if p[:1] == "{"])
                result = await result if asyncio.iscoroutine(result) else result
                return result if isinstance(result, Response) else Response(status=204) if result is None else Response(result)
        return Response({"error": "not found"}, 404)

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
                body = await reader.readexactly(int(headers.get("content-length") or 0))
                request = Request(line[0], line[1], headers, body)
                if headers.get("upgrade", "").lower() == "websocket" and request.path in self.sockets:
                    key = hashlib.sha1((headers["sec-websocket-key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()
                    writer.write(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + base64.b64encode(key) + b"\r\n\r\n")
                    return await self.sockets[request.path](Socket(reader, writer, request))
                r = await self._answer(request)
                extra = "".join(f"{k}: {v}\r\n" for k, v in r.headers.items())
                length = "" if hasattr(r.body, "__aiter__") else f"Content-Length: {len(r.body)}\r\n"
                writer.write(f"HTTP/1.1 {r.status} {REASONS.get(r.status, 'Status')}\r\nContent-Type: {r.kind}\r\n{length}{extra}\r\n".encode())
                if not length:
                    async for chunk in r.body:
                        writer.write(chunk)
                        await writer.drain()
                    return
                writer.write(r.body)
                await writer.drain()
        except (ConnectionError, asyncio.IncompleteReadError):
            pass
        finally:
            writer.close()

    async def serve(self, port):
        server = await asyncio.start_server(self._connection, None, port, limit=1 << 22)
        print(f"demo PC on http://127.0.0.1:{port}", flush=True)
        async with server:
            await server.serve_forever()
