"""Forwards localhost:4000 to the release's container, so that the browser's origin is the one
PHX_URL names. Used by run.sh: forward.py <container address>."""
import socket, sys, threading


def pipe(a, b):
    try:
        while True:
            data = a.recv(65536)
            if not data:
                break
            b.sendall(data)
    except OSError:
        pass
    finally:
        for s in (a, b):
            try:
                s.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass


server = socket.socket()
server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
server.bind(("127.0.0.1", 4000))
server.listen(64)
while True:
    client, _ = server.accept()
    upstream = socket.create_connection((sys.argv[1], 4000))
    threading.Thread(target=pipe, args=(client, upstream), daemon=True).start()
    threading.Thread(target=pipe, args=(upstream, client), daemon=True).start()
