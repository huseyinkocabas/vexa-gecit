"""TLS ClientHello split probe. Verifies certs normally; sends no app data beyond a HEAD request."""
import socket, ssl, sys, time

def probe(host, ip, mode, timeout=6.0):
    t0 = time.monotonic()
    s = socket.create_connection((ip, 443), timeout=timeout)
    s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    t_tcp = time.monotonic() - t0
    ctx = ssl.create_default_context(cafile="/etc/ssl/cert.pem")
    inc, out = ssl.MemoryBIO(), ssl.MemoryBIO()
    obj = ctx.wrap_bio(inc, out, server_hostname=host)
    first = True
    try:
        while True:
            try:
                obj.do_handshake()
                break
            except ssl.SSLWantReadError:
                data = out.read()
                if data:
                    if first and mode.startswith("tlsrec"):
                        # Split the handshake into two TLS records inside the SNI; optionally also split TCP.
                        body = data[5:5 + int.from_bytes(data[3:5], "big")]
                        rest = data[5 + len(body):]
                        cut = body.find(host.encode()) + 2 if "sni" in mode else 1
                        rec = lambda b: data[:3] + len(b).to_bytes(2, "big") + b
                        r1, r2 = rec(body[:cut]), rec(body[cut:])
                        if mode.endswith("tcp"):
                            s.sendall(r1); time.sleep(0.01); s.sendall(r2 + rest)
                        else:
                            s.sendall(r1 + r2 + rest)
                    elif first and mode != "whole":
                        # TLS record header is 5 bytes; SNI sits well after offset 40.
                        cut = 1 if mode == "split1" else (data.find(host.encode()) + 2 if mode == "sni" else 5)
                        s.sendall(data[:cut]); time.sleep(0.01); s.sendall(data[cut:])
                    else:
                        s.sendall(data)
                    first = False
                chunk = s.recv(65536)
                if not chunk:
                    return f"{mode:7} {host:22} tcp={t_tcp*1000:.0f}ms TLS: sunucu bağlantıyı kapattı (RST/FIN)"
                inc.write(chunk)
        t_tls = time.monotonic() - t0
        obj.write(f"HEAD / HTTP/1.1\r\nHost: {host}\r\nConnection: close\r\n\r\n".encode())
        s.sendall(out.read())
        resp = b""
        while b"\r\n" not in resp:
            try:
                resp += obj.read(4096)
            except ssl.SSLWantReadError:
                c = s.recv(65536)
                if not c: break
                inc.write(c)
        line = resp.split(b"\r\n")[0].decode(errors="replace")
        return f"{mode:7} {host:22} tcp={t_tcp*1000:.0f}ms tls={t_tls*1000:.0f}ms OK cert={obj.version()} -> {line}"
    except socket.timeout:
        return f"{mode:7} {host:22} tcp={t_tcp*1000:.0f}ms TLS: ZAMAN AŞIMI"
    except (ConnectionResetError, ssl.SSLError, OSError) as e:
        return f"{mode:7} {host:22} tcp={t_tcp*1000:.0f}ms TLS: HATA {type(e).__name__}: {e}"
    finally:
        s.close()

if __name__ == "__main__":
    targets = [("discord.com", "162.159.138.232"), ("gateway.discord.gg", "162.159.135.234"),
               ("cloudflare.com", "162.159.138.232")]
    for mode in sys.argv[1:] or ["whole", "split1", "split5", "sni"]:
        for h, ip in targets:
            print(probe(h, ip, mode), flush=True)
