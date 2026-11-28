## SHA-256 digest for the Elephant Ass Wiper qualification.
##
## The qualification binds the executed binaries and the qualification
## subject to their content, so that a stale executable or a stale receipt
## cannot be reused for a different source tree (A3, A9, A10, Q08, Q09).
##
## The implementation is a compact, self-contained SHA-256. It has no
## external dependency and no side effect.

import std/strutils

const
  Sha256K* = [
    0x428a2f98'u32, 0x71374491'u32, 0xb5c0fbcf'u32, 0xe9b5dba5'u32,
    0x3956c25b'u32, 0x59f111f1'u32, 0x923f82a4'u32, 0xab1c5ed5'u32,
    0xd807aa98'u32, 0x12835b01'u32, 0x243185be'u32, 0x550c7dc3'u32,
    0x72be5d74'u32, 0x80deb1fe'u32, 0x9bdc06a7'u32, 0xc19bf174'u32,
    0xe49b69c1'u32, 0xefbe4786'u32, 0x0fc19dc6'u32, 0x240ca1cc'u32,
    0x2de92c6f'u32, 0x4a7484aa'u32, 0x5cb0a9dc'u32, 0x76f988da'u32,
    0x983e5152'u32, 0xa831c66d'u32, 0xb00327c8'u32, 0xbf597fc7'u32,
    0xc6e00bf3'u32, 0xd5a79147'u32, 0x06ca6351'u32, 0x14292967'u32,
    0x27b70a85'u32, 0x2e1b2138'u32, 0x4d2c6dfc'u32, 0x53380d13'u32,
    0x650a7354'u32, 0x766a0abb'u32, 0x81c2c92e'u32, 0x92722c85'u32,
    0xa2bfe8a1'u32, 0xa81a664b'u32, 0xc24b8b70'u32, 0xc76c51a3'u32,
    0xd192e819'u32, 0xd6990624'u32, 0xf40e3585'u32, 0x106aa070'u32,
    0x19a4c116'u32, 0x1e376c08'u32, 0x2748774c'u32, 0x34b0bcb5'u32,
    0x391c0cb3'u32, 0x4ed8aa4a'u32, 0x5b9cca4f'u32, 0x682e6ff3'u32,
    0x748f82ee'u32, 0x78a5636f'u32, 0x84c87814'u32, 0x8cc70208'u32,
    0x90befffa'u32, 0xa4506ceb'u32, 0xbef9a3f7'u32, 0xc67178f2'u32]

proc rotr(value: uint32, amount: int): uint32 =
  ## A 32 bit right rotation.
  (value shr amount) or (value shl (32 - amount))

proc sha256*(message: string): string =
  ## Computes the SHA-256 digest of a string.
  var h: array[0..7, uint32] = [
    0x6a09e667'u32, 0xbb67ae85'u32, 0x3c6ef372'u32, 0xa54ff53a'u32,
    0x510e527f'u32, 0x9b05688c'u32, 0x1f83d9ab'u32, 0x5be0cd19'u32]

  var data = message
  let bitLength = uint64(message.len) * 8
  data.add('\x80')
  while (data.len mod 64) != 56:
    data.add('\x00')
  for shift in countdown(56, 0, 8):
    data.add(char((bitLength shr shift) and 0xff'u64))

  var w: array[0..63, uint32]
  var offset = 0
  while offset < data.len:
    for i in 0 .. 15:
      w[i] = (uint32(uint8(data[offset + i * 4])) shl 24) or
        (uint32(uint8(data[offset + i * 4 + 1])) shl 16) or
        (uint32(uint8(data[offset + i * 4 + 2])) shl 8) or
        uint32(uint8(data[offset + i * 4 + 3]))
    for i in 16 .. 63:
      let s0 = rotr(w[i - 15], 7) xor rotr(w[i - 15], 18) xor (w[i - 15] shr 3)
      let s1 = rotr(w[i - 2], 17) xor rotr(w[i - 2], 19) xor (w[i - 2] shr 10)
      w[i] = w[i - 16] + s0 + w[i - 7] + s1
    var a = h[0]
    var b = h[1]
    var c = h[2]
    var d = h[3]
    var e = h[4]
    var f = h[5]
    var g = h[6]
    var hh = h[7]
    for i in 0 .. 63:
      let s1 = rotr(e, 6) xor rotr(e, 11) xor rotr(e, 25)
      let ch = (e and f) xor ((not e) and g)
      let temp1 = hh + s1 + ch + Sha256K[i] + w[i]
      let s0 = rotr(a, 2) xor rotr(a, 13) xor rotr(a, 22)
      let maj = (a and b) xor (a and c) xor (b and c)
      let temp2 = s0 + maj
      hh = g
      g = f
      f = e
      e = d + temp1
      d = c
      c = b
      b = a
      a = temp1 + temp2
    h[0] += a
    h[1] += b
    h[2] += c
    h[3] += d
    h[4] += e
    h[5] += f
    h[6] += g
    h[7] += hh
    offset += 64

  var digest = ""
  for value in h:
    digest.add toHex(value, 8).toLowerAscii
  digest

proc sha256File*(path: string): string =
  ## Computes the SHA-256 digest of a file.
  ##
  ## An unreadable file yields an empty digest, which never matches a
  ## recorded digest.
  try:
    sha256(readFile(path))
  except IOError, OSError:
    ""
