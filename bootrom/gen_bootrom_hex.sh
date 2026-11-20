#!/usr/bin/env bash
# Builds the golden bootrom image from Croc's own bootrom.S, independently of the
# hand-copied words in bootrom.sv, and writes bootrom_golden.hex for the testbench.
#
# Needs clang + ld.lld with the RISC-V target (any recent LLVM). The generated file
# is committed, so this only needs rerunning if bootrom.S changes.
#
#   ./gen_bootrom_hex.sh [path/to/bootrom.S]
#
# Output: 1024 lines (the 4 KiB decoded by the bootrom), 9 hex digits each:
# the first digit is 1 for a word the ROM implements and 0 for one it does not
# (reading it must return an error), followed by the 32-bit word. The ROM has four 64-word sections at 0x000/0x100/0x200/0x300;
# the implemented part of each section runs up to its last non-zero word.
set -euo pipefail
cd "$(dirname "$0")"
SRC=${1:-../../rtl/bootrom/bootrom.S}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

clang --target=riscv32-unknown-elf -march=rv32im_zicsr -mno-relax -nostdlib \
      -fuse-ld=lld -Wl,-Ttext=0x02000000 -Wl,-e,_start "$SRC" -o "$TMP/bootrom.elf"
llvm-objcopy -O binary "$TMP/bootrom.elf" "$TMP/bootrom.bin"

python3 - "$TMP/bootrom.bin" bootrom_golden.hex <<'PY'
import struct, sys
data = open(sys.argv[1], 'rb').read()
data += b'\0' * (-len(data) % 4)
words = list(struct.unpack('<%dI' % (len(data) // 4), data))
words += [0] * (1024 - len(words))
out = []
for sec in range(16):
    blk = words[sec * 64:(sec + 1) * 64]
    used = max((i + 1 for i, w in enumerate(blk) if w), default=0) if sec < 4 else 0
    out += ['1%08x' % w if i < used else '000000000' for i, w in enumerate(blk)]
open(sys.argv[2], 'w').write('\n'.join(out) + '\n')
print('bootrom_golden.hex: %d implemented words' % sum(o[0] == '1' for o in out))
PY
