"""AMQP 0-9-1 login check for the RabbitMQ smoke test (standard library only).

    python3 -I amqp_login.py <port> <user>      (password on stdin, never in argv)

Prints "ok" when the server accepts the PLAIN login (it answers Connection.Tune),
"refused" when it closes the connection or answers Connection.Close, and exits 0
in both cases; anything else (no AMQP server, a protocol error) exits 1.
"""
import socket
import struct
import sys


def recv_exactly(sock, count):
    data = b""
    while len(data) < count:
        chunk = sock.recv(count - len(data))
        if not chunk:
            raise EOFError("connection closed")
        data += chunk
    return data


def read_frame(sock):
    kind, channel, size = struct.unpack(">BHI", recv_exactly(sock, 7))
    payload = recv_exactly(sock, size)
    if recv_exactly(sock, 1) != b"\xce":
        raise ValueError("bad frame end")
    return kind, channel, payload


def short_string(text):
    raw = text.encode()
    return struct.pack(">B", len(raw)) + raw


def method_frame(class_id, method_id, arguments):
    payload = struct.pack(">HH", class_id, method_id) + arguments
    return struct.pack(">BHI", 1, 0, len(payload)) + payload + b"\xce"


def main():
    port = int(sys.argv[1])
    user = sys.argv[2].encode()
    password = sys.stdin.readline().rstrip("\n").encode()
    sock = socket.create_connection(("127.0.0.1", port), timeout=10)
    try:
        sock.sendall(b"AMQP\x00\x00\x09\x01")
        kind, _, payload = read_frame(sock)
        if kind != 1 or struct.unpack(">HH", payload[:4]) != (10, 10):
            print("expected Connection.Start", file=sys.stderr)
            return 1
        response = b"\x00" + user + b"\x00" + password
        arguments = (struct.pack(">I", 0) + short_string("PLAIN")
                     + struct.pack(">I", len(response)) + response + short_string("en_US"))
        sock.sendall(method_frame(10, 11, arguments))
        try:
            kind, _, payload = read_frame(sock)
        except (EOFError, ConnectionResetError):
            print("refused")
            return 0
        method = struct.unpack(">HH", payload[:4])
        if method == (10, 30):
            print("ok")
            return 0
        if method == (10, 50):
            print("refused")
            return 0
        print("unexpected method %r" % (method,), file=sys.stderr)
        return 1
    finally:
        sock.close()


if __name__ == "__main__":
    sys.exit(main())
