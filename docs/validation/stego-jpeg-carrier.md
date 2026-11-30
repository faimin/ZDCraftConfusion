# Steganography JPEG carrier (2026-11-30)

Adds a second carrier format for the Confution-owned v1 container (LZFSE + AES-256-GCM).

## Behavior
- `JPEGCarrier`: the container is split into APP11 (`FFEB`) segments of at most 65,524 bytes, each `CFST\0` + index + count + data. Segments are inserted after any leading APP0/APP1 (JFIF/Exif) run; every original byte is preserved in order and entropy-coded data is untouched.
- Parsing covers SOI through the first SOS only: requires a frame header before SOS and a final EOI, refuses standalone/unknown structural markers before SOS, truncated or oversized segments and existing payloads (duplicate embed). Extraction requires indices exactly `0..<count` in file order with a consistent count.
- `StegoCarrier` dispatches PNG/JPEG by signature for capacity/embed/extract. Shard embedding, the runtime loader (single and multi-shard; shards may mix PNG and JPEG) and in-project resource application use it. Resource application requires the path extension (`.png`, `.jpg`/`.jpeg`) to match both the replacement and the original file format.
- Native panel imports PNG/JPEG carriers, exports with the matching type/extension and discloses the APP11 storage. Loader podspec includes the new file through its existing glob; the new code depends only on Foundation.

## Limits (disclosed)
- Metadata storage, not DCT-coefficient concealment: presence is detectable and metadata strippers, optimizers or re-encoders may remove it. Trailing data after EOI and JPEGs without EOI are refused. Progressive/multi-scan JPEGs are accepted structurally because only headers before the first SOS are parsed; only baseline ImageIO output was decoded in tests.
- Not compatible with the original application's formats.

## Evidence
- RED: missing `StegoCarrier` compile failure.
- Focused: 4 `JPEGCarrierTests` (real ImageIO baseline JPEG; 200 KB multi-segment round trip with authenticated open; decoded pixels identical before/after; original bytes are an exact prefix + suffix around the inserted run after JFIF; duplicate refusal and zero capacity after embedding; missing payload, truncated EOI, frameless JPEG, unknown format, index tampering, size limit; mixed PNG/JPEG shards through the file loader and single JPEG loader; resource application with extension/format mismatch refusal, apply and exact restore) plus existing PNG/shard/application/container suites, 21 tests total.
- Mutation check: inserting at SOI instead of after the leading APP segments fails the placement assertion; restored.
- Full regression: `rtk proxy swift test` passed 379 tests (330 Core in 442.406s + 49 App in 21.627s). Release: `rtk proxy bash scripts/build-app.sh` passed Release build (37.75s), local ad-hoc signing and Info.plist check at the same production revision. Author self-review only; no GUI acceptance.
