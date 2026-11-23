# Multi-PNG encrypted resource shards

## Implemented
- Seal/compress once, split the encrypted container into 2–32 balanced nonempty frames and embed each frame in its own PNG private chunk. Native UI supports multi-selection, explicit generation, selecting each output for separate export and unordered extraction. No implicit files or project-resource changes.
- Frame format: `CFSHARD1` (8 bytes), version 1, random 16-byte group identity, four big-endian UInt32 values (index/count/total-container-bytes/part-bytes), SHA-256 of complete encrypted container (32 bytes), then part bytes. Header length 73 bytes. Group identity and digest are not secret or keyed authentication; final AES-GCM authentication remains mandatory before plaintext is returned.
- Join rejects count/version/header/length/index mismatch, missing or duplicate indexes, mixed groups, mismatched total/digest and damaged contents. Ordering of carrier inputs does not matter. No partial plaintext, error correction or missing-shard recovery.
- Maximum 32 MiB each carrier, 64 MiB aggregate carrier input and output, original 8 MiB plaintext ceiling unchanged. Container sizes and cumulative part data are bounded; these are byte-data limits, not a hard process-memory ceiling. Export is one shard at a time, distinct numbered default names; all outputs required. Raw single-container PNG format remains available separately.
- Runtime `StegoResourceLoader.loadShards(from:key:)` reads bounded no-follow regular files and authenticates after joining. The local-development Pod source glob includes the new independent shard codec automatically.

## Verification
- Three Core tests: shuffled assembly + final decrypt; missing/duplicate/mixed/damaged rejection; hostile versions/counts/lengths; actual multi-PNG files loaded in reverse order and missing-file refusal.
- App end-to-end test: real input selection through bounded reader, 3 output selection/export bytes, reimport reversed outputs, plaintext recovery, key-change output invalidation.
- ImageIO decodes a real tiny PNG before/after single and sharded embedding; normalized pixels match. This proves the fixture round-trip, not arbitrary-image validity or color-profile equivalence for every PNG.
- Isolated `xcrun swiftc -parse-as-library -emit-module -module-name ConfutionStegoLoader` across steganography sources succeeds.
- Independent review found stale results after invalid-count selection and nonzero-index Data slice crash. Both reproduced RED→GREEN: imports now clear old multi-carrier selection/results before validating new count; split normalizes Data before indexing. Extraction checks cumulative frame bytes incrementally.
- Final `rtk proxy swift test`: **183 Core + 12 App = 195 passed**. Release packaging succeeded; `git diff --check` clean. No real user assets/network/model calls.

## Remaining
Automatic transactional resource application/restore, bulk export manifests, export completeness tracking, unequal-capacity allocation, randomized carrier assignment, other carrier formats, CocoaPods install/iOS consuming-app acceptance and manual GUI multi-file flow.
