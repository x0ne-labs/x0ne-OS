#!/usr/bin/env python3
"""Predict the RTMR1/RTMR2 values of a new CVM image from the CCEL of an earlier boot.

The GCE TDX event log (CCEL, TCG2 crypto-agile, 0xFF padded) of a boot of image A is replayed
into its RTMRs (SHA-384 chain from zero, MR index 2 = RTMR1, 3 = RTMR2); that must equal what the
quote of that boot carried. Then every digest the log shares with A's I3 reference (reference.py:
boot applications, section events, name events, kernel tags) is swapped for the digest of the same
entry in B's reference, the GPT event (RTMR1) is recomputed from B's disk, and the chain is replayed
again: the values a quote of image B must carry, provided the firmware events around them do not
change. Matched the GCE quotes of 2026-10-14 and 2026-10-17 (tests/cvm-predict-check.py). Written in
the format of x0ne-Engine measurements/<version>.json (format 1), with "signature": null, to compare,
not to pin: the pin is the value read from the real run."""
import argparse
import hashlib
import json
import struct
import sys
import zlib

ALG = {0x4: ("sha1", 20), 0xB: ("sha256", 32), 0xC: ("sha384", 48), 0xD: ("sha512", 64)}
EV_EFI_GPT_EVENT = 0x80000006
EV_EFI_BOOT_SERVICES_APPLICATION = 0x80000003
SECTOR = 512


def parse_ccel(log):
    """(mr_index, event_type, sha384 hex or None, data) per event; stops at the 0xFF padding."""
    out, off = [], 0
    while off + 32 <= len(log):
        if log[off:off + 4] == b"\xff\xff\xff\xff":
            break
        pcr, et = struct.unpack_from("<II", log, off)
        if off == 0 or log[off + 8:off + 8 + 20] == b"\0" * 20 and b"Spec ID Event03" in log[off:off + 80]:
            # SHA1-format header event (TCG_PCClientPCREvent) carrying the Spec ID.
            size = struct.unpack_from("<I", log, off + 28)[0]
            out.append((pcr, et, None, log[off + 32:off + 32 + size]))
            off += 32 + size
            continue
        count = struct.unpack_from("<I", log, off + 8)[0]
        off += 12
        sha384 = None
        for _ in range(count):
            alg = struct.unpack_from("<H", log, off)[0]
            off += 2
            name, n = ALG.get(alg, (None, None))
            if n is None:
                raise ValueError(f"unknown digest algorithm {alg:#x} at {off}")
            if name == "sha384":
                sha384 = log[off:off + n].hex()
            off += n
        size = struct.unpack_from("<I", log, off)[0]
        off += 4
        out.append((pcr, et, sha384, log[off:off + size]))
        off += size
    return out


def gpt_event_data(path):
    """UEFI_GPT_DATA of a disk image as EDK2 Tcg2MeasureGptTable measures it: the 92-byte primary
    header, a UINT64 count, the non-empty entries in table order. The 2026-10-14 and 2026-10-17 GCE
    logs carried exactly these bytes of the disk.raw that was imported (cvm-predict-check.py)."""
    with open(path, "rb") as f:
        f.seek(SECTOR)
        h = f.read(SECTOR)
        if h[:8] != b"EFI PART":
            raise ValueError(f"{path}: no GPT header at LBA 1 ({SECTOR}-byte sectors)")
        hsize, = struct.unpack_from("<I", h, 12)
        lba, n, esize = struct.unpack_from("<QII", h, 72)
        if not 92 <= hsize <= SECTOR or esize < 128 or esize % 8 or not 0 < n <= 1024:
            raise ValueError(f"{path}: GPT header size {hsize}, {n} entries of {esize} bytes")
        if zlib.crc32(h[:16] + b"\0" * 4 + h[20:hsize]) != struct.unpack_from("<I", h, 16)[0]:
            raise ValueError(f"{path}: GPT header CRC32 mismatch, the firmware would not use it")
        f.seek(lba * SECTOR)
        table = f.read(n * esize)
    if len(table) != n * esize or zlib.crc32(table) != struct.unpack_from("<I", h, 88)[0]:
        raise ValueError(f"{path}: GPT partition entries truncated or CRC32 mismatch")
    entries = [table[i:i + esize] for i in range(0, len(table), esize)]
    used = [e for e in entries if e[:16] != b"\0" * 16]
    return h[:92] + struct.pack("<Q", len(used)) + b"".join(used)


