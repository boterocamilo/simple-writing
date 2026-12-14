# Third-party notices

Simple is MIT-licensed (see `LICENSE`). It includes or bundles the following.

| Component | Licence | Source |
|---|---|---|
| Nogrammerly, the fork this project starts from. Copyright (c) 2026 Gaurabh Chakraborty. | MIT | https://github.com/gaurabh-pei/nogrammerly |
| Harper / `harper-ls` 3.2.0, bundled unmodified as a helper process. Copyright Automattic and the Harper contributors. Attribution is in `Vendor/harper-ls/NOTICE`, and the licence text is in `Vendor/harper-ls/LICENSE`. | Apache-2.0 | https://github.com/Automattic/harper |
| Bergamot Translator (`@browsermt/bergamot-translator` v0.4.9), bundled unmodified as WASM in `Packages/BergamotKit/Sources/BergamotResources/engine`. Copyright Mozilla and contributors. | MPL-2.0 | https://github.com/browsermt/bergamot-translator |
| Marian-NMT, compiled into the Bergamot engine. Copyright Marcin Junczys-Dowmunt, the University of Edinburgh, Adam Mickiewicz University. | MIT | https://github.com/marian-nmt/marian |
| intgemm / gemmology, compiled into the Bergamot engine. Copyright University of Edinburgh and others. | MIT | https://github.com/kpu/intgemm |
| SentencePiece, compiled into the Bergamot engine. Copyright Google. | Apache-2.0 | https://github.com/google/sentencepiece |
| Also compiled into the Bergamot WASM: yaml-cpp, spdlog, phf, cnpy, ONNX.js (MIT); fmt, Pathie, Darts-clone (BSD-2-Clause); CLI11, half_float, Protocol Buffers lite, PCRE2 10.39 (BSD-3-Clause); ssplit-cpp, Abseil (Apache-2.0); Eigen (MPL-2.0). | as listed | see `Packages/BergamotKit/Sources/BergamotLicenses/NOTICES.txt` |
| Firefox Translations models, downloaded on demand and never bundled. Copyright Mozilla and contributors. | MPL-2.0 | https://github.com/mozilla/firefox-translations-models |

The full licence texts and copyright lines for the Bergamot components are in `Packages/BergamotKit/Sources/BergamotLicenses/NOTICES.txt`, which apps show through `BergamotLicenses.notices`. The MPL-2.0 text also sits beside the engine files, in `LICENSE-MPL-2.0.txt`.

The Harper binary is not committed. `script/fetch_harper_ls.sh` downloads the pinned release and checks its sha256 (see `Vendor/harper-ls/harper-ls.pin`).

## Harper in-process (harper-core 3.4.0, `rust/harper-bridge`)

The iOS keyboard and `HarperKit` link `harper-core` 3.4.0 in-process through `rust/harper-bridge`, a hand-written C ABI built into `Vendor/HarperBridge/HarperBridge.xcframework` by `scripts/build-harper-xcframework.sh`. Harper is copyright Automattic and the Harper contributors, Apache-2.0 (licence text in `rust/vendor/LICENSE-harper`). 3.4.0 is not on crates.io, so `rust/vendor/` holds the sources of harper-core, harper-brill, harper-thesaurus, harper-context-ranker and harper-pos-utils (see `rust/vendor/README.md`). `rust/harper-bridge` itself is Apache-2.0.

Licences of the Rust crates that `cargo tree --target aarch64-apple-ios -e normal,build` lists for the bridge (taken from each crate's `license` field in its manifest; 2026-12-13, 214 crates):

| Licence | Crates (count) |
|---|---|
| Apache-2.0 | harper-bridge, harper-brill, harper-context-ranker, harper-core, harper-pos-utils, harper-thesaurus, is-macro, zopfli (9) |
| MIT | blanket, bincode, boxcar, levenshtein_automata, lru, ordered-float, pulldown-cmark, rmp, ruzstd, strum, zip and 34 more (45) |
| MIT OR Apache-2.0 (also written "MIT/Apache-2.0", "Apache-2.0 OR MIT") | ammonia, burn, clap, rayon, regex, serde, syn, thiserror and about 140 more (about 165) |
| Unicode-3.0 | the `icu_*` crates and their helpers (25) |
| Unlicense OR MIT | aho-corasick, memchr, fst, same-file, walkdir (6) |
| Zlib, Zlib OR Apache-2.0 OR MIT | foldhash, zlib-rs, bytemuck and others (6) |
| BSD-3-Clause, BSD-2-Clause | zstd, zstd-safe, zstd-sys, zerocopy (6) |
| MPL-2.0 | colored 3.1.1, cssparser 0.38.0, dtoa-short 0.3.5 (3). Source: https://crates.io/crates/colored, https://crates.io/crates/cssparser, https://crates.io/crates/dtoa-short |
| CC0-1.0, 0BSD OR MIT OR Apache-2.0 | tiny-keccak, adler2 |

Unverified: these licences come from crate manifests only. The full licence texts and copyright lines of the non-Apache crates are not yet bundled, and it is not confirmed which of the 214 crates survive linking (the `burn` and `html5ever` families look like training-time or sanitiser dependencies of harper-core). Generate the complete, per-crate notice file with `cargo about` before a release, as `docs/PLAN.md` describes.
