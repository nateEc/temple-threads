.PHONY: build test install uninstall

build:
	./scripts/build.sh

test:
	/usr/bin/python3 -m unittest discover -s tests -v
	@for script in scripts/*.sh; do /bin/bash -n "$$script" || exit 1; done

install:
	./scripts/install.sh

uninstall:
	./scripts/uninstall.sh
