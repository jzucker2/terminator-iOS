# Run `make help` for the list.
PROJECT     := Terminator.xcodeproj
SCHEME      := Terminator
KIT         := Packages/TerminatorKit
DERIVED     := build/DerivedData
DESTINATION ?= $(shell scripts/simulator-destination.sh)
XCODEBUILD  := xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination '$(DESTINATION)' -derivedDataPath $(DERIVED)

.DEFAULT_GOAL := help
.PHONY: help bootstrap project open build lint lint-fix test-kit test-unit test-ui test check bump release-notes clean

help: ## Show this list
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'

bootstrap: ## Install the tools (XcodeGen, SwiftLint) and generate the project
	brew bundle --file=Brewfile
	$(MAKE) project

project: ## Generate Terminator.xcodeproj from project.yml
	xcodegen generate --quiet

open: project ## Generate the project and open it in Xcode
	open $(PROJECT)

build: project ## Build the app for the simulator
	$(XCODEBUILD) build -quiet

lint: ## SwiftLint, warnings as errors (as CI runs it)
	swiftlint lint --strict --quiet

lint-fix: ## Fix what SwiftLint can fix by itself
	swiftlint lint --fix --quiet

test-kit: ## TerminatorKit's unit tests (fast; runs on the Mac, no simulator)
	swift test --package-path $(KIT)

test-unit: project ## The app's unit tests on the simulator
	$(XCODEBUILD) test -only-testing:TerminatorTests -quiet

test-ui: project ## The UI tests on the simulator (against the built-in fake server)
	$(XCODEBUILD) test -only-testing:TerminatorUITests -quiet

test: project ## Every test: the package's, then the app's unit and UI tests
	swift test --package-path $(KIT)
	$(XCODEBUILD) test -quiet

check: lint test ## Lint and every test: run before you push

bump: ## Raise the version and build number: make bump part=patch|minor|major (or version=1.2.3)
	@scripts/bump-version.sh $(if $(version),$(version),$(part))

release-notes: ## Check the version, and print the notes the next release would get
	@GITHUB_OUTPUT=/dev/null scripts/prepare-release.sh && cat release-notes.md && rm release-notes.md

clean: ## Remove build output and the generated project
	rm -rf build $(PROJECT) $(KIT)/.build
