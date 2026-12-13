# Tapo fixtures

`tapo-positive-klap-v2-transcript-sanitized.json` is a derived sanitised transcript
from an owner-provided live LAN capture of successful KLAP v2 sessions with real
Tapo hardware identified by the owner as an L900-5 light strip and a P100 plug.

The original capture file is diagnostic evidence only and is not committed. This
fixture intentionally retains only the transport shape: paths, status codes,
query-key names, encrypted byte counts and redacted-cookie presence. KLAP
ciphertext and plaintext are omitted, so the fixture cannot be replayed and does
not prove which SMART methods were inside the encrypted `/app/request` payloads.
It is positive real-device evidence for the KLAP v2 handshake/session shape, not
a replacement for the synthetic cryptographic protocol fixtures or live control
verification.

The `sourceSha256` value fingerprints the owner-supplied capture used to derive
this file. It lets the owner compare the local evidence copy with the fixture
without committing the capture itself. No credentials, tokens, email addresses,
MAC addresses, IP addresses, device IDs or decrypted payload fields are present.
