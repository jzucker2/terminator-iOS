# Run `make help` for the list.
PROJECT     := Terminator.xcodeproj
SCHEME      := Terminator
KIT         := Packages/TerminatorKit
DERIVED     := build/DerivedData
DESTINATION ?= $(shell scripts/simulator-destination.sh)
# `=`, not `:=`: worked out only when used, so make bump or secrets-check (and CI's Linux jobs)
# don't look for a simulator.
# SwiftLint and XcodeGen at the versions CI pins (scripts/install-tools.sh), from make bootstrap,
# ahead of any others on PATH.
TOOLS       := $(CURDIR)/.tools
export PATH := $(TOOLS)/swiftlint:$(TOOLS)/xcodegen/bin:$(PATH)
# The UI tests run on one simulator, as CI runs them. PARALLEL=1 runs them on two clones at once,
# a class at a time: faster on a Mac with cores to spare, slower on CI's runner.
PARALLEL_UI = $(if $(PARALLEL),-parallel-testing-enabled YES -parallel-testing-worker-count 2)
# CI runs the app's tests on three runners at once, as `make test-shard SHARD=1`, `2` and `3`.
# Shards 1 and 2 are these UI test classes; shard 3 is everything else (the unit tests and the
# other UI classes), so a new class runs in shard 3 without being listed. Keep the three about
# even in time (docs/testing.md); a class listed that doesn't exist, or listed twice, fails the run.
SHARD_1_CLASSES := SettingsUITests HomeUITests ProfileUITests
SHARD_2_CLASSES := LoginUITests PreferencesUITests InjuryUITests QuietDayUITests ExerciseUITests
SHARD_LISTED    = $(SHARD_1_CLASSES) $(SHARD_2_CLASSES)
SHARD_ARGS = $(strip \
	$(if $(filter 1,$(SHARD)),$(SHARD_1_CLASSES:%=-only-testing:TerminatorUITests/%)) \
	$(if $(filter 2,$(SHARD)),$(SHARD_2_CLASSES:%=-only-testing:TerminatorUITests/%)) \
	$(if $(filter 3,$(SHARD)),$(SHARD_LISTED:%=-skip-testing:TerminatorUITests/%)))
# CI keeps xcodebuild's full log and a result bundle, and builds unsigned: QUIET= RESULT=path
# XCODEBUILD_FLAGS='CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO' (no index: nothing reads it).
QUIET       ?= -quiet
XCODEBUILD  = xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination '$(DESTINATION)' -derivedDataPath $(DERIVED) \
	$(XCODEBUILD_FLAGS)
# Only the command that tests writes the result bundle (a second one at the same path fails).
RESULT_ARG  = $(if $(RESULT),-resultBundlePath $(RESULT))
# A shard always keeps its results, since its checks read them.
SHARD_RESULT = $(or $(RESULT),build/Shard-$(SHARD).xcresult)
APP_PRODUCT = $(DERIVED)/Build/Products/Debug-iphonesimulator/Terminator.app

.DEFAULT_GOAL := help
.PHONY: help bootstrap tools project open build lint lint-fix secrets-check test-kit test-unit screenshots test-ui test-shard test check bump release-notes clean

GITLEAKS_IMAGE ?= ghcr.io/gitleaks/gitleaks:v8.30.1
# Colour off for gitleaks' git: colour codes in its diffs make it see no files and pass.
GITLEAKS = docker run --rm -e GIT_CONFIG_COUNT=2 -e GIT_CONFIG_KEY_0=color.ui \
	-e GIT_CONFIG_VALUE_0=never -e GIT_CONFIG_KEY_1=color.diff -e GIT_CONFIG_VALUE_1=never \
	-v "$(CURDIR):/repo:ro" -w /repo $(GITLEAKS_IMAGE)
GITLEAKS_ARGS = --redact --no-banner --log-level warn --config .gitleaks.toml \
	--gitleaks-ignore-path .gitleaksignore

help: ## Show this list
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'

bootstrap: tools ## Install the tools, turn on the git hooks (no commits to master; secret scan), generate the project
	brew bundle --file=Brewfile
	git config core.hooksPath .githooks
	$(MAKE) project

tools: ## Install SwiftLint and XcodeGen at the versions CI pins, into .tools
	@scripts/install-tools.sh $(TOOLS) >/dev/null
	@echo "SwiftLint $$(swiftlint version), XcodeGen $$(xcodegen --version | sed 's/Version: //')"

project: ## Generate Terminator.xcodeproj from project.yml
	xcodegen generate --quiet

open: project ## Generate the project and open it in Xcode
	open $(PROJECT)

build: project ## Build the app for the simulator
	$(XCODEBUILD) build $(QUIET)

