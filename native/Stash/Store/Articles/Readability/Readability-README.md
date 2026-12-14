# Readability

`Readability.js` is Mozilla's Readability 0.6.0 (npm `@mozilla/readability`, unchanged;
SHA-256 `34dcab3d0832d0019f02990eed6b6124e029e8c32b9f0c6f2550544ff8dff174`), under the Apache
License 2.0 in `Readability-LICENSE.md`. Stash runs it inside a hidden web view to pull the article out of
a saved page (`ArticleExtractor.swift`).

`packages/readabilityjs` in this repository is Omnivore's fork, which needs Node modules
(axios, cld) and runs asynchronously, so it isn't used here.
