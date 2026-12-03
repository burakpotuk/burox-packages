"""A tiny MongoDB client for the smoke test (Python standard library only).

OP_MSG with one body section over a unix socket or 127.0.0.1, a BSON subset, and
SCRAM-SHA-256 sign-in. The password is read from MONGO_SMOKE_PASSWORD, never from argv.

  mongo_client.py <socket-path|port> ping
  mongo_client.py <socket-path|port> create-user <user>          (no sign-in: the setup run)
  mongo_client.py <socket-path|port> unauthorized <command>      (listDatabases | createUser)
  mongo_client.py <socket-path|port> write-read <user>           (sign in, insert, read back)
  mongo_client.py <socket-path|port> read <user>                 (sign in, read back)
  mongo_client.py <socket-path|port> wrong-password <user>       (sign-in must fail)
"""
import base64
import hashlib
import hmac
import os
import socket
import struct
import sys


def cstring(text):
    data = text.encode()
    if b"\0" in data:
        raise ValueError("NUL in key")
    return data + b"\0"


def element(key, value):
    if isinstance(value, bool):
        return b"\x08" + cstring(key) + (b"\x01" if value else b"\x00")
    if isinstance(value, int):
        return b"\x10" + cstring(key) + struct.pack("<i", value)
    if isinstance(value, float):
        return b"\x01" + cstring(key) + struct.pack("<d", value)
    if isinstance(value, str):
        data = value.encode()
        return b"\x02" + cstring(key) + struct.pack("<i", len(data) + 1) + data + b"\0"
    if isinstance(value, bytes):
        return b"\x05" + cstring(key) + struct.pack("<i", len(value)) + b"\x00" + value
    if isinstance(value, dict):
        return b"\x03" + cstring(key) + document(value)
    if isinstance(value, list):
        return b"\x04" + cstring(key) + document({str(i): v for i, v in enumerate(value)})
    raise TypeError(type(value))


def document(values):
    body = b"".join(element(k, v) for k, v in values.items()) + b"\0"
    return struct.pack("<i", len(body) + 4) + body


def parse(data, index=0):
    length = struct.unpack_from("<i", data, index)[0]
    end = index + length
    index += 4
    out = {}
    while data[index] != 0:
        kind = data[index]
        index += 1
        stop = data.index(b"\0", index)
        key = data[index:stop].decode()
        index = stop + 1
        if kind == 0x01:
            out[key] = struct.unpack_from("<d", data, index)[0]
            index += 8
        elif kind == 0x02:
            size = struct.unpack_from("<i", data, index)[0]
            out[key] = data[index + 4:index + 3 + size].decode()
            index += 4 + size
        elif kind in (0x03, 0x04):
            size = struct.unpack_from("<i", data, index)[0]
            out[key] = parse(data, index)
            index += size
        elif kind == 0x05:
            size = struct.unpack_from("<i", data, index)[0]
            out[key] = data[index + 5:index + 5 + size]
            index += 5 + size
        elif kind == 0x07:
            index += 12
        elif kind == 0x08:
            out[key] = data[index] == 1
            index += 1
        elif kind in (0x09, 0x11, 0x12):
            out[key] = struct.unpack_from("<q", data, index)[0]
            index += 8
        elif kind == 0x0A:
            out[key] = None
        elif kind == 0x10:
            out[key] = struct.unpack_from("<i", data, index)[0]
            index += 4
        else:
            raise ValueError("BSON type %d" % kind)
    if index + 1 != end:
        raise ValueError("document length")
    return out


