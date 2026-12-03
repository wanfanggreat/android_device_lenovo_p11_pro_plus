#!/usr/bin/env python3
"""Add the J716F Hall switch to the active, prebuilt DTBO entry.

This edits an existing FDT overlay with the host dtc tools; it does not compile
DTS or kernel sources. The input is guarded by its Android DTBO table layout.
"""

import argparse
import hashlib
import struct
import subprocess
import tempfile
from pathlib import Path


EXPECTED_INPUT_SHA256 = "e087f503162791852abf36b71f7d18914c5a8536f174063e03baef4602b4bdbf"
FIXUP = b"/fragment@70/__overlay__/gpio_keys/switch-lid:gpios:0\0"
NODE = "/fragment@70/__overlay__/gpio_keys/switch-lid"


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def getprop(blob, node, prop, kind="x"):
    return run("fdtget", "-t", kind, str(blob), node, prop)


def getbytes(blob, node, prop):
    return bytes(int(value, 16) for value in getprop(blob, node, prop, "bx").split())


def add_switch(blob):
    run("fdtput", "-p", "-t", "s", str(blob), NODE, "label", "Hall Effect Sensor")
    run("fdtput", "-p", "-t", "x", str(blob), NODE, "gpios", "0xffffffff", "79", "1")
    run("fdtput", "-p", "-t", "i", str(blob), NODE, "linux,input-type", "5")
    run("fdtput", "-p", "-t", "i", str(blob), NODE, "linux,code", "0")
    run("fdtput", "-p", "-t", "i", str(blob), NODE, "debounce-interval", "60")
    run("fdtput", "-p", "-t", "i", str(blob), NODE, "wakeup-event-action", "2")
    run("fdtput", "-p", str(blob), NODE, "wakeup-source")
    run("fdtput", "-p", str(blob), NODE, "linux,can-disable")

    raw_fixups = getbytes(blob, "/__fixups__", "tlmm")
    if FIXUP[:-1] not in raw_fixups.split(b"\0"):
        updated = raw_fixups + FIXUP
        run("fdtput", "-t", "bx", str(blob), "/__fixups__", "tlmm",
            *(f"{byte:02x}" for byte in updated))


def validate_overlay(blob):
    if getprop(blob, NODE, "label", "s") != "Hall Effect Sensor":
        raise ValueError("lid label did not persist")
    if getprop(blob, NODE, "gpios") != "ffffffff 79 1":
        raise ValueError("lid GPIO tuple differs from TLMM 121 active-low")
    expected = {
        "linux,input-type": "5",
        "linux,code": "0",
        "debounce-interval": "3c",
        "wakeup-event-action": "2",
    }
    for prop, value in expected.items():
        if getprop(blob, NODE, prop) != value:
            raise ValueError(f"unexpected {prop}")
    properties = set(run("fdtget", "-p", str(blob), NODE).splitlines())
    for prop in ("wakeup-source", "linux,can-disable"):
        if prop not in properties or getbytes(blob, NODE, prop):
            raise ValueError(f"missing boolean property {prop}")
    fixups = getbytes(blob, "/__fixups__", "tlmm")
    if FIXUP[:-1] not in fixups.split(b"\0"):
        raise ValueError("TLMM symbol fixup is missing")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path, help="reviewed prebuilt DTBO image")
    parser.add_argument("output", type=Path, help="new output DTBO image")
    args = parser.parse_args()
    image = args.input.resolve()
    output_path = args.output.resolve()
    if image == output_path:
        raise SystemExit("input and output must be different files")
    original = image.read_bytes()
    if hashlib.sha256(original).hexdigest() != EXPECTED_INPUT_SHA256:
        raise SystemExit("refusing unexpected DTBO input SHA-256")

    magic, total, header_size, entry_size, count, entries_offset, page_size, version = struct.unpack_from(">8I", original)
    if (magic, total, header_size, entry_size, count, entries_offset, page_size, version) != (
            0xD7B7AB1E, len(original), 32, 32, 11, 32, 4096, 0):
        raise SystemExit("unexpected Android DTBO header")
    entries = [list(struct.unpack_from(">8I", original, entries_offset + i * entry_size))
               for i in range(count)]
    entry_index = 1
    payloads = [original[e[1]:e[1] + e[0]] for e in entries]

    with tempfile.TemporaryDirectory(prefix="j716f-hall-") as tmp:
        overlay = Path(tmp) / "entry1.dtb"
        overlay.write_bytes(payloads[entry_index])
        add_switch(overlay)
        validate_overlay(overlay)
        payloads[entry_index] = overlay.read_bytes()

    # Preserve ordering and all platform/custom metadata; only entry 1's FDT
    # payload and the offsets/lengths required by the packed DTBO change.
    rebuilt_entries = []
    cursor = header_size + count * entry_size
    output = bytearray(cursor)
    for i, (entry, payload) in enumerate(zip(entries, payloads)):
        updated = entry.copy()
        updated[0] = len(payload)
        updated[1] = cursor
        rebuilt_entries.append(updated)
        output.extend(payload)
        cursor += len(payload)
    struct.pack_into(">8I", output, 0, magic, len(output), header_size, entry_size,
                     count, entries_offset, page_size, version)
    for i, entry in enumerate(rebuilt_entries):
        struct.pack_into(">8I", output, entries_offset + i * entry_size, *entry)

    # Re-read the packed result and enforce entry identity/payload preservation.
    packed = bytes(output)
    check = struct.unpack_from(">8I", packed)
    if check[1] != len(packed) or check[4] != count:
        raise SystemExit("repacked DTBO header verification failed")
    for i in range(count):
        e = struct.unpack_from(">8I", packed, entries_offset + i * entry_size)
        payload = packed[e[1]:e[1] + e[0]]
        if list(e[2:]) != entries[i][2:]:
            raise SystemExit(f"DTBO entry {i} metadata was modified")
        if i != entry_index and payload != original[entries[i][1]:entries[i][1] + entries[i][0]]:
            raise SystemExit(f"non-target entry {i} was modified")
        if i == entry_index:
            with tempfile.NamedTemporaryFile() as check_blob:
                check_blob.write(payload)
                check_blob.flush()
                validate_overlay(Path(check_blob.name))
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_bytes(packed)
    print(f"wrote {output_path}; sha256={hashlib.sha256(packed).hexdigest()}; bytes={len(packed)}")


if __name__ == "__main__":
    main()
