PREFIX ?= /usr/local
DESTDIR ?=
LUA ?= lua5.4

.PHONY: all test lint install uninstall

all:

test:
	$(LUA) tests/run.lua

lint:
	luacheck why.lua tests/run.lua

install:
	install -D -m 0755 why.lua $(DESTDIR)$(PREFIX)/bin/why
	install -D -m 0644 why.1 $(DESTDIR)$(PREFIX)/share/man/man1/why.1

uninstall:
	rm -f $(DESTDIR)$(PREFIX)/bin/why $(DESTDIR)$(PREFIX)/share/man/man1/why.1
