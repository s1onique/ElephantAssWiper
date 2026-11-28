# 05 — The CI corrections

## The subject comparison

The entry workflow read the expected subject OUT of the receipt and then
validated the receipt against it. The expected subject is now computed by
the CANONICAL production subject implementation, INDEPENDENTLY of the
receipt:

```yaml
EXPECTED_SUBJECT="$(./bin/ci_gate --print-subject)"
if [ -z "$EXPECTED_SUBJECT" ]; then
  echo "the canonical subject identity could not be computed"
  exit 1
fi
./bin/ci_gate \
  --receipt build/evidence/receipt.json \
  --os "$EXPECTED_OS" \
  --arch "$EXPECTED_ARCH" \
  --subject "$EXPECTED_SUBJECT"
```

`--print-subject` derives the subject from the Git index of the checkout
and RECONCILES it against the index before it prints anything. A subject
that omits a tracked input is a failure, not a digest.

## The missing identities are rejections

Every missing mandatory identity is now a rejection condition, never a
bypass:

| Negative control | Result |
| ---------------- | ------ |
| Missing receipt schema | FAIL |
| Unknown receipt schema | FAIL |
| Missing subject digest | FAIL |
| Missing expected subject | FAIL |
| Non-Git subject in GitHub CI | FAIL |
| Missing registry identity | FAIL |
| Duplicate mandatory registry IDs | FAIL |
| Missing execution records | FAIL |
| Missing mandatory suite | FAIL |
| Missing suite exit status | FAIL |
| Forged passing summary counters | FAIL |
| Missing executable identity | FAIL |
| Missing mandatory platform artifact | FAIL |
| Different subject across mandatory platforms | FAIL |
| Historical receipt modified | FAIL |

The gate reads the ACTUAL records: the execution records, the executable
identities, the suite results, the registry identity and the published
subject manifest. It does not trust the summary counters.

## The untrusted metadata

Every event derived value now travels through the ENVIRONMENT:

```yaml
env:
  EVENT_NAME: ${{ github.event_name }}
  GITHUB_SHA_VALUE: ${{ github.sha }}
  SOURCE_BRANCH: ${{ github.head_ref || github.ref_name }}
  PULL_REQUEST_HEAD: ${{ github.event.pull_request.head.sha }}
  PULL_REQUEST_BASE: ${{ github.event.pull_request.base.sha }}
run: |
  printf 'SOURCE_BRANCH=%s\n' "$SOURCE_BRANCH"
```

No branch name, commit identifier or pull request reference is
interpolated into an executable script any more. The remaining
expressions are in job names, in `env:` blocks, in artifact names and in
`if:` conditions, which the runner does not execute as shell.

## The artifact custody

| Finding | Correction |
| ------- | ---------- |
| Identity file created under `build/` before `make clean` | the identity is established AFTER the clean |
| Receipt copied to `subject-manifest.json` | the ACTUAL manifest is extracted by `--print-subject-manifest` |
| `sha256sum * > SHA256SUMS` | the checksum file excludes ITSELF |
| `if-no-files-found: ignore` | `if-no-files-found: error` |
| Evidence collected only on success | the evidence step runs with `if: always()` |
| Aggregate gate checks only the matrix job result | the aggregate gate RECONCILES the actual platform receipts |
| Nim version verification only | the actionlint download is verified against a recorded digest |
| Python used for receipt extraction | the extraction is INCREMENTAL, and the receipt processing stays in Nim |
| `PROMOTED_RECEIPT` still targets M0 evidence | the promotion target is a new, explicit destination |

The checksum manifest excludes itself:

```yaml
( cd build/ci-evidence && \
  ls | grep -v '^SHA256SUMS$' | sort | \
  xargs shasum -a 256 > SHA256SUMS )
```

## The workflow validator

The workflow is validated by a SEMANTIC validator, not by the YAML
parser alone:

```yaml
ACTIONLINT_VERSION="1.7.7"
ACTIONLINT_SHA256="023070a287cd8cccd71515fedc843f1985bf96c436b7effaecce67290e7e0757"
curl --fail --silent --show-error --location --output actionlint.tar.gz …
printf '%s  %s\n' "$ACTIONLINT_SHA256" "actionlint.tar.gz" | sha256sum --check --strict
```

The digest is the upstream release digest of the pinned version.

## The aggregate gate

The aggregate gate now reconciles the receipts of the mandatory
platforms:

```yaml
for platform in $EXPECTED_PLATFORMS; do
  receipt="build/platforms/eaw-qualification-${platform}-…/receipt.json"
  if [ ! -f "$receipt" ]; then
    echo "the platform $platform produced no qualification receipt"
    exit 1
  fi
  ./bin/ci_gate --receipt "$receipt" --os "$os" --arch "$arch" --subject "$subject"
done
```

The subject is computed once, from the checkout, and every platform
receipt is reconciled against it.

## The platforms

The matrix is unchanged: `linux-amd64` and `darwin-arm64`. No further
runner platform is enabled under this amendment.

## The historical receipts

Every historical ACT receipt is preserved byte-for-byte. The promotion
target is a new, explicit destination; the predecessor evidence is never
overwritten.
