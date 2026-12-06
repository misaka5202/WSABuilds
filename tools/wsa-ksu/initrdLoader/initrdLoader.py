#!/usr/bin/env python3
"""Pack this project's inspected original WSA ramdisk, without deployment."""
import hashlib
from pathlib import Path
import struct
import sys


def require(ok, message):
    if not ok:
        raise ValueError(message)

def digest(data):
    return hashlib.sha256(data).hexdigest()

def unpack(data):
    entries = []
    p = 0
    while p + 110 <= len(data):
        require(data[p:p + 6] == b'070701', 'Expected raw newc cpio')
        fields = [int(data[p + 6 + i * 8:p + 14 + i * 8], 16) for i in range(13)]
        length, namesize = fields[6], fields[11]
        require(1 <= namesize <= 4096, 'Invalid cpio name size')
        name_end = p + 110 + namesize
        require(name_end <= len(data) and data[name_end - 1] == 0, 'Truncated name')
        name = data[p + 110:name_end - 1].decode('ascii')
        start = (name_end + 3) & ~3
        require(start + length <= len(data), 'Truncated cpio data')
        entries.append((name, fields[1], data[start:start + length]))
        p = (start + length + 3) & ~3
        if name == 'TRAILER!!!':
            require(not any(data[p:]), 'Unexpected trailing archive data')
            return entries
    raise ValueError('Missing cpio trailer')

def pack(entries):
    out = bytearray()
    for ino, (name, mode, contents) in enumerate(entries, 1):
        encoded = name.encode('ascii') + b'\0'
        fields = [ino, mode, 0, 0, 1, 0, len(contents), 0, 0, 0, 0, len(encoded), 0]
        out += b'070701' + ''.join(f'{value:08x}' for value in fields).encode('ascii')
        out += encoded
        out += b'\0' * (-len(out) % 4)
        out += contents
        out += b'\0' * (-len(out) % 4)
    out += b'\0' * (-len(out) % 512)
    return bytes(out)

def check_elf(data, kind):
    require(len(data) >= 64 and data[:6] == b'\x7fELF\x02\x01', 'Expected ELF64 little endian')
    require(struct.unpack_from('<HH', data, 16) == (kind, 62), 'Wrong ELF type or machine')
    if kind == 2:
        offset = struct.unpack_from('<Q', data, 32)[0]
        size, count = struct.unpack_from('<HH', data, 54)
        require(size == 56 and offset + size * count <= len(data), 'Invalid ELF program headers')
        types = [struct.unpack_from('<I', data, offset + i * size)[0] for i in range(count)]
        require(1 in types and 2 not in types and 3 not in types, 'Loader must be static')

def build(original, loader_path, output, *module_paths):
    original = Path(original)
    initrd_path = original / 'Tools/initrd.img' if original.is_dir() else original
    source = initrd_path.read_bytes()
    entries = unpack(source)
    require([e[0] for e in entries] == ['init', 'TRAILER!!!'], 'Unexpected original entries')
    init = entries[0][2]
    require(len(init) == 2041720 and entries[0][1] == 0o100777, 'Unexpected original init')
    require(module_paths, 'At least one module is required')
    loader = Path(loader_path).read_bytes()
    check_elf(loader, 2)
    expected = [('init', 0o100750, loader), ('init.wsa', 0o100777, init)]
    for module_path in module_paths:
        module = Path(module_path).read_bytes()
        check_elf(module, 1)
        expected.append((Path(module_path).name, 0o100600, module))
    expected.append(('TRAILER!!!', 0, b''))
    packed = pack(expected)
    require(unpack(packed) == expected, 'Archive round-trip failed')
    # Exclusive creation keeps previous results and source images intact.
    with Path(output).open('xb') as stream:
        stream.write(packed)
    print(f'PASS: original init preserved byte-for-byte; static ELF64 x86_64 loader')
    print(f'Output: {output}\nBytes: {len(packed)}\nSHA256: {digest(packed)}')

if __name__ == '__main__':
    if len(sys.argv) < 5:
        sys.exit('Usage: initrdLoader.py INITRD_IMG_OR_WSA_DIR LOADER OUTPUT MODULE [MODULE...]')
    try:
        build(*sys.argv[1:])
    except (OSError, ValueError, struct.error) as error:
        sys.exit(f'FAIL: {error}')
