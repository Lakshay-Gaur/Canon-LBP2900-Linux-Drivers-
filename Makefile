CC ?= cc
PREFIX ?= /usr
FILTERDIR ?= $(PREFIX)/lib/cups/filter
PPDDIR ?= $(PREFIX)/share/ppd/canon
CUPS_CONFIG ?= cups-config

CFLAGS ?= -O2 -pipe
CFLAGS += -std=gnu99 -Wall -Wextra -Wno-unused-parameter -D_GNU_SOURCE -fno-strict-aliasing
CFLAGS += $(shell $(CUPS_CONFIG) --cflags)
LDFLAGS += $(shell $(CUPS_CONFIG) --ldflags)
LDLIBS += $(shell $(CUPS_CONFIG) --image --libs)

SRC = src/rastertocapt.c \
      src/capt-command.c \
      src/capt-status.c \
      src/generic-ops.c \
      src/printer.c \
      src/paper.c \
      src/hiscoa-common.c \
      src/hiscoa-compress.c \
      src/prn_lbp2900.c

OBJ = $(SRC:.c=.o)

all: rastertocapt

rastertocapt: $(OBJ)
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ $(OBJ) $(LDLIBS)

src/%.o: src/%.c
	$(CC) $(CFLAGS) -c -o $@ $<

clean:
	rm -f $(OBJ) rastertocapt

install: all
	install -d $(DESTDIR)$(FILTERDIR)
	install -m 0755 rastertocapt $(DESTDIR)$(FILTERDIR)/rastertocapt
	install -d $(DESTDIR)$(PPDDIR)
	install -m 0644 ppd/Canon-LBP2900.ppd $(DESTDIR)$(PPDDIR)/Canon-LBP2900.ppd

.PHONY: all clean install
