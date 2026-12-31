.PHONY: build test install uninstall

build:
	./scripts/build.sh

test:
	/usr/bin/python3 -m unittest discover -s tests -v
	@for script in scripts/*.sh; do /bin/bash -n "$$script" || exit 1; done
	@mkdir -p build
	xcrun --sdk macosx swiftc Theme.swift CodexAppearance.swift SideChats.swift UnreadState.swift Monitoring.swift WatchList.swift tests/CodexAppearanceTests.swift -o build/AppearanceTests
	build/AppearanceTests
	xcrun --sdk macosx swiftc UnreadState.swift Monitoring.swift WatchList.swift tests/UnreadStateTests.swift -o build/UnreadStateTests
	build/UnreadStateTests
	xcrun --sdk macosx swiftc WatchList.swift tests/WatchListTests.swift -o build/WatchListTests
	build/WatchListTests
	xcrun --sdk macosx swiftc MenuWindow.swift tests/MenuWindowTests.swift -o build/MenuWindowTests
	build/MenuWindowTests
	xcrun --sdk macosx swift tests/DashboardTests.swift

install:
	./scripts/install.sh

uninstall:
	./scripts/uninstall.sh
