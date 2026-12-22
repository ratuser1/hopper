"""Loopback-only Android QA responders. Never connect to a requested host."""

import asyncio
import ipaddress
import json
from pathlib import Path


OUTPUT = Path(__file__).resolve().parents[2] / "build" / "qa" / "ports.json"
TARGETS = ("198.51.100.27", "2001:db8::27", "hopper.test")
PORTS = {}


async def marker(reader, writer, protocol):
    if await reader.readline() == b"HOPPER-CHECK\n":
        writer.write(b"OK " + protocol + b"\n")
        await writer.drain()


async def socks(reader, writer, auth):
    read = reader.readexactly
    version, count = await read(2)
    method = 2 if auth else 0
    if version != 5 or method not in await read(count):
        writer.write(b"\x05\xff")
        return
    writer.write(bytes((5, method)))
    if auth:
        version, size = await read(2)
        user = await read(size)
        password = await read((await read(1))[0])
        if (version, user, password) != (1, b"alice", b"example"):
            writer.write(b"\x01\x01")
            return
        writer.write(b"\x01\x00")

    version, command, reserved, kind = await read(4)
    if version != 5 or reserved != 0:
        return
    if kind == 3:
        host = (await read((await read(1))[0])).decode("ascii")
    elif kind in (1, 4):
        host = str(ipaddress.ip_address(await read(4 if kind == 1 else 16)))
    else:
        return
    port = int.from_bytes(await read(2), "big")
    if command == 3:
        # Emulator alias of the host loopback. adb reverse only carries TCP.
        writer.write(bytes((5, 0, 0, 1, 10, 0, 2, 2)) + PORTS[37815].to_bytes(2, "big"))
        await writer.drain()
        await reader.read(1)
    elif command == 1 and host in TARGETS and port == 8080:
        writer.write(b"\x05\x00\x00\x01" + bytes(6))
        await marker(reader, writer, b"SOCKS5")
    else:
        writer.write(b"\x05\x02\x00\x01" + bytes(6))


async def http(reader, writer, auth):
    headers = (await reader.readuntil(b"\r\n\r\n")).split(b"\r\n")
    if auth and b"Proxy-Authorization: Basic YWxpY2U6ZXhhbXBsZQ==" not in headers:
        writer.write(b"HTTP/1.1 407 Unauthorized\r\nContent-Length: 0\r\n\r\n")
        return
    method, target, _ = headers[0].split()
    if method == b"OPTIONS":
        writer.write(b"HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n")
        return
    if method != b"CONNECT":
        return
    host, port = target.decode("ascii").rsplit(":", 1)
    chained = auth and host == "127.0.0.1" and port == "37813"
    if not chained and (host.strip("[]") not in TARGETS or port != "8080"):
        writer.write(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n")
        return
    writer.write(b"HTTP/1.1 200 Connection established\r\n\r\n")
    if chained:
        # Simulate a second server on this stream, without opening another socket.
        await socks(reader, writer, True)
    else:
        await marker(reader, writer, b"HTTP")


async def handle(reader, writer):
    port = writer.get_extra_info("sockname")[1]
    service = next(key for key, value in PORTS.items() if value == port and key != 37815)
    respond = socks if service in (37810, 37813) else http
    try:
        await asyncio.wait_for(respond(reader, writer, service in (37812, 37813)), 25)
    except (EOFError, ValueError, ConnectionError, asyncio.TimeoutError, asyncio.LimitOverrunError):
        pass
    finally:
        writer.close()


class DatagramEcho(asyncio.DatagramProtocol):
    def connection_made(self, transport):
        self.transport = transport

    def datagram_received(self, data, peer):
        if data[:3] != bytes(3) or len(data) < 10 or data[3] not in (1, 4):
            return
        end = 8 if data[3] == 1 else 20
        if data[end:] != (8090).to_bytes(2, "big") + b"HOPPER-UDP":
            return
        if str(ipaddress.ip_address(data[4:end])) in TARGETS:
            self.transport.sendto(data[:end + 2] + b"OK SOCKS5", peer)


async def main():
    datagrams, _ = await asyncio.get_running_loop().create_datagram_endpoint(
        DatagramEcho, local_addr=("127.0.0.1", 0)
    )
    PORTS[37815] = datagrams.get_extra_info("sockname")[1]
    servers = []
    try:
        for guest_port in (37810, 37811, 37812, 37813):
            server = await asyncio.start_server(handle, "127.0.0.1", 0, limit=8192)
            PORTS[guest_port] = server.sockets[0].getsockname()[1]
            servers.append(server)
        OUTPUT.parent.mkdir(parents=True, exist_ok=True)
        OUTPUT.write_text(json.dumps(PORTS), encoding="ascii")
        print(f"READY {OUTPUT}", flush=True)
        await asyncio.gather(*(server.serve_forever() for server in servers))
    finally:
        for server in servers:
            server.close()
        datagrams.close()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