def replay(events):
    mr = {i: "0" * 96 for i in range(1, 5)}
    for p, _, d, _ in events:
        if d and p in mr:
            mr[p] = hashlib.sha384(bytes.fromhex(mr[p]) + bytes.fromhex(d)).hexdigest()
    return {"rtmr0": mr[1], "rtmr1": mr[2], "rtmr2": mr[3], "rtmr3": mr[4]}


def digests(ref):
    """entry name -> sha384 of an I3 reference, the entries a new UKI changes."""
    d = {"app:" + str(i): h for i, h in enumerate(ref["rtmr1"]["boot_applications_sha384"])}
    d.update(ref["rtmr2"]["events_sha384"])
    return d


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ccel", required=True, help="CCEL of a boot of the old image")
    ap.add_argument("--old-reference", required=True)
    ap.add_argument("--reference", required=True, help="the new image's reference.json")
    ap.add_argument("--disk", required=True, help="the new image's disk.raw, or its first sectors through the GPT entries")
    ap.add_argument("--engine-version", required=True, help="x0ne-Engine version the file is named by")
    ap.add_argument("--expect-rtmr1", default="")
    ap.add_argument("--expect-rtmr2", default="")
    ap.add_argument("--out")
    a = ap.parse_args()
    try:
        gpt = gpt_event_data(a.disk)
    except (OSError, ValueError) as e:
        print(f"predict_measurements.py: {e}", file=sys.stderr)
        return 2
    events = parse_ccel(open(a.ccel, "rb").read())
    old, new = json.load(open(a.old_reference)), json.load(open(a.reference))
    got = replay(events)
    ok = True
    for r in ("rtmr1", "rtmr2"):
        want = getattr(a, "expect_" + r)
        if want:
            good = want == got[r]
            ok = ok and good
            print(f"{'PASS' if good else 'FAIL'} old_{r}_replay {got[r][:16]}... {'=' if good else '!='} {want[:16]}...")
    od, nd = digests(old), digests(new)
    by_digest = {}
    for k, v in od.items():
        by_digest.setdefault(v, k)
    swapped, missing, unchanged = [], [], []
    new_events = []
    for p, t, d, data in events:
        k = by_digest.get(d) if d else None
        if k is None:
            new_events.append((p, t, d, data))
            continue
        if k not in nd:
            missing.append(k)
            new_events.append((p, t, d, data))
            continue
        (unchanged if nd[k] == d else swapped).append(k)
        new_events.append((p, t, nd[k], data))
    at = [i for i, (p, t, _, _) in enumerate(new_events) if t == EV_EFI_GPT_EVENT]
    if len(at) != 1 or new_events[at[0]][0] != 2:
        print(f"predict_measurements.py: {len(at)} GPT events in the log, expected one in RTMR1", file=sys.stderr)
        return 2
    # Engine reference.rs refuses the GPT after a boot application (EDK2 measures it before the first).
    apps = [i for i, (p, t, _, _) in enumerate(new_events) if p == 2 and t == EV_EFI_BOOT_SERVICES_APPLICATION]
    if apps and apps[0] < at[0]:
        print(f"predict_measurements.py: GPT event {at[0]} after boot application event {apps[0]}, "
              "a log the Engine refuses", file=sys.stderr)
        return 2
    p, t, d, _ = new_events[at[0]]
    new_events[at[0]] = (p, t, hashlib.sha384(gpt).hexdigest(), gpt)
    print(f"gpt event {at[0]} {'unchanged' if new_events[at[0]][2] == d else 'swapped'}: {len(gpt)} bytes from {a.disk}")
    met = {d for _, _, d, _ in events if d}
    seen = {k for k, d in od.items() if d in met}
    unseen = sorted(k for k in nd if k not in seen)
    pred = replay(new_events)
    print(f"events {len(events)}, swapped {len(swapped)}: {' '.join(swapped)}")
    print(f"unchanged {len(unchanged)}: {' '.join(unchanged)}")
    if missing:
        print(f"WARN in the log and the old reference, absent from the new one: {' '.join(missing)}")
    if unseen:
        print(f"WARN in the new reference, never seen in the log: {' '.join(unseen)}")
        ok = False
    meas = {
        "format": 1,
        "version": a.engine_version,
        "algorithm": "sha384",
        "image": {"name": f"{new['image']['name']} {new['image']['version']} (predicted from {old['image']['name']} "
                          f"{old['image']['version']} log, not measured)"},
        "registers": {"rtmr1": pred["rtmr1"], "rtmr2": pred["rtmr2"]},
        "signature": None,
    }
    text = json.dumps(meas, indent=2, sort_keys=True) + "\n"
    if a.out:
        open(a.out, "w").write(text)
    sys.stdout.write(text)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
