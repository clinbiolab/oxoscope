CC ?= cc
PKG_CONFIG ?= pkg-config
GIT_VERSION := $(shell \
	version=unknown; \
	if [ "$$(git rev-parse --is-inside-work-tree 2>/dev/null)" = true ]; then \
		version=$$(git describe --tags --exact-match HEAD 2>/dev/null) || \
			version=$$(git rev-parse --verify HEAD 2>/dev/null | cut -c 1-7); \
		test -n "$$version" || version=unknown; \
		status=$$(git status --porcelain --untracked-files=normal 2>/dev/null) || version=unknown; \
		if [ -n "$$status" ]; then \
			version="$$version-dev"; \
		fi; \
	fi; \
	printf '%s' "$$version")

ifneq ($(strip $(HTSLIB)),)
HTSLIB_DIR := $(abspath $(HTSLIB))
HTSLIB_PACKAGE := htslib-uninstalled
HTSLIB_PKG_CONFIG = PKG_CONFIG_PATH="$(HTSLIB_DIR)$(if $(PKG_CONFIG_PATH),:$(PKG_CONFIG_PATH))" $(PKG_CONFIG)
HTSLIB_TREE_OK := $(shell \
	test -f "$(HTSLIB_DIR)/htslib-uninstalled.pc" && \
	test -f "$(HTSLIB_DIR)/htslib/hts.h" && \
	{ test -f "$(HTSLIB_DIR)/libhts.so" || test -f "$(HTSLIB_DIR)/libhts.dylib"; } && \
	$(HTSLIB_PKG_CONFIG) --exists $(HTSLIB_PACKAGE) 2>/dev/null && \
	test "$$($(HTSLIB_PKG_CONFIG) --variable=pcfiledir $(HTSLIB_PACKAGE) 2>/dev/null)" = \
	     "$(HTSLIB_DIR)" && \
	printf yes)
ifneq ($(HTSLIB_TREE_OK),yes)
$(error HTSLIB='$(HTSLIB)' is not a usable configured and built HTSlib tree)
endif
# Some uninstalled HTSlib metadata retains its configure-time placeholder.
HTSLIB_VERSION := $(shell \
	version=$$($(HTSLIB_PKG_CONFIG) --modversion $(HTSLIB_PACKAGE) 2>/dev/null); \
	if test -z "$$version" || printf '%s\n' "$$version" | grep -q '@'; then \
		version=$$(cut -d '"' -f 2 "$(HTSLIB_DIR)/version.h" 2>/dev/null); \
	fi; \
	printf '%s' "$$version")
else
HTSLIB_PACKAGE := htslib
HTSLIB_PKG_CONFIG = $(PKG_CONFIG)
HTSLIB_FOUND := $(shell $(HTSLIB_PKG_CONFIG) --exists $(HTSLIB_PACKAGE) 2>/dev/null && printf yes)
ifneq ($(HTSLIB_FOUND),yes)
$(error system HTSlib pkg-config metadata is unavailable)
endif
HTSLIB_VERSION := $(shell $(HTSLIB_PKG_CONFIG) --modversion $(HTSLIB_PACKAGE) 2>/dev/null)
endif

HTSLIB_VERSION_OK := $(shell \
	printf '%s\n' "$(HTSLIB_VERSION)" | \
	grep -Eq '^[0-9A-Za-z][0-9A-Za-z._+-]*$$' && printf yes)
ifneq ($(HTSLIB_VERSION_OK),yes)
$(error could not determine a valid HTSlib build version from $(HTSLIB_PACKAGE))
endif

HTSLIB_MINIMUM_OK := $(shell \
	version="$(HTSLIB_VERSION)"; major=$${version%%.*}; \
	rest=$${version#*.}; minor=$${rest%%.*}; minor=$${minor%%[!0-9]*}; \
	{ test "$$major" -gt 1 || \
	  { test "$$major" -eq 1 && test "$$minor" -ge 17; }; } 2>/dev/null && printf yes)
ifneq ($(HTSLIB_MINIMUM_OK),yes)
$(error HTSlib >= 1.17 is required; found $(HTSLIB_VERSION))
endif

HTSLIB_CPPFLAGS := $(shell $(HTSLIB_PKG_CONFIG) --cflags $(HTSLIB_PACKAGE))
ifneq ($(strip $(HTSLIB)),)
HTSLIB_CPPFLAGS := $(filter-out -I$(HTSLIB_DIR),$(HTSLIB_CPPFLAGS)) -isystem $(HTSLIB_DIR)
HTSLIB_CPPFLAGS += -fdebug-prefix-map=$(HTSLIB_DIR)=htslib
endif
CPPFLAGS += $(HTSLIB_CPPFLAGS)
CPPFLAGS += -DOXOSCOPE_VERSION=\"$(GIT_VERSION)\"
CPPFLAGS += -DOXOSCOPE_HTSLIB_VERSION=\"$(HTSLIB_VERSION)\"
CFLAGS ?= -O3 -g
CFLAGS += -std=c11 -Wall -Wextra -Wpedantic -Wconversion -Wshadow
LDLIBS += $(shell $(HTSLIB_PKG_CONFIG) --libs $(HTSLIB_PACKAGE))

.PHONY: all clean test test-integration sanitize FORCE

all: oxoscope

oxoscope: oxoscope.o
	$(CC) $(LDFLAGS) -o $@ $^ $(LDLIBS)

oxoscope.o: oxoscope.c FORCE
	$(CC) $(CPPFLAGS) $(CFLAGS) -c -o $@ $<

test: oxoscope
	sh ./tests/native.sh ./oxoscope
	./tests/version.sh
	bash ./tests/release.sh

# Optional: generated BAM/CRAM tests require samtools (used by CI/releases).
test-integration: oxoscope
	sh ./tests/run.sh ./oxoscope

oxoscope-sanitize: oxoscope.c FORCE
	$(CC) $(CPPFLAGS) -O1 -g -std=c11 -Wall -Wextra -Wpedantic \
		-Wconversion -Wshadow -fno-omit-frame-pointer \
		-fsanitize=address,undefined $(LDFLAGS) -fsanitize=address,undefined \
		-o $@ $< $(LDLIBS)

sanitize: oxoscope-sanitize
	ASAN_OPTIONS=detect_leaks=0:halt_on_error=1 \
	UBSAN_OPTIONS=halt_on_error=1 sh ./tests/native.sh ./oxoscope-sanitize

clean:
	rm -f oxoscope oxoscope-sanitize oxoscope.o

FORCE:
