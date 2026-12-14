# Vendored Harper 3.4.0

harper-core 3.4.0 is not published on crates.io (the latest there is 3.2.0). These crates are copied from the
3.4.0 upstream checkout used in spike S1: harper-core, harper-brill, harper-thesaurus, harper-context-ranker and
harper-pos-utils (benches, examples and tests removed; `[[bench]]` entries stripped from harper-core's Cargo.toml).
Apache-2.0, see LICENSE-harper. When 3.4.x is published, replace the path dependency with `harper-core = "=3.4.0"`.

## Local patches (Simple)

Both are in `harper-core/src/spell/`. Re-apply them when upgrading.

1. `mod.rs`, `spelling_candidates`: the edit distance widens from 2 up to 3 (upstream: 4).
   - Building the distance-4 Levenshtein automaton takes ~0.73 s (M3, release), far more on a phone.
   - It is only needed for words with no dictionary word within 3 edits.
   - Those words are still flagged, without suggestions.
2. `fst_dictionary.rs`, `AUTOMATON_BUILDERS`: one `RwLock`-guarded collection shared by all threads, instead of a `thread_local!` collection.
   - Upstream builds the builders again on every thread that lints.
   - Swift actors and dispatch queues move work between threads, so the cost recurred: ~11 ms for distance 3, and for distance 4 the ~0.73 s above.

Measured with the harper-bridge checker, 2026-12-13:

| Step | Before | After |
|---|---|---|
| Warm-up lint | 764 ms | 23 ms |
| First lint on a new thread | 16 ms | 3.6 ms |
