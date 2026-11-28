## Known-answer tests for the SHA-256 digest of Elephant Ass Wiper.
##
## The digest binds the qualification subject and the executable identities.
## A wrong digest would silently invalidate the qualification, so the
## implementation is checked against the published NIST test vectors
## (W4).
##
## The vectors below are the standard SHA-256 test vectors. They are
## verifiable with any independent SHA-256 implementation, for example
## ``sha256sum``.

import std/[os, strutils]

import ../../src/eaw/adapters/digest
import ../support/harness

const
  EmptyVector* = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    ## The digest of the empty message.
  AbcVector* = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    ## The digest of ``abc``.
  AbcLongVector* = "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
    ## The digest of the 56 character ``abcdbcde...`` message.
  MillionAVector* = "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0"
    ## The digest of one million ``a`` characters.

proc runDigestWitnesses*(): int =
  ## Executes the digest known-answer witnesses.
  let harness = newHarness("contract")

  harness.setCase("sha256-known-answers")
  harness.checkEqual("C36", "the digest of the empty message is correct",
    sha256(""), EmptyVector)
  harness.checkEqual("C36", "the digest of abc is correct",
    sha256("abc"), AbcVector)
  harness.checkEqual("C36", "the digest of the 56 character message is correct",
    sha256("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
    AbcLongVector)
  harness.checkEqual("C36", "the digest of one million a characters is correct",
    sha256("a".repeat(1000000)), MillionAVector)

  # The digest of a file is the digest of its content.
  harness.setCase("sha256-known-answers-file")
  let path = getTempDir() / ("eaw-digest-" & $getCurrentProcessId() & ".txt")
  writeFile(path, "abc")
  harness.checkEqual("C36", "the file digest is the content digest",
    sha256File(path), AbcVector)
  removeFile(path)

  # An unreadable file never yields a valid digest.
  let missing = getTempDir() / ("eaw-digest-missing-" & $getCurrentProcessId())
  harness.check("C36", "an unreadable file yields no digest",
    sha256File(missing).len == 0, "got " & sha256File(missing))

  let failures = harness.report()
  if failures > 0:
    return 1
  return 0
