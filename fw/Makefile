CROSS   ?= riscv64-unknown-elf-
CC      := $(CROSS)gcc
OBJCOPY := $(CROSS)objcopy
CFLAGS  ?= -march=rv32i_zicsr -mabi=ilp32 -Os -ffreestanding -nostdlib -Wall -Wextra

all: build/har.elf build/har.hex

build/har.elf: crt0.S har.c link.ld
	mkdir -p build
	$(CC) $(CFLAGS) -T link.ld crt0.S har.c -o $@

build/har.bin: build/har.elf
	$(OBJCOPY) -O binary $< $@

build/har.hex: build/har.bin
	python3 -c 'import pathlib, struct; b=pathlib.Path("build/har.bin").read_bytes(); b+=b"\x00"*((-len(b))%4); w=struct.unpack("<"+"I"*(len(b)//4), b); w+=(0x00100073,)*(1024-len(w)); pathlib.Path("build/har.hex").write_text("".join(f"{x:08x}\n" for x in w[:1024]))'

clean:
	rm -rf build