lint: ## SwiftLint, warnings as errors (as CI runs it)
	swiftlint lint --strict --quiet

lint-fix: ## Fix what SwiftLint can fix by itself
	swiftlint lint --fix --quiet

secrets-check: ## Scan every commit for secrets with gitleaks (needs Docker; CI runs it)
	$(GITLEAKS) git $(GITLEAKS_ARGS) /repo

# The docs site, with Sphinx from docs/uv.lock (needs uv). Warnings fail, as in CI: a broken
# link between pages or a heading level skipped.
.PHONY: docs docs-open docs-linkcheck docs-secrets-check
docs: ## Build the docs site into docs/_build/html (needs uv)
	cd docs && uv run --locked sphinx-build -W --keep-going -q -b html . _build/html

docs-open: docs ## Build the docs site and open it
	open docs/_build/html/index.html

docs-linkcheck: ## Check the docs' links to other sites
	cd docs && uv run --locked sphinx-build -q -b linkcheck . _build/linkcheck

docs-secrets-check: ## Scan the built docs site for secrets before it's published (after make docs)
	@test -d docs/_build/html || { echo "Run make docs first."; exit 1; }
	$(GITLEAKS) dir $(GITLEAKS_ARGS) /repo/docs/_build/html

test-kit: ## TerminatorKit's unit tests (fast; runs on the Mac, no simulator)
	swift test --package-path $(KIT)

test-unit: project ## The app's unit tests on the simulator
	$(XCODEBUILD) test -only-testing:TerminatorTests $(RESULT_ARG) $(QUIET)

screenshots: project ## The docs' screenshots into docs/images, from the simulator with the fake server's data
	scripts/screenshots.sh

test-ui: project ## The UI tests on the simulator (PARALLEL=1: two at once), against the built-in fake server
	$(XCODEBUILD) test -only-testing:TerminatorUITests $(PARALLEL_UI) $(RESULT_ARG) $(QUIET)

test-shard: project ## A third of the app's tests, as one of CI's three runners runs them: make test-shard SHARD=1|2|3
	@case "$(SHARD)" in 1|2|3) ;; *) echo "SHARD must be 1, 2 or 3" >&2; exit 2;; esac
	@for class in $(SHARD_LISTED); do \
		grep -q "class $$class: UITestCase" AppUITests/*.swift || { echo "The shard lists name $$class, which isn't a UI test class" >&2; exit 1; }; \
	done
	@dupes=$$(printf '%s\n' $(SHARD_LISTED) | sort | uniq -d); \
		[ -z "$$dupes" ] || { echo "Listed in both SHARD_1_CLASSES and SHARD_2_CLASSES: $$dupes" >&2; exit 1; }
	@# Built, then the simulator warmed up by launching the app until a launch is quick, then
	@# tested: on a fresh CI runner the first launch can outlast XCTest's launch timeout.
	$(XCODEBUILD) build-for-testing $(SHARD_ARGS) $(QUIET)
	scripts/warm-up-simulator.sh '$(DESTINATION)' $(APP_PRODUCT)
	@# A test that failed only because the simulator didn't launch the app runs once more;
	@# any other failure fails the shard (scripts/retry-launch-failures.sh; AGENTS.md says why).
	@case '$(SHARD_RESULT)' in *.xcresult) rm -rf '$(SHARD_RESULT)';; esac
	scripts/retry-launch-failures.sh '$(SHARD_RESULT)' $(XCODEBUILD) test-without-building $(SHARD_ARGS) $(QUIET)
	@# A shard that ran nothing (a filter matching no tests) would pass: fail it instead.
	@count=$$(xcrun xcresulttool get test-results summary --path '$(SHARD_RESULT)' | python3 -c 'import json,sys; print(json.load(sys.stdin)["totalTestCount"])'); \
		echo "Shard $(SHARD) ran $$count tests"; \
		[ "$$count" -gt 0 ] || { echo "Shard $(SHARD) ran no tests" >&2; exit 1; }

test: project ## Every test: the package's, then the app's unit and UI tests
	swift test --package-path $(KIT)
	$(XCODEBUILD) test $(RESULT_ARG) $(QUIET)

check: lint test ## Lint and every test: run before you push

bump: ## Raise the version and build number: make bump part=patch|minor|major (or version=1.2.3)
	@scripts/bump-version.sh $(if $(version),$(version),$(part))

release-notes: ## Check the version, and print the notes the next release would get
	@GITHUB_OUTPUT=/dev/null scripts/prepare-release.sh && cat release-notes.md && rm release-notes.md

clean: ## Remove build output and the generated project
	rm -rf build $(PROJECT) $(KIT)/.build
