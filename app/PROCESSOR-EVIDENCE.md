# Original processor behavior audit

Audit date: 2026-12-11. Target: `reference/analysis-input/confution-inner.bin`, SHA-256 `969f10a67b5c8fddb5b5d3b59b4b38a7824a15a6a57c13de3f36d091230e884d` (`t_969f10a67b5c`). The outer executable is a bootloader and was not used to infer these rules.

The processor observations below combine native instructions, decoded Nuitka constants, and the built-in register-level lifter. These processor pseudocode calls reported `deep_engine_unavailable` because the Ghidra bridge was unavailable; they are **not** presented as Ghidra decompilation. Existing manager C files under `reference/decompiled-batch2/` are separate earlier Ghidra artifacts. No processor implementation was recovered as original Python source.

## Comment processor

The original handles `.h`, `.m`, `.mm`, and `.swift`. `preserve_copyright` and `preserve_license` both default to false. Its scanner removes line and block comments while preserving double-quoted and single-quoted text and escaped characters, including Objective-C strings. It collapses `\n\s*\n` to two newlines and strips surrounding whitespace. This is a character scanner, not a Swift or Clang syntax tree.

When either header option is enabled, only the first leading block comment matching `^\s*/\*[\s\S]*?\*/` is considered. Copyright preservation matches case-insensitive `copyright` or `©`; license preservation matches case-insensitive `license` or `mit`. The retained header is prepended to the processed body with two newlines. `preserve_important_comments` is an identity function.

| Observation | Address | Evidence |
| --- | --- | --- |
| Header options, whitespace cleanup | `0x100e52d48` | `ev_93b1842e33315870344ccbfdd496c50ae0247d573e34ca65e3a069b2d86b0b45` |
| Comment scanner and quoted text | `0x100e53fd0` | `ev_65a2cf25d2f8240c244301ff1a97c81c9738f18162c1738ed8632372749f7c4f` |
| Important-comment no-op | `0x100e57250` | `ev_73be611bcf64f4bc9409807bffd6e97eaf6235adc0e245b3ceed9fc61c6ec67f` |
| Module constant loader | `0x100e4ec00` | `ev_d9306f11998fe0e7d5433606903bdba596ef19d8e01d13c4e689068ffb7517e8` |
| Comment constant bytes | `0x1023c302d` | `ev_6a36611e171f1c4aa146eeca33dd3a498ffdf52d61e1a9ef2c9e92a3b8c785d9` |

## Sensitive-data processor

Protection defaults to the `protect` action; `restore` uses the saved mappings. The original persists mappings at `log/sensitive_mappings.json`. The native implementation in `OriginalProcessingRules.swift` keeps them in memory, so a caller must use the same processor instance for protection and restoration.

URL anchors have the form `«U1»`, `«U2»`. URL and string counters are separate in the original. `_protect_strings` returns the input unchanged and count zero, including when string protection is enabled. Generic password, token, or arbitrary string masking is therefore not an original rule.

The recognized schemes, in original order, are:

```text
https http ftp ftps goto app deeplink universal file data blob tel mailto sms
itms itms-apps itms-appss market intent
```

Every recognized pattern requires `://`, including `tel` and `mailto`. Matching is case-insensitive. Pattern priority is Objective-C `NSString stringWithFormat:`, Swift `String(format:)`, Swift interpolation, ordinary Objective-C double quotes, ordinary double quotes, single quotes, and `URL(string:)`. Matching uses group 1 as the replacement span, deduplicates equal spans, then replaces from right to left. Consequently, the rightmost new URL receives `«U1»`.

Only the first three pattern classes preserve a format suffix. The placeholder expression is:

```regex
%[@diouxXeEfFgGaAcspnld%]|%\d*[diouxXeEfFgGaAcspnld]|\\\([^)]+\)|\{[^}]+\}
```

The split occurs after the nearest `/`, `?`, `&`, or `=` preceding the first placeholder. For example, `https://example.test/api/%@/info` becomes `«U1»%@/info`, with `https://example.test/api/` stored as the original value. Ordinary string literals mask their full URL even if they contain `%@`. Mapping reuse compares URL type and original base URL; the format suffix does not distinguish mappings. Original mapping fields are `anchor`, `data_type`, `original_value`, `context`, `format_suffix`, and `file_path`.

| Observation | Address | Evidence |
| --- | --- | --- |
| Anchor generation | `0x100e7ca48` | `ev_9c3d00003ac637f09a057641bf3fdd6154b80b8198580a0f7d6e32611f5f3444` |
| Protection orchestration | `0x100e7d530` | `ev_6e526ce9c9ecfafe097decfb4891754167314d23a053a94366ca651217a2c558` |
| URL patterns, priority, replacement order | `0x100e7e7a4` | `ev_afe7ff9a6887958b065094b815152627ccf392e385ff872cc67a9cdc1dbbb273` |
| URL and format split | `0x100e85d18` | `ev_dcd16a72a7903e7a18b28ab2961dc9eeb9ed5b8562e59d6c61957f0835b5b639` |
| Mapping reuse | `0x100e86aec` | `ev_5ecaabb19351cf3fd6be3a21c38f473ab0ad7ffce2bf59866e15a755d34f2394` |
| Generic string protection no-op | `0x100e87fcc` | `ev_17eb28f6074feb443c82fb4f01251de1ea32eff88ef3b5632d1adffec6a05b3c` |
| URL restoration | `0x100e89328` | `ev_9fcad75d9f82a430d849b68ec81ff9921f1e6c46518067f9a6d10879d628eb45` |
| Module loader | `0x100e74018` | `ev_2f26675c5c7751ca6ef981242ead2446ec0ad0fffd759189901b3d41a6108932` |
| Scheme and regex bytes | `0x1023c68b0` | `ev_f38109e3b892e8403d55ed727eb9d98d4e27e60a71f957a2f9407148aecf45af` |

## Whole-project compilation validation

The original scans the project directory's immediate children, selecting the first `.xcworkspace`, otherwise the first `.xcodeproj`. No recursive discovery was evidenced. Scheme discovery invokes `xcodebuild -workspace <name> -list`, or the corresponding `-project` command, in the project directory with a 30-second timeout.

Selection priority is exact `Debug`, exact `Release`, a case-insensitive project-name match excluding `Pods-`, a case-insensitive name-containing match excluding `Pods-` and any hyphen, the first scheme excluding `Pods-` and any hyphen, then the first scheme. The default project name removes `.xcworkspace` or `.xcodeproj`. Errors, timeouts, or no discovered schemes fall back to `Debug`.

The build command has these original arguments:

```text
xcodebuild -workspace <workspace> -scheme <scheme> -configuration Debug
  -sdk iphonesimulator -destination 'generic/platform=iOS'
  -derivedDataPath "<project>/DerivedData" -quiet
  COMPILER_INDEX_STORE_ENABLE=NO build
```

Project discovery substitutes `-project` when appropriate. The simulator SDK and generic iOS destination mismatch is present in the original constants. It must not be silently described as an inferred simulator destination.

Validation serializes builds with a shared lock. The original writes `<file>.temp`, backs up `<file>.original`, and places the candidate at the real source path before invoking the whole-project build. Normal build-result paths restore the original source and clean temporary files. The build subprocess uses `shell=True`, `check=False`, the project directory as `cwd`, `stdout=DEVNULL`, `stderr=PIPE`, text mode, and timeout **3000 seconds**. Exit zero succeeds and removes the failed-file entry; nonzero, timeout, and exception paths fail. Logged compiler output is limited to the first 1000 stderr characters.

**Missing-project behavior:** an absent `build_command` logs that compilation is skipped, prints possible reasons, and returns Python **True**. This is distinct from a missing `xcodebuild` executable: with a build command present, shell exit 127 takes the normal failure path. The True return was traced using instructions: `0x100e69d30`–`0x100e69d40` loads `__Py_TrueStruct` into `x23`; `0x100e6a10c` branches to the missing-command logs; `0x100e6b418` retains `x23`; the cleanup path returns it at `0x100e6a300`.

