CC ?= cc
CPPFLAGS += $(shell pkg-config --cflags htslib)
CFLAGS ?= -O3 -g
CFLAGS += -std=c11 -Wall -Wextra -Wpedantic -Wconversion -Wshadow
LDLIBS += $(shell pkg-config --libs htslib)

.PHONY: all clean test sanitize

all: oxoscope

oxoscope: oxoscope.o
	$(CC) $(LDFLAGS) -o $@ $^ $(LDLIBS)

oxoscope.o: oxoscope.c
	$(CC) $(CPPFLAGS) $(CFLAGS) -c -o $@ $<

test: oxoscope
	./tests/run.sh ./oxoscope

oxoscope-sanitize: oxoscope.c
	$(CC) $(CPPFLAGS) -O1 -g -std=c11 -Wall -Wextra -Wpedantic \
		-Wconversion -Wshadow -fno-omit-frame-pointer \
		-fsanitize=address,undefined $(LDFLAGS) -fsanitize=address,undefined \
		-o $@ $< $(LDLIBS)

sanitize: oxoscope-sanitize
	ASAN_OPTIONS=detect_leaks=0:halt_on_error=1 \
	UBSAN_OPTIONS=halt_on_error=1 ./tests/run.sh ./oxoscope-sanitize

clean:
	rm -f oxoscope oxoscope-sanitize oxoscope.o
