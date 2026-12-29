.PHONY: build test install uninstall

build:
	./scripts/build.sh

test:
	/usr/bin/python3 -m unittest discover -s tests -v
	@for script in scripts/*.sh; do /bin/bash -n "$$script" || exit 1; done
	@mkdir -p build
	xcrun --sdk macosx swiftc Theme.swift CodexAppearance.swift SideChats.swift UnreadState.swift tests/CodexAppearanceTests.swift -o build/AppearanceTests
	build/AppearanceTests
	xcrun --sdk macosx swiftc UnreadState.swift tests/UnreadStateTests.swift -o build/UnreadStateTests
	build/UnreadStateTests

install:
	./scripts/install.sh

uninstall:
	./scripts/uninstall.sh
