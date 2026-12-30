PKG_CONFIG ?= pkg-config
CFLAGS ?= -O2 -Wall -Wextra
GTK_CFLAGS := $(shell $(PKG_CONFIG) --cflags gtk+-3.0 gtk-layer-shell-0 gio-unix-2.0 json-glib-1.0)
GTK_LIBS := $(shell $(PKG_CONFIG) --libs gtk+-3.0 gtk-layer-shell-0 gio-unix-2.0 json-glib-1.0)

picker: picker.c
	$(CC) $(CFLAGS) $(GTK_CFLAGS) -o $@ picker.c $(GTK_LIBS)

.PHONY: test
test: picker
	/usr/bin/python3 test_picker_c.py -v