class Connection:
    def __init__(self, address):
        if address.startswith("/"):
            self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            self.sock.settimeout(10)
            self.sock.connect(address)
        else:
            self.sock = socket.create_connection(("127.0.0.1", int(address)), timeout=10)
        self.request = 0

    def command(self, values):
        self.request += 1
        payload = struct.pack("<I", 0) + b"\x00" + document(values)
        self.sock.sendall(struct.pack("<iiii", 16 + len(payload), self.request, 0, 2013) + payload)
        header = self.receive(16)
        length, _, response_to, opcode = struct.unpack("<iiii", header)
        if response_to != self.request or opcode != 2013:
            raise ValueError("unexpected reply")
        body = self.receive(length - 16)
        return parse(body, 5)

    def receive(self, count):
        data = b""
        while len(data) < count:
            chunk = self.sock.recv(count - len(data))
            if not chunk:
                raise ValueError("closed")
            data += chunk
        return data

    def sign_in(self, user, password):
        """SCRAM-SHA-256 (RFC 7677); the server's signature is checked too. True when accepted."""
        nonce = base64.b64encode(os.urandom(24)).decode()
        first_bare = "n=%s,r=%s" % (user, nonce)
        reply = self.command({"saslStart": 1, "mechanism": "SCRAM-SHA-256", "payload": ("n,," + first_bare).encode(),
                              "options": {"skipEmptyExchange": True}, "$db": "admin"})
        if reply.get("ok") != 1:
            return False
        server_first = reply["payload"].decode()
        fields = dict(item.split("=", 1) for item in server_first.split(","))
        if not fields["r"].startswith(nonce):
            raise ValueError("server nonce")
        salted = hashlib.pbkdf2_hmac("sha256", password.encode(), base64.b64decode(fields["s"]), int(fields["i"]))
        client_key = hmac.new(salted, b"Client Key", hashlib.sha256).digest()
        stored_key = hashlib.sha256(client_key).digest()
        final_bare = "c=biws,r=%s" % fields["r"]
        auth_message = ",".join([first_bare, server_first, final_bare]).encode()
        signature = hmac.new(stored_key, auth_message, hashlib.sha256).digest()
        proof = base64.b64encode(bytes(a ^ b for a, b in zip(client_key, signature))).decode()
        reply = self.command({"saslContinue": 1, "conversationId": reply["conversationId"],
                              "payload": ("%s,p=%s" % (final_bare, proof)).encode(), "$db": "admin"})
        if reply.get("ok") != 1:
            return False
        server_key = hmac.new(salted, b"Server Key", hashlib.sha256).digest()
        expected = base64.b64encode(hmac.new(server_key, auth_message, hashlib.sha256).digest()).decode()
        if dict(item.split("=", 1) for item in reply["payload"].decode().split(",")).get("v") != expected:
            raise ValueError("server signature")
        while not reply.get("done"):
            reply = self.command({"saslContinue": 1, "conversationId": reply["conversationId"], "payload": b"",
                                  "$db": "admin"})
            if reply.get("ok") != 1:
                return False
        return True


def fail(message):
    print("mongo_client: " + message, file=sys.stderr)
    sys.exit(1)


def main():
    address, action = sys.argv[1], sys.argv[2]
    password = os.environ.get("MONGO_SMOKE_PASSWORD", "")
    conn = Connection(address)
    if action == "ping":
        if conn.command({"ping": 1, "$db": "admin"}).get("ok") != 1:
            fail("ping")
    elif action == "create-user":
        reply = conn.command({"createUser": sys.argv[3], "pwd": password,
                              "roles": [{"role": "root", "db": "admin"}], "mechanisms": ["SCRAM-SHA-256"],
                              "$db": "admin"})
        if reply.get("ok") != 1:
            fail("createUser: %s" % reply.get("errmsg"))
    elif action == "unauthorized":
        name = sys.argv[3]
        values = {"listDatabases": 1} if name == "listDatabases" else {
            "createUser": "intruder", "pwd": "intruder", "roles": ["root"]}
        values["$db"] = "admin"
        reply = conn.command(values)
        if reply.get("ok") == 1 or reply.get("code") != 13:
            fail("%s without signing in: %r" % (name, reply))
    elif action in ("write-read", "read"):
        if not conn.sign_in(sys.argv[3], password):
            fail("sign-in refused")
        if action == "write-read":
            reply = conn.command({"insert": "items", "documents": [{"_id": 1, "title": "Merhaba dünya"}],
                                  "$db": "burox_smoke"})
            if reply.get("ok") != 1 or reply.get("n") != 1:
                fail("insert: %r" % reply)
        reply = conn.command({"find": "items", "filter": {"_id": 1}, "$db": "burox_smoke"})
        batch = reply.get("cursor", {}).get("firstBatch", {})
        if reply.get("ok") != 1 or not batch:
            fail("find: %r" % reply)
        print(batch["0"]["title"])
    elif action == "wrong-password":
        if conn.sign_in(sys.argv[3], password + "-wrong"):
            fail("a wrong password was accepted")
    else:
        fail("unknown action " + action)


main()
