TOOLS := inspect insert enrich audit trash
BINS := $(addprefix bin/journal-,$(TOOLS))

all: $(BINS)

bin/journal-%: tools/common.swift tools/%/main.swift
	@mkdir -p bin
	swiftc -O tools/common.swift tools/$*/main.swift -o $@

clean:
	rm -rf bin

.PHONY: all clean
