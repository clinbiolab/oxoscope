CC ?= cc
GIT_VERSION := $(shell \
	version=$$(git rev-parse --short=7 HEAD 2>/dev/null) || version=unknown; \
	if [ "$$version" != unknown ]; then \
		status=$$(git status --porcelain --untracked-files=no 2>/dev/null) || version=unknown; \
		if [ "$$version" != unknown ] && [ -n "$$status" ]; then \
			version="$$version-dev"; \
		fi; \
	fi; \
	printf '%s' "$$version")
CPPFLAGS += $(shell pkg-config --cflags htslib)
CPPFLAGS += -DOXOSCOPE_VERSION=\"$(GIT_VERSION)\"
CFLAGS ?= -O3 -g
CFLAGS += -std=c11 -Wall -Wextra -Wpedantic -Wconversion -Wshadow
LDLIBS += $(shell pkg-config --libs htslib)

.PHONY: all clean test sanitize FORCE

all: oxoscope

oxoscope: oxoscope.o
	$(CC) $(LDFLAGS) -o $@ $^ $(LDLIBS)

oxoscope.o: oxoscope.c FORCE
	$(CC) $(CPPFLAGS) $(CFLAGS) -c -o $@ $<

test: oxoscope
	./tests/run.sh ./oxoscope
	./tests/version.sh

oxoscope-sanitize: oxoscope.c FORCE
	$(CC) $(CPPFLAGS) -O1 -g -std=c11 -Wall -Wextra -Wpedantic \
		-Wconversion -Wshadow -fno-omit-frame-pointer \
		-fsanitize=address,undefined $(LDFLAGS) -fsanitize=address,undefined \
		-o $@ $< $(LDLIBS)

sanitize: oxoscope-sanitize
	ASAN_OPTIONS=detect_leaks=0:halt_on_error=1 \
	UBSAN_OPTIONS=halt_on_error=1 ./tests/run.sh ./oxoscope-sanitize

clean:
	rm -f oxoscope oxoscope-sanitize oxoscope.o

FORCE:
