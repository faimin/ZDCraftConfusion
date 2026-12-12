# Swift naming alignment evidence

Reference: `reference/analysis-input/confution-inner.bin`, SHA-256
`969f10a67b5c8fddb5b5d3b59b4b38a7824a15a6a57c13de3f36d091230e884d`,
target `t_969f10a67b5c`. Reviewed December 11, 2026.

## Observed reference configuration

The serialized `SwiftObfuscatorManager._load_naming_strategies` constants contain
seven strategies, in the following order. The older three-strategy statement in
`MECHANICS.md` is incomplete.

| ID | Display name | Pattern |
| --- | --- | --- |
| `ios_standard` | iOS标准风格 | `domain_suffix` |
| `ios_descriptive` | iOS描述风格 | `adj_domain_suffix` |
| `professional` | 专业技术风格 | `tech_noun_suffix` |
| `mvvm_style` | MVVM架构风格 | `domain_mvvm` |
| `creative` | 创意风格 | `animal_suffix` |
| `mixed` | 混合风格 | `smart_mixed` |
| `simple` | 简洁风格 | `tech_suffix` |

The generator bodies, rather than descriptions such as `CoreDataProcessor`,
determine actual output. In particular, professional style chooses a noun OR a
suffix after the technical term; it does not always append three words.

## Reconstructed behavior

`SwiftNamingRules.generatedName(prefix:strategy:)` accepts the reference strategy
IDs and display names. An unknown ID resolves to mixed style, matching the
reference's lookup fallback. The prefix is concatenated unchanged, including an
empty prefix. Words normalized with the reference's Pascal style use the first
Unicode scalar uppercased and the remainder lowercased (`API` becomes `Api`).
Suffixes retain their existing internal capitalization (`ViewController`).

| Style | Behavior derived from the native implementation |
| --- | --- |
| Standard | Random business domain in Pascal style + random iOS suffix. Missing either list invokes the legacy noun/adjective combination described below. |
| Descriptive | Requires business domains. With a draw below 0.5 and a nonempty adjective list, concatenate a Pascal adjective and domain; append an iOS suffix when available and a further draw is below 0.7. Otherwise use standard style. |
| Professional | Choose one Pascal technical term; with a draw below 0.5 and nonempty nouns, append a Pascal noun. Otherwise append an iOS suffix, or literal `Handler` if that list is empty. Missing technical terms uses standard style. |
| MVVM | Pascal business domain + one of the six configured suffixes: `ViewModel`, `View`, `Model`, `UseCase`, `Repository`, `Coordinator`. The function also contains an eleven-suffix default used if its strategy configuration omits the list; the shipped strategy explicitly supplies six. |
| Creative | Uniform choice from animals concatenated with colors, in Pascal style; append an iOS suffix, or `Handler` if unavailable. An empty combined pool uses standard style. |
| Simple | Pascal technical term + one of `Helper Loader Saver Maker Builder Handler Fetcher Sender Parser Writer Reader Cleaner`. An empty technical-term list uses literal `Data`. |
| Mixed | Draw an integer from 1 through 100; use cumulative weights 35, 25, 15, 15, 7, 3 for standard, MVVM, descriptive, professional, simple, creative respectively. The MVVM interval actually takes random fallback because of the reference call-arity bug described below. |
| Random fallback | One character from `ABCDEFGHIJKLMNOPQRSTUVWXYZ`, followed by eight independent characters from Python's `ascii_letters` (`abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ`), then prepend the optional prefix. |

The two probability comparisons call native helper `0x101ce1bdc`.
Read-only `xcrun llvm-objdump --disassemble --start-address=0x101ce1bdc
--stop-address=0x101ce1d00` resolves this helper's symbol as
`_RICH_COMPARE_LT_NBOOL_OBJECT_FLOAT`, confirming strict less-than boundaries.

The standard-style unavailable-list path calls `_gen_simple_combined({})`.
With that empty configuration, its `word_lists` default is `[nouns, adjectives]`:
`0x100ca1478..0x100ca1490` loads globals `0x101d66c18` (`word_lists`),
`0x101d66c28` (`nouns`), and `0x101d66c50` (`adjectives`) and constructs a
two-item list. It filters out empty lists, chooses a word count from 2 through 3
capped to the number of available lists, samples lists without replacement,
chooses and Pascal-normalizes a word from each, then concatenates them. No
available list takes the nine-character ASCII fallback. The implementation
includes this concrete default legacy path.

### Mixed-style MVVM call bug (derived)

The mixed generator registers the bound `_gen_domain_mvvm` method, resolved via
global `0x101d67028`, with weight 25. At `0x100ca05c4` it calls the selected
function through `_CALL_FUNCTION_NO_ARGS`. The MVVM implementation loads two
parameters at `0x100c9d350` (`self` and `strategy_config`). Its factory
`_MAKE_FUNCTION_...function__22__gen_domain_mvvm` at `0x100c8ab68` sets positional
defaults (`x4`) and keyword defaults (`x5`) to zero before calling
`_Nuitka_Function_New` at `0x100c8abb4`. Thus the mixed call omits a required
argument. `_generate_by_pattern` catches the exception, returns Python `None`
(e.g. the load at `0x100c9a04c`), and `generate_random_name` takes its prefixed
random fallback. Direct `mvvm_style` passes its six-suffix strategy dictionary
and works normally. The Swift implementation preserves this observed native
call structure's derived outcome, rather than silently repairing it. This has
not been verified by executing the reference application.

## Built-in vocabulary

The exact lists are embedded in `SwiftNamingRules.WordLists.builtIn`, preserving
ordering and duplicates because duplicate entries affect selection probability.
The serialized eight-key dictionary begins at VA `0x102395ec1`; the strategy
dictionary begins around VA `0x1023973d3`. The constant section maps VA
`0x101dc8000` to file offset `30539776` (`0x1d20000`). The lists were decoded by
reading the dictionary's key order and each `L` list's count followed by its
NUL-terminated `a` ASCII entries, rather than searching for plausible words.

| List | Entry count | First / last |
| --- | ---: | --- |
| iOS suffixes | 83 | Controller / Profiler |
| Business domains | 111 | User / Quality |
| Nouns | 83 | manager / flyweight |
| Verbs | 85 | create / purge |
| Adjectives | 67 | smart / extensible |
| Technical terms | 80 | data / routine |
| Animals | 42 | tiger / serval |
| Colors | 38 | red / obsidian |

Examples of intentionally retained duplicates include `Repository` in iOS
suffixes, `Resource` and `Stream` in domains, and `stable` in adjectives.
Verbs are retained as original vocabulary although these seven concrete
patterns do not select them.

## Native evidence records

The successful eight-function batch from this review is
`ev_17f9f3db3c93d8e63fae96ce13bb43f52abbacd3793020a4c0c3fd9fdf072654`.
It covers every row below except standard style and capitalization, which have
separate retained evidence. A separate standard-style repeat request timed out
after 300 seconds; it did not supersede the existing record.

| Function | Address | Retained individual evidence |
| --- | --- | --- |
| `generate_random_name` | `0x100c98df0` | `ev_9e15077e5a5a004205f1059f125009e4b95abecb321df0ddfdf4daa9a1dcdd6b` |
| `_gen_domain_suffix` | `0x100c9a4b0` | `ev_977c3af6c8b393350af1816d04c2500d585b3b3acf7a86df9ab2df5326897c57` |
| `_gen_adj_domain_suffix` | `0x100c9b1cc` | `ev_bb62284652b47c7b5bec0b9f1828d8f2dfa7c23fb013a8d1f71d25808ddeec29` |
| `_gen_tech_noun_suffix` | `0x100c9c2f4` | `ev_718a5ead9b91d015a87d9263ff02023f50355c6d439fa4e74f76c16ad200d14a` |
| `_gen_domain_mvvm` | `0x100c9d31c` | `ev_4db6416bc820cf2235286e3f40d7302f2238671d9872c564006fac4a0b8f7f46` |
| `_gen_animal_suffix` | `0x100c9df3c` | `ev_39b4907acc74483734857db25e25ae4b84d3a29f1bf3f4693c88046e2f73a757` |
| `_gen_tech_suffix` | `0x100c9eb8c` | `ev_451180cba1b1d3ab332dc8a3dca8bb6991b125d825c48cb46d814536385dd82d` |
| `_gen_smart_mixed` | `0x100c9f7c4` | `ev_e354bdd5e1593dc661537f89c9f8d70fdb4069ae1d7dfb4638e6129e7b2c35c5` |
| `_apply_capitalization` | `0x100ca2e24` | `ev_2d859e0d639889fed4ad531385ac0ef308384b5a3a5894c6bd5fcbb4a0eeb216` |
| `_generate_fallback_name` | `0x100ca3c44` | `ev_178b6c1123baac5e98eed5488f2979944a09720ae4fb53c90e6c65c871dc21e3` |

These are register-level clean-room lifter reconstructions. The individual
records report Ghidra startup failure and approximate pseudocode; the batch
also marks pseudocode as inferred. Behavior above combines their native control
flow with decoded constants and the symbol confirmation, rather than claiming
Python source recovery or runtime differential testing.

The earlier prefix-only system-class statement in `MECHANICS.md` also needs
correction: the reference has exact-name exclusions and prefix/remainder
heuristics. Those rules live in the separately owned `SwiftRenameRules` change;
this naming-generator change does not redefine class eligibility.

## Integration and limits

`SwiftNamingRules.strategies` exposes ordered `id` / `displayName` values.
`generatedName` supports injected bounded-index and unit-interval random draws
so tests exercise every probability boundary without flaky statistical checks.
Production defaults use Swift randomness; a seed does not reproduce Python's
PRNG sequence. Selection probabilities and the derived mixed-style exception
path follow the recovered reference.

The original creates and loads editable word-list text files. The rebuild now
loads eight editable text files through `SwiftWordListStore`, supplies defaults
only for missing files, and feeds the resulting vocabulary into production mapping
generation. The folder is an optional persisted user choice; each generation
reloads it. Native instruction/constant evidence and limitations are recorded in
the 2026-12-11 startup/word-list section of `MECHANICS.md`. The reference's generic legacy
`_gen_simple_combined` configurations beyond the default fallback above and
arbitrary custom strategy configurations are outside the seven shipped strategy
API. Mapping uniqueness and persistence belong to
the caller, as in the original manager.

## Validation

`SwiftNamingRulesTests.swift` contains eleven deterministic behavior tests.
The initial run failed because the generator type was absent. Additional tests
failed against the initial implementation for the mixed MVVM interval and
unavailable-list fallback chains, then passed after the native-derived fixes.
The final normal-package focused run passed all eleven:

```sh
rtk proxy env CLANG_MODULE_CACHE_PATH=/Users/Zero_D_Saber/Documents/ZDCraftConfution/app/.build/ModuleCache SWIFTPM_MODULECACHE_OVERRIDE=/Users/Zero_D_Saber/Documents/ZDCraftConfution/app/.build/ModuleCache swift test --package-path app --cache-path app/.build/swift-cache --disable-sandbox --filter swiftNaming
```

Earlier intermediate package runs were blocked by concurrently written
`RefactorResponse` / `SourceChunker` tests; those compilation blockers were
resolved before the final focused run. Overall application integration and
full-suite verification remain with the coordinating task.
