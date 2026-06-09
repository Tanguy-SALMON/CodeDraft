# Vendored Tree-Sitter Grammars

All 23 tree-sitter grammar packages are vendored here as local Swift Package Manager
dependencies. Each directory is a full snapshot of the upstream package at the exact
commit resolved in `Package.resolved` at the time of vendoring. No remote fetches are
required to build the `Syntax` package.

To refresh grammars to new commits, run `Scripts/update-grammars.sh`.

## Manifest

| Grammar | Upstream URL | Commit | License | Date Vendored |
|---------|-------------|--------|---------|--------------|
| tree-sitter-bash | https://github.com/tree-sitter/tree-sitter-bash | a06c2e4415e9bc0346c6b86d401879ffb44058f7 | MIT | 2026-06-09 |
| tree-sitter-c | https://github.com/tree-sitter/tree-sitter-c | b780e47fc780ddc8da13afa35a3f4ed5c157823d | MIT | 2026-06-09 |
| tree-sitter-cpp | https://github.com/tree-sitter/tree-sitter-cpp | f41e1a044c8a84ea9fa8577fdd2eab92ec96de02 | MIT | 2026-06-09 |
| tree-sitter-c-sharp | https://github.com/tree-sitter/tree-sitter-c-sharp | cac6d5fb595f5811a076336682d5d595ac1c9e85 | MIT | 2026-06-09 |
| tree-sitter-css | https://github.com/1024jp/tree-sitter-css | c094c8650aebcb653b51152f6cc13853b8db1a6f | MIT | 2026-06-09 |
| tree-sitter-go | https://github.com/tree-sitter/tree-sitter-go | 1547678a9da59885853f5f5cc8a99cc203fa2e2c | MIT | 2026-06-09 |
| tree-sitter-html | https://github.com/tree-sitter/tree-sitter-html | 5a5ca8551a179998360b4a4ca2c0f366a35acc03 | MIT | 2026-06-09 |
| tree-sitter-java | https://github.com/tree-sitter/tree-sitter-java | 94703d5a6bed02b98e438d7cad1136c01a60ba2c | MIT | 2026-06-09 |
| tree-sitter-javascript | https://github.com/1024jp/tree-sitter-javascript | 0f459c8e007c8ab6488577e0877ee27df0ddcdfc | MIT | 2026-06-09 |
| tree-sitter-kotlin | https://github.com/fwcd/tree-sitter-kotlin | e1a2d5ad1f61f5740677183cd4125bb071cd2f30 | MIT | 2026-06-09 |
| tree-sitter-latex | https://github.com/1024jp/tree-sitter-latex | e27d10e475cb091fb15df58a0d055ff6464e6024 | MIT | 2026-06-09 |
| tree-sitter-lua | https://github.com/1024jp/tree-sitter-lua | 2dd49fe55355fadbf6be2f733b4957646bb96fe6 | MIT | 2026-06-09 |
| tree-sitter-make | https://github.com/tree-sitter-grammars/tree-sitter-make | 5e9e8f8ff3387b0edcaa90f46ddf3629f4cfeb1d | MIT | 2026-06-09 |
| tree-sitter-markdown | https://github.com/tree-sitter-grammars/tree-sitter-markdown | f969cd3ae3f9fbd4e43205431d0ae286014c05b5 | MIT | 2026-06-09 |
| tree-sitter-php | https://github.com/tree-sitter/tree-sitter-php | 5b5627faaa290d89eb3d01b9bf47c3bb9e797dea | MIT | 2026-06-09 |
| tree-sitter-python | https://github.com/1024jp/tree-sitter-python | 42b752e6e26c901f39e96fb0163bbdd4a36058a4 | MIT | 2026-06-09 |
| tree-sitter-ruby | https://github.com/tree-sitter/tree-sitter-ruby | 71bd32fb7607035768799732addba884a37a6210 | MIT | 2026-06-09 |
| tree-sitter-rust | https://github.com/tree-sitter/tree-sitter-rust | 77a3747266f4d621d0757825e6b11edcbf991ca5 | MIT | 2026-06-09 |
| tree-sitter-scala | https://github.com/tree-sitter/tree-sitter-scala | 38950b525c9dfc44c8b60d44bdd6e54217286ca8 | MIT | 2026-06-09 |
| tree-sitter-sql | https://github.com/DerekStride/tree-sitter-sql | 851e9cb257ba7c66cc8c14214a31c44d2f1e954e | MIT | 2026-06-09 |
| tree-sitter-swift | https://github.com/alex-pinkus/tree-sitter-swift | 31d17fe7e818a2048c808b5c6fdc2dc792f4f5b5 | MIT | 2026-06-09 |
| tree-sitter-typescript | https://github.com/tree-sitter/tree-sitter-typescript | f975a621f4e7f532fe322e13c4f79495e0a7b2e7 | MIT | 2026-06-09 |

## Notes

- **css, javascript, latex, lua, python** — forked by 1024jp (`swiftPackage` branch) to add Swift PM support with pre-generated `parser.c` and a `Package.swift`. Vendored at the branch-tip commit recorded in `Package.resolved`.
- **sql** — from DerekStride (`gh-pages` branch). Vendored at the branch-tip commit recorded in `Package.resolved`.
- **swift** — from alex-pinkus (`with-generated-files` branch) which includes the pre-generated `parser.c`/`scanner.c`. Vendored at the branch-tip commit.
- All grammars are MIT licensed; each `LICENSE` file is included in the vendored directory.
