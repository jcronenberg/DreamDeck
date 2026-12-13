GODOT_EXECUTABLE := $(shell command -v godot4 2>/dev/null || command -v godot 2>/dev/null)
ifdef GODOT_EXECUTABLE
	GODOT_VERSION := $(shell $(GODOT_EXECUTABLE) --version 2>/dev/null | cut -d'.' -f1)
endif

DESTDIR ?=
PREFIX ?= /usr/local

bindir ?= $(PREFIX)/bin/
icondir ?= $(PREFIX)/share/icons/hicolor/256x256/apps/
applicationsdir ?= $(PREFIX)/share/applications/
builddir = bin
appname = dreamdeck
linuxbinary = dreamdeck
windowsbinary = dreamdeck.exe
iconfile = dreamdeck.png
desktopfile = dreamdeck.desktop

.PHONY: all windows linux _check-godot _check-godot-version clean install uninstall linux-dist godot-import install-flatpak

# One after the other, as both exports use the same import cache.
all:
	$(MAKE) linux
	$(MAKE) windows

linux: _check-godot godot-import
	@$(GODOT_EXECUTABLE) --headless --export-release "Linux"

windows: _check-godot godot-import
	@$(GODOT_EXECUTABLE) --headless --export-release "Windows Desktop"

linux-dist: linux
	tar zcvf $(builddir)/$(appname).tar.gz -C $(builddir) $(linuxbinary)

godot-import:
	@$(GODOT_EXECUTABLE) --headless --import || true

clean:
	rm -f $(builddir)/$(linuxbinary)
	rm -f $(builddir)/$(windowsbinary)
	rm -f $(builddir)/$(appname).tar.gz

install:
	install -Dm 755 $(builddir)/$(linuxbinary) $(DESTDIR)$(bindir)$(linuxbinary)
	install -Dm 644 resources/icons/$(iconfile) $(DESTDIR)$(icondir)$(iconfile)
	mkdir -p $(DESTDIR)$(applicationsdir)
	sed "s|@PREFIX@|$(PREFIX)|g" dist/$(desktopfile).in > $(DESTDIR)$(applicationsdir)$(desktopfile)

install-flatpak:
	install -Dm 755 $(builddir)/$(linuxbinary) $(DESTDIR)$(bindir)$(linuxbinary)
	install -Dm 644 resources/icons/$(iconfile) $(DESTDIR)$(icondir)$(iconfile)
	mkdir -p $(DESTDIR)$(applicationsdir)
	sed "s|@PREFIX@|$(PREFIX)|g" dist/$(desktopfile).in > $(DESTDIR)$(applicationsdir)dev.jcronenberg.DreamDeck.desktop
	install -Dm 644 dreamdeck.pck $(DESTDIR)$(bindir)dreamdeck.pck

uninstall:
	rm -f $(DESTDIR)$(bindir)$(linuxbinary)
	rm -f $(DESTDIR)$(icondir)$(iconfile)
	rm -f $(DESTDIR)$(applicationsdir)$(desktopfile)

_check-godot:
ifndef GODOT_EXECUTABLE
	$(error "Godot executable not found. Please make sure Godot4 is installed and in your system PATH.")
endif
	@$(MAKE) _check-godot-version

_check-godot-version:
ifneq "$(GODOT_VERSION)" "4"
	$(error "Found Godot version: $(GODOT_VERSION), but a version starting with 4 is required.")
endif
