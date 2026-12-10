"""How files travel: sealed on the user's Mac for the GPU machine, so the server in between holds only bytes it can't
read. The Mac makes a random key per training, puts it in the sealed bundle's header, and everything that comes back
(the sentences to check, the model) and the answers are sealed with it. Used by personal_model.py
(docs/design/personal-model.md); the GPU machine runs the same file: the format changes on both sides or not at all.

  sealed = "BLT1" · kind · [ephemeral X25519 public key, 32 bytes, for kind 1] · frames
  frame  = length (4 bytes, big endian) · ChaCha20-Poly1305(1 MiB of data), nonce = counter (11 bytes) · last (1 byte)
"""
import struct
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.ciphers.aead import ChaCha20Poly1305
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
MAGIC = b'BLT1'; CHUNK = 1 << 20; RAW = dict(encoding=serialization.Encoding.Raw, format=serialization.PublicFormat.Raw)


def _derive(secret, salt, purpose): return HKDF(algorithm=hashes.SHA256(), length=32, salt=salt, info=b'blurt-train v1 '+purpose.encode()).derive(secret)


def _frames(key, src, dst):
    c = ChaCha20Poly1305(key); n = 0; b = src.read(CHUNK)
    while True:
        nxt = src.read(CHUNK) if len(b) == CHUNK else b''; last = not nxt
        ct = c.encrypt(n.to_bytes(11, 'big')+bytes([last]), b, None); dst.write(struct.pack('>I', len(ct))); dst.write(ct); n += 1
        if last: return
        b = nxt


def _unframes(key, src, dst):
    c = ChaCha20Poly1305(key); n = 0; h = src.read(4)
    while True:
        if len(h) != 4: raise ValueError('cut off')
        size = struct.unpack('>I', h)[0]
        if size > CHUNK+16: raise ValueError('bad frame')
        ct = src.read(size); h = src.read(4); last = not h
        dst.write(c.decrypt(n.to_bytes(11, 'big')+bytes([last]), ct, None)); n += 1
        if last: return


def seal_to(public, purpose, src, dst):
    e = X25519PrivateKey.generate(); ep = e.public_key().public_bytes(**RAW)
    key = _derive(e.exchange(X25519PublicKey.from_public_bytes(public)), ep+public, purpose); dst.write(MAGIC+b'\x01'+ep); _frames(key, src, dst)


def open_from(private, purpose, src, dst):
    if src.read(5) != MAGIC+b'\x01': raise ValueError('not sealed')
    ep = src.read(32); k = X25519PrivateKey.from_private_bytes(private); pub = k.public_key().public_bytes(**RAW)
    _unframes(_derive(k.exchange(X25519PublicKey.from_public_bytes(ep)), ep+pub, purpose), src, dst)


def seal(key, purpose, src, dst):
    import os
    salt = os.urandom(32); dst.write(MAGIC+b'\x02'+salt); _frames(_derive(key, salt, purpose), src, dst)


def unseal(key, purpose, src, dst):
    if src.read(5) != MAGIC+b'\x02': raise ValueError('not sealed')
    _unframes(_derive(key, src.read(32), purpose), src, dst)
