#!/usr/bin/env python3
"""
Parse a Casa pantry tree blob (binary) and output JSON.

Pantry tree format:
  Header: "map:" (4 bytes)
  Per entry (sorted by filepath):
    Netstring filename:  {decimal_length}:{utf8_bytes}
    SHA256 hash:         32 raw bytes
    Netstring file size: {decimal_size}:
    File type:           'N' (normal) or 'X' (executable)
  No separators between entries.

Usage: parse-pantry-tree.py < tree.blob > manifest.json
"""

import sys
import json


def read_netstring_prefix(data, pos):
    """Read a netstring-style prefix: digits followed by colon, return (value, new_pos)"""
    colon_pos = data.index(b':', pos)
    length = int(data[pos:colon_pos].decode('ascii'))
    return length, colon_pos + 1


def parse_pantry_tree(data):
    """Parse pantry tree binary data, return list of file entries."""
    # Check header
    if not data.startswith(b'map:'):
        raise ValueError(f"Invalid header: expected 'map:', got {data[:4]!r}")

    pos = 4
    entries = []

    while pos < len(data):
        # Read filename (netstring)
        filename_len, pos = read_netstring_prefix(data, pos)
        filename = data[pos:pos + filename_len].decode('utf-8')
        pos += filename_len

        # Read SHA256 (32 raw bytes)
        sha256_bytes = data[pos:pos + 32]
        sha256 = sha256_bytes.hex()
        pos += 32

        # Read file size (netstring prefix, no content)
        file_size, pos = read_netstring_prefix(data, pos)

        # Read file type (1 byte: 'N' or 'X')
        file_type = chr(data[pos])
        pos += 1

        entries.append({
            'path': filename,
            'sha256': sha256,
            'size': file_size,
            'type': 'executable' if file_type == 'X' else 'normal'
        })

    return entries


def main():
    data = sys.stdin.buffer.read()
    entries = parse_pantry_tree(data)
    json.dump(entries, sys.stdout, indent=2)
    print()  # trailing newline


if __name__ == '__main__':
    main()
