#!/usr/bin/env python3
"""Prints the reference OMV1 packets (the trackpad's fast lane) for fixed inputs, built exactly like Aang's
Laptop.movePacket in omashuremote.ts. tools/omv1check (Swift) prints the same lines from OmaMousePacket.swift;
the GitHub build compares the two. Run: python3 tools/omv1_vector.py"""
import hashlib, hmac, struct

VECTORS = [  # key, session, number, x, y  (test values only, never a real key)
    ("test-key-not-real", 7, 42, 12.5, -3.25),
    ("another test key", 4294967295, 0, 0.0, 1234.0625),
    ("k", 1, 1, -0.1, 1e-9),
]

def packet(key, s, n, x, y):
    b = b"OMV1" + struct.pack("<IIdd", s & 0xFFFFFFFF, n & 0xFFFFFFFF, x, y)
    return b + hmac.new(key.encode("utf-8"), b, hashlib.sha256).digest()[:8]

for v in VECTORS:
    print(packet(*v).hex())
