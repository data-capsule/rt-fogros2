#!/usr/bin/env python3
"""Minimal RFC 5389 STUN binding server (replaces the defunct Berkeley STUN
server 3.18.194.127:3478 hard-coded in fogrs-core). Replies to every Binding
Request with XOR-MAPPED-ADDRESS (+ FINGERPRINT) of the observed source."""
import socket, struct, sys, zlib

MAGIC = 0x2112A442


def response(req, addr):
    tid = req[8:20]
    ip, port = addr
    xport = port ^ (MAGIC >> 16)
    xip = struct.unpack("!I", socket.inet_aton(ip))[0] ^ MAGIC
    attr = struct.pack("!HHBBHI", 0x0020, 8, 0, 0x01, xport, xip)
    # header length includes the 8-byte FINGERPRINT attribute
    hdr = struct.pack("!HHI", 0x0101, len(attr) + 8, MAGIC) + tid
    msg = hdr + attr
    crc = (zlib.crc32(msg) & 0xFFFFFFFF) ^ 0x5354554E
    return msg + struct.pack("!HHI", 0x8028, 4, crc)


def main():
    host = sys.argv[1] if len(sys.argv) > 1 else "0.0.0.0"
    port = int(sys.argv[2]) if len(sys.argv) > 2 else 3478
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind((host, port))
    print(f"[stun] listening on {host}:{port}", flush=True)
    while True:
        data, addr = s.recvfrom(2048)
        if len(data) >= 20 and struct.unpack("!H", data[:2])[0] == 0x0001:
            s.sendto(response(data, addr), addr)


if __name__ == "__main__":
    main()
