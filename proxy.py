"""Internet-only HTTP(S) proxy for the Pi sandbox, listening on a Unix socket.

Every name is resolved here, every resulting address must be a public IPv4
address, and the connection is made to the address that was checked (so DNS
cannot change between the check and the connection).

Every request is logged by host and port, whether it was allowed or not. Paths
are left out: HTTPS hides them, and in plain HTTP they can contain secrets.
"""
import asyncio
import ipaddress
import os
import socket
import sys
from urllib.parse import urlsplit

SOCKET = "/run/proxy/proxy.sock"
# This PC's own addresses, in case any of them are public.
DENY = {ipaddress.ip_address(a) for a in os.environ.get("DENY_IPS", "").split()}


async def resolve(host, port):
    infos = await asyncio.get_running_loop().getaddrinfo(
        host, port, family=socket.AF_INET, type=socket.SOCK_STREAM)
    addrs = [info[4][0] for info in infos]
    for addr in addrs:
        ip = ipaddress.ip_address(addr)
        if not ip.is_global or ip.is_multicast or ip.is_reserved or ip in DENY:
            raise PermissionError(f"{host} resolves to blocked address {addr}")
    return addrs[0]


async def pipe(reader, writer):
    try:
        while data := await reader.read(65536):
            writer.write(data)
            await writer.drain()
        if writer.can_write_eof():
            writer.write_eof()
    except OSError:
        writer.close()


async def handle(reader, writer):
    upstream = None
    site = "(invalid request)"
    try:
        head = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), 30)
        request, *headers = head[:-4].decode("latin-1").split("\r\n")
        method, target, version = request.split(" ")
        if method == "CONNECT":
            url = urlsplit("//" + target)
            port = url.port or 443
        else:
            url = urlsplit(target)
            if url.scheme != "http":
                raise ValueError("expected an absolute http:// URL")
            port = url.port or 80
        if not url.hostname:
            raise ValueError("missing host")
        site = f"{method} {url.hostname}:{port}"

        addr = await resolve(url.hostname, port)
        up_reader, upstream = await asyncio.wait_for(
            asyncio.open_connection(addr, port), 20)
        print(f"allowed {site!r} -> {addr}", file=sys.stderr, flush=True)
        if method == "CONNECT":
            writer.write(b"HTTP/1.1 200 Connection established\r\n\r\n")
        else:
            path = (url.path or "/") + (f"?{url.query}" if url.query else "")
            drop = ("connection:", "proxy-", "keep-alive:")
            kept = [h for h in headers if not h.lower().startswith(drop)]
            lines = [f"{method} {path} {version}", *kept, "Connection: close"]
            upstream.write(("\r\n".join(lines) + "\r\n\r\n").encode("latin-1"))
        await asyncio.gather(pipe(reader, upstream), pipe(up_reader, writer))
    except Exception as e:
        status = "403 Forbidden" if isinstance(e, PermissionError) else "502 Bad Gateway"
        print(f"{status} {site!r}: {e!r}", file=sys.stderr, flush=True)
        if upstream is None and not writer.is_closing():
            body = f"sandbox proxy: {e}\n".encode()
            writer.write(f"HTTP/1.1 {status}\r\nContent-Length: {len(body)}\r\n"
                         "Connection: close\r\n\r\n".encode() + body)
    finally:
        for w in (writer, upstream):
            if w is not None:
                w.close()


async def main():
    if os.path.exists(SOCKET):
        os.unlink(SOCKET)
    server = await asyncio.start_unix_server(handle, SOCKET)
    async with server:
        await server.serve_forever()


asyncio.run(main())