| Observation | Address | Evidence |
| --- | --- | --- |
| Compilation module and constants | `0x100e5733c` | `ev_246250671c5d98990d45a361a9bdfec3fb73b333aea0d00954cbbc3d57edfe5e` |
| Module instructions | `0x100e5733c` | `ev_266ad363d8f8c12bde2d0fd2a8ad860ece0aa8ad3beba8e78b2496aee4e7afc9` |
| Workspace/project discovery and command | `0x100e5d9c8` | `ev_5b18c218b66a805e10a9ee67625d86a2830fc81fad5eee0f92215e3cd48cbff8` |
| Scheme selection | `0x100e60fd4` | `ev_ad561bf49559cb2dc84665d7f28113dd18ed3f6622b3f7d23d717208f9cfdb0d` |
| Shared compilation lock | `0x100e65d2c` | `ev_4e9b93fe31ecb089b744d3dab01e90bbb9f445e01464a8916fe7ef6803322810` |
| Candidate swap, subprocess and result | `0x100e67b8c` | `ev_d50579c3fc63209c771caea769f5a6d25994581168da7f05fd711b3783fb555c` |
| Missing-command True return instruction trace | `0x100e67b8c` | `ev_cf0d1787c091cef4dfabe1ebbb11af2c982ce4dfec9c4f14fcd282876eab8879` |

## Decoder and implementation limits

Nuitka module constants were decoded by locating the module header, consuming its four-byte length and two-byte count, and parsing NUL-terminated string forms, unsigned LEB128 integers, tuple/list/dictionary containers, booleans, `None`, and slices. Dictionary entries contain all keys before all values. Module pointer-array bases are `0x101d6fb78` (comment, 82 entries), `0x101d6ffb8` (compilation, 273), and `0x101d70a88` (sensitive data, 257). For this binary's constant section, virtual addresses equal file offsets plus `0x1000a8000` (`constant_bin` VA `0x101dc8000`, file offset `0x1d20000`). Two earlier byte reads made with a wrong conversion were discarded and are not cited here.

The new comment and URL processors reproduce the rules above, with focused behavior tests. Restoration currently replaces literal anchors with saved base URLs; the original also contains a suffix-aware regular-expression restoration path. Round trips covered by the tests pass, while malformed or model-altered suffix edge cases have not been established as equivalent. Mappings are intentionally in-memory rather than persisted to the original log path. The precise compilation-lock timeout value remains unresolved; the build subprocess timeout is independently confirmed as 3000 seconds.

This processor audit does not establish full large-file splitting parity. The original manager uses `calculate_token_length`, `tiktoken`/`o200k_base`, and language parser chunking. Exact tokenizer counts and chunk boundaries require separate evidence and validation. Manager evidence: `_analyze_and_chunk_code` at `0x100c2d4ac`, `ev_673dd1ff25ed4ccd335199dfa6b3ba25d5fe1cdd766d67f0835599c03db4713c`; `_validate_and_write` at `0x100c30824`, `ev_95a229105b58f9b1899db3c52112075cc1083a35b6e69c7943bd8472edcac8f9`. The current rebuilt tokenizer/chunker should be assessed in its own validation record rather than inferred from these processor tests.

## Validation

`OriginalProcessingRulesTests.swift` contains five behavior tests for quoted comment markers, opt-in leading headers, URL anchor order and reuse, Objective-C formatted URLs, Swift interpolation, unrecognized schemes, and unchanged ordinary strings. The tests were observed failing against no-op implementations before the processor implementation and subsequently passed.

Latest focused command:

```sh
rtk proxy swift test --package-path app --filter 'originalComment|originalURL'
```

Result on 2026-12-11: **5 tests passed**. A subsequent `rtk proxy swift test --package-path app` also passed **65 tests**. At that point SwiftPM warned that the parent's in-progress `Resources/o200k_base.tiktoken` was not yet declared as a resource. No real user project was modified and no provider request was made by these processor tests. Whole-project compilation integration and tokenizer changes are owned by the parent task and need final validation after their implementation is complete.
