# CodeDraft (CoreNG) — dev shortcuts.
#   make run        fast: swift run TextCore (no bundle, no sign)
#   make debug      debug .app, signed + launched
#   make app        release .app, signed + launched
#   make install    release .app → /Applications, launched
#   make test       swift test (whole package)
#   make features   swift test --filter FeaturesTests
#   make notarize   release .app, Developer-ID signed + notarized + stapled
#   make zip        release .app + CodeDraft.zip
#   make clean      remove build artifacts + CodeDraft.app
.PHONY: run debug app install test features notarize zip clean

PKG := Editor

run:
	@swift run --package-path $(PKG) TextCore

debug:
	@./build.sh --debug

app:
	@./build.sh --release

install:
	@./build.sh --release --install

test:
	@swift test --package-path $(PKG)

features:
	@swift test --package-path $(PKG) --filter FeaturesTests

notarize:
	@./build.sh --release --notarize

zip:
	@./build.sh --release --zip

clean:
	@rm -rf $(PKG)/.build CodeDraft.app CodeDraft.zip CodeDraft-notarize.zip
	@echo "cleaned"
