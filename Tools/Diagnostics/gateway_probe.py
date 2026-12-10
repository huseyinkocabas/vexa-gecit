"""Discord Gateway reachability probe through a local HTTP proxy.

Performs a real WebSocket upgrade to gateway.discord.gg and reads the first frame
(op 10 HELLO), which Discord sends to every client before authentication.
No token, no account data, no messages are sent.

usage: python3 -I gateway_probe.py [proxy_port]
"""
import base64, json, os, socket, ssl, sys, time

HOST = "gateway.discord.gg"


def probe(port: int, timeout: float = 8.0) -> str:
    t0 = time.monotonic()
    s = socket.create_connection(("127.0.0.1", port), timeout=timeout)
    s.sendall(f"CONNECT {HOST}:443 HTTP/1.1\r\nHost: {HOST}:443\r\n\r\n".encode())
    head = b""
    while b"\r\n\r\n" not in head:
        chunk = s.recv(4096)
        if not chunk:
            return "proxy bağlantıyı kapattı"
        head += chunk
    if b" 200 " not in head.split(b"\r\n")[0]:
        return "proxy: " + head.split(b"\r\n")[0].decode()
    ctx = ssl.create_default_context(cafile="/etc/ssl/cert.pem")
    tls = ctx.wrap_socket(s, server_hostname=HOST)
    t_tls = time.monotonic() - t0
    key = base64.b64encode(os.urandom(16)).decode()
    tls.sendall((f"GET /?v=10&encoding=json HTTP/1.1\r\nHost: {HOST}\r\nUpgrade: websocket\r\n"
                 f"Connection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n").encode())
    buf = b""
    while b"\r\n\r\n" not in buf:
        buf += tls.recv(4096)
    status, rest = buf.split(b"\r\n", 1)[0], buf.split(b"\r\n\r\n", 1)[1]
    if b"101" not in status:
        return "upgrade reddedildi: " + status.decode()
    while len(rest) < 2:
        rest += tls.recv(4096)
    ln = rest[1] & 0x7F
    hdr = 2
    if ln == 126:
        while len(rest) < 4:
            rest += tls.recv(4096)
        ln, hdr = int.from_bytes(rest[2:4], "big"), 4
    while len(rest) < hdr + ln:
        rest += tls.recv(4096)
    payload = json.loads(rest[hdr:hdr + ln])
    tls.close()
    total = time.monotonic() - t0
    if payload.get("op") == 10:
        hb = payload["d"]["heartbeat_interval"]
        return f"OK HELLO op=10 heartbeat={hb}ms tls={t_tls*1000:.0f}ms toplam={total*1000:.0f}ms"
    return f"beklenmeyen ilk mesaj op={payload.get('op')}"


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 47321
    try:
        print(probe(port))
    except Exception as e:  # noqa: BLE001 - diagnostic tool, report everything
        print(f"HATA {type(e).__name__}: {e}")
