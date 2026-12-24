#!/usr/bin/env python3
"""Replay a TCG2 (crypto-agile) event log against an I3 reference.

Checks, SHA-384 bank:
  rtmr1: one EV_EFI_BOOT_SERVICES_APPLICATION event in PCR 4 carries the UKI Authenticode digest;
         the PCR 4 applications are exactly the reference's, in its order; the one EV_EFI_GPT_EVENT
         (PCR 5) is the reference's GPT pin (schema v2).
  rtmr2: the PCR 11 digests are exactly [sha384(name NUL), sha384(data)] per measured section,
         in the stub's order, nothing before, nothing between; the reference's "name:" entries
         equal those name digests; PCR 9 (the Linux EFI stub's tagged events) holds exactly the
         reference's "tag:" digests.
  pcr4/pcr11 (optional): the chain replayed from the log equals the value the guest read in sysfs.
Prints one line per check; exit 1 when a hard check fails."""
import argparse
import hashlib
import json
import struct
import sys

ALG = {0x4: ("sha1", 20), 0xB: ("sha256", 32), 0xC: ("sha384", 48), 0xD: ("sha512", 64)}
EV_EFI_BOOT_SERVICES_APPLICATION = 0x80000003
EV_EFI_GPT_EVENT = 0x80000006
EV_IPL = 0x0000000D
EV_EVENT_TAG = 0x00000006
ORDER = [".linux", ".osrel", ".cmdline", ".initrd", ".ucode", ".splash", ".dtb", ".uname",
         ".sbat", ".pcrpkey", ".profile", ".dtbauto", ".hwids", ".efifw"]


def parse(log):
    """Yield (pcr, event_type, {alg: digest_hex}, event_data)."""
    off = 0
    # First event: SHA1-format header (TCG_PCClientPCREvent) with the Spec ID event.
    pcr, et = struct.unpack_from("<II", log, off); off += 8
    off += 20  # sha1 digest
    (size,) = struct.unpack_from("<I", log, off); off += 4
    spec = log[off:off + size]; off += size
    assert spec.startswith(b"Spec ID Event03"), "not a TCG2 crypto-agile log"
    yield (pcr, et, {}, spec)
    while off + 12 <= len(log):
        pcr, et, count = struct.unpack_from("<III", log, off); off += 12
        digests = {}
        for _ in range(count):
            (alg,) = struct.unpack_from("<H", log, off); off += 2
            name, n = ALG.get(alg, (f"alg{alg:x}", None))
            if n is None:
                raise ValueError(f"unknown digest algorithm {alg:#x}")
            digests[name] = log[off:off + n].hex(); off += n
        (size,) = struct.unpack_from("<I", log, off); off += 4
        data = log[off:off + size]; off += size
        yield (pcr, et, digests, data)


def extend(chain, digest_hex):
    return hashlib.sha384(bytes.fromhex(chain) + bytes.fromhex(digest_hex)).hexdigest()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--log", required=True)
    ap.add_argument("--reference", required=True)
    ap.add_argument("--pcr4", default="")
    ap.add_argument("--pcr11", default="")
    a = ap.parse_args()
    ref = json.load(open(a.reference))
    log = open(a.log, "rb").read()
    events = list(parse(log))
    ok = True

    def say(name, good, detail=""):
        nonlocal ok
        ok = ok and good
        print(f"{'PASS' if good else 'FAIL'} {name} {detail}".rstrip())

    sha384_events = [(p, t, d["sha384"], data) for (p, t, d, data) in events if "sha384" in d]
    say("log_has_sha384_bank", bool(sha384_events), f"{len(events)} events")

    # rtmr1: the UKI as a boot application (PCR 4).
    want_app = ref["rtmr1"]["boot_applications_sha384"]
    pcr4_apps = [d for (p, t, d, _) in sha384_events if p == 4 and t == EV_EFI_BOOT_SERVICES_APPLICATION]
    say("rtmr1_uki_authenticode_in_pcr4", all(w in pcr4_apps for w in want_app),
        f"log pcr4 apps={pcr4_apps} want={want_app}")
    say("rtmr1_boot_applications_in_reference_order", pcr4_apps == want_app,
        f"log={[a[:16] for a in pcr4_apps]} want={[a[:16] for a in want_app]}")
    gpts = [d for (p, t, d, _) in sha384_events if p in (4, 5) and t == EV_EFI_GPT_EVENT]
    pin = ref["rtmr1"].get("gpt_event_sha384", "")
    say("rtmr1_gpt_event_is_reference_pin", bool(pin) and gpts == [pin],
        f"log gpt={[g[:16] for g in gpts]} pin={pin[:16] or 'none'}")

    # rtmr2: the stub's section measurements (PCR 11), in order, and nothing else from firmware.
    want = ref["rtmr2"]["events_sha384"]
    expected = []
    for name in ORDER:
        if name in want:
            expected.append((name + " name", hashlib.sha384(name.encode() + b"\0").hexdigest()))
            expected.append((name + " data", want[name]))
    got = [(t, d, data) for (p, t, d, data) in sha384_events if p == 11]
    got_digests = [d for (_, d, _) in got]
    say("rtmr2_pcr11_events_match_reference", got_digests == [d for (_, d) in expected],
        f"log={len(got_digests)} events, expected={len(expected)}")
    if got_digests != [d for (_, d) in expected]:
        for i, (n, d) in enumerate(expected):
            g = got_digests[i] if i < len(got_digests) else "-"
            print(f"  {i:2d} {n:16s} want {d[:16]} got {g[:16]} {'ok' if g == d else 'DIFF'}")
        for i in range(len(expected), len(got_digests)):
            t, d, data = got[i]
            print(f"  {i:2d} extra event type {t:#x} {d[:16]} data={data[:40]!r}")

    names = {k[5:]: v for k, v in want.items() if k.startswith("name:")}
    say("rtmr2_reference_names_derived", names == {n: hashlib.sha384(n.encode() + b"\0").hexdigest()
                                                   for n in ORDER if n in want},
        f"{len(names)} name entries")
    tags = sorted(v for k, v in want.items() if k.startswith("tag:"))
    pcr9 = sorted(d for (p, t, d, _) in sha384_events if p == 9 and t == EV_EVENT_TAG)
    say("rtmr2_pcr9_kernel_tags_match_reference", bool(tags) and pcr9 == tags,
        f"log pcr9 tags={[d[:16] for d in pcr9]} want={[d[:16] for d in tags]}")

    # Replayed chains versus sysfs values from the guest (when given).
    for pcr, observed in ((4, a.pcr4), (11, a.pcr11)):
        chain = "0" * 96
        for (p, t, d, _) in sha384_events:
            if p == pcr:
                chain = extend(chain, d)
        if observed:
            say(f"pcr{pcr}_replay_equals_sysfs", chain == observed.lower(), f"replay={chain[:24]} sysfs={observed[:24]}")
        else:
            print(f"INFO pcr{pcr}_replay {chain}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
