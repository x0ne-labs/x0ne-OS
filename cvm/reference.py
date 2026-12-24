#!/usr/bin/env python3
"""Write the I3 reference for a built UKI: the digests a verifier expects in RTMR1 (the UKI as a
boot application, Authenticode SHA-384) and RTMR2 (every section systemd-stub measures, in order).

Section measurement (systemd-stub(7), "TPM PCR Notes"): for each present section of the fixed
list, the stub measures the section name with its trailing NUL, then the section bytes as loaded
(VirtualSize). Since 2026-10-14 the reference also lists what the GCE TDX log of that day held in
RTMR1/RTMR2 beyond the sections (x0ne-Engine x0ne-infer/RUN_2026-10-14_beta2.md, attempt 3): the
name events ("name:<section>"), the kernel PE loaded by the stub (RTMR1), and the Linux EFI stub's
tagged events in PCR 9, its LoadOptions and its initrd ("tag:LoadOptions", "tag:Linux initrd").

RTMR0 (schema v2, policy gce-endorsed, since 2026-10-31): the host firmware's events. --rtmr0-boot gives a
real boot of a GCE machine type, its CCEL and the TD report body of its quote (bytes 48..632 of a v4 quote):
the log must replay to that report's RTMR0; its RTMR0 events (EV_NO_ACTION left out) are the pinned list, in
order, with the firmware's configuration volume (EV_EFI_PLATFORM_FIRMWARE_BLOB2, --firmware-cfv-sha384) written
as the slot firmware:cfv the Engine fills from the endorsed firmware (x0ne-infer/src/reference.rs,
rtmr0_template). Every boot of a machine type must give the same list. --rtmr0-report names a machine type
without a known boot (policy report: RTMR0 compared and reported, not checked); the two cannot be mixed,
the schema has one policy.

Schema v2 (x0ne-engine/reference/v2): RTMR1 also pins the firmware's EV_EFI_GPT_EVENT, the SHA-384 of the
disk's UEFI_GPT_DATA built as predict_measurements.py builds it (CRC32 checked), and its boot applications
are the complete list in measurement order (UKI, then the kernel PE), each expected once. Under v1 the
Engine verifier (0.2.0-beta.5) took any correctly hashed GPT and the applications as a set.

--out-v1 writes the same reference under schema v1, without rtmr1.gpt_event_sha384 and with RTMR0 reported
(policy report, the machine types under known): the Engine of image 0.2.1 (0.2.0-beta.5 before schema v2)
reads v1 only and refuses an unknown field (x0ne-infer/src/reference.rs, deny_unknown_fields), the Engine
with schema v2 refuses v1. Both come from one run: same image.source, the commit that built it."""
import argparse
import hashlib
import importlib.util
import json
import os
import sys

import pefile

SCHEMA = "x0ne-engine/reference/v2"
SCHEMA_V1 = "x0ne-engine/reference/v1"

# systemd-stub 257 order; .pcrsig is never measured.
MEASURED = [".linux", ".osrel", ".cmdline", ".initrd", ".ucode", ".splash", ".dtb", ".uname",
            ".sbat", ".pcrpkey", ".profile", ".dtbauto", ".hwids", ".efifw"]
EV_NO_ACTION = 0x3
EV_EFI_PLATFORM_FIRMWARE_BLOB2 = 0x8000000A
FIRMWARE_CFV_SLOT = "firmware:cfv"  # x0ne-infer/src/reference.rs FIRMWARE_CFV_SLOT
TD_REPORT_BODY = 584


def authenticode_sha384(path):
    """PE Authenticode hash (MS "Windows Authenticode PE Signature Format"), unsigned image:
    everything except the CheckSum field and the Certificate Table directory entry."""
    data = open(path, "rb").read()
    pe = pefile.PE(data=data, fast_load=True)
    h = hashlib.sha384()
    cs_off = pe.OPTIONAL_HEADER.get_field_absolute_offset("CheckSum")
    sec_dir = pe.OPTIONAL_HEADER.DATA_DIRECTORY[pefile.DIRECTORY_ENTRY["IMAGE_DIRECTORY_ENTRY_SECURITY"]]
    sd_off = sec_dir.get_file_offset()
    hdr_end = pe.OPTIONAL_HEADER.SizeOfHeaders
    h.update(data[:cs_off])
    h.update(data[cs_off + 4:sd_off])
    h.update(data[sd_off + 8:hdr_end])
    total = hdr_end
    for s in sorted(pe.sections, key=lambda s: s.PointerToRawData):
        if s.SizeOfRawData == 0:
            continue
        chunk = data[s.PointerToRawData:s.PointerToRawData + s.SizeOfRawData]
        h.update(chunk)
        total += len(chunk)
    if len(data) > total:
        extra = len(data) - total - sec_dir.Size
        if extra > 0:
            h.update(data[total:total + extra])
    return h.hexdigest()


def sections(path):
    """name -> bytes as the stub sees them (VirtualSize of the section)."""
    pe = pefile.PE(path, fast_load=True)
    out = {}
    for s in pe.sections:
        name = s.Name.rstrip(b"\0").decode("ascii", "replace")
        if name in MEASURED:
            n = s.Misc_VirtualSize
            raw = s.get_data()[:n]
            if len(raw) < n:  # VirtualSize beyond the file data is zero-filled in memory
                raw = raw + b"\0" * (n - len(raw))
            out[name] = raw
    return out


def kernel_authenticode_sha384(secs):
    """The stub loads .linux as an EFI image: the firmware measures it as a boot application."""
    import os
    import tempfile
    with tempfile.NamedTemporaryFile(delete=False) as f:
        f.write(secs[".linux"])
        p = f.name
    try:
        return authenticode_sha384(p)
    finally:
        os.unlink(p)


def _predict():
    """cvm/predict_measurements.py as a module: parse_ccel, replay, gpt_event_data."""
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "predict_measurements.py")
    spec = importlib.util.spec_from_file_location("predict_measurements", path)
    predict = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(predict)
    return predict


def gpt_event_sha384(disk):
    """SHA-384 of the EV_EFI_GPT_EVENT data the firmware logs for this disk (predict_measurements.py)."""
    return hashlib.sha384(_predict().gpt_event_data(disk)).hexdigest()


def tdreport_rtmr0(body):
    """RTMR0 of a TDX 1.0 TD report body (a v4 quote's bytes 48..632): after TEE_TCB_SVN, MRSEAM, MRSIGNERSEAM,
    SEAMATTRIBUTES, TDATTRIBUTES, XFAM, MRTD, MRCONFIGID, MROWNER, MROWNERCONFIG."""
    if len(body) < TD_REPORT_BODY:
        raise ValueError(f"TD report body of {len(body)} bytes, {TD_REPORT_BODY} expected")
    o = 16 + 48 + 48 + 8 + 8 + 8 + 48 * 4
    return body[o:o + 48].hex()


def rtmr0_events(ccel_path, tdreport_path, cfv_sha384):
    """The RTMR0 events of one real boot, in log order, EV_NO_ACTION left out, the firmware CFV event replaced by
    the slot: the Engine's gce-endorsed list. The log must replay to the RTMR0 of that boot's TD report."""
    predict = _predict()
    events = predict.parse_ccel(open(ccel_path, "rb").read())
    got = predict.replay(events)["rtmr0"]
    want = tdreport_rtmr0(open(tdreport_path, "rb").read())
    if got != want:
        raise ValueError(f"{ccel_path}: RTMR0 replays to {got[:16]}..., the TD report {tdreport_path} holds {want[:16]}...")
    out = []
    for mr, et, d, _ in events:
        if mr != 1 or d is None or et == EV_NO_ACTION:
            continue
        out.append(FIRMWARE_CFV_SLOT if d == cfv_sha384 and et == EV_EFI_PLATFORM_FIRMWARE_BLOB2 else d)
    n = out.count(FIRMWARE_CFV_SLOT)
    if n != 1:
        raise ValueError(f"{ccel_path}: the firmware CFV digest {cfv_sha384[:16]}... is {n} RTMR0 event(s) "
                         "(EV_EFI_PLATFORM_FIRMWARE_BLOB2), one expected")
    return out


def rtmr0_policy(boots, cfv_sha384, report_machines):
    """boots: (machine, ccel, tdreport) of real boots, every boot of a machine type giving one list.
    report_machines: types without a known boot, only when no boot is given (the schema has one policy)."""
    if boots and report_machines:
        raise ValueError("rtmr0: --rtmr0-report cannot be mixed with --rtmr0-boot, the schema has one policy")
    if not boots:
        return {"policy": "report", "known": {m: [] for m in report_machines}}
    if len(cfv_sha384) != 96:
        raise ValueError("rtmr0: --firmware-cfv-sha384 (96 hex) is required with --rtmr0-boot")
    per = {}
    for machine, ccel, tdreport in boots:
        ev = rtmr0_events(ccel, tdreport, cfv_sha384)
        if machine in per and per[machine] != ev:
            raise ValueError(f"rtmr0: {machine}: {ccel} gives {len(ev)} events, an earlier boot gave "
                             f"{len(per[machine])} or other digests: the firmware changed, one list per machine type")
        per[machine] = ev
    return {"policy": "gce-endorsed", "events_sha384": per}


def _cpio_word(v):
    return b"%08x" % v


def _pad4(b):
    return b + b"\0" * (-len(b) % 4)


def cpio_literal(data, prefix, fname):
    """systemd 257 src/boot/cpio.c pack_cpio_literal: dir 0555, file 0444, inodes from 1, mtime 0."""
    out = b"070701" + _cpio_word(1) + _cpio_word(0o040555) + _cpio_word(0) * 2 + _cpio_word(1) \
        + _cpio_word(0) * 6 + _cpio_word(len(prefix) + 1) + _cpio_word(0)
    out = _pad4(out + prefix.encode() + b"\0")
    name = prefix + "/" + fname
    out += b"070701" + _cpio_word(2) + _cpio_word(0o100444) + _cpio_word(0) * 2 + _cpio_word(1) \
        + _cpio_word(0) + _cpio_word(len(data)) + _cpio_word(0) * 4 + _cpio_word(len(name) + 1) + _cpio_word(0)
    out = _pad4(_pad4(out + name.encode() + b"\0") + data)
    return out + b"070701" + b"00000000" * 4 + b"00000001" + b"00000000" * 6 + b"0000000B" \
        + b"00000000" + b"TRAILER!!!\0\0\0\0"


def initrd_tag_sha384(secs):
    """The initrd systemd-stub 257 hands the kernel: .ucode, .initrd, then the generated cpios
    (stub.c INITRD_* order), each padded to 4 bytes. With no ESP sidecar and no .pcrsig, .pcrpkey or
    .profile, the one generated cpio is .extra/os-release from .osrel. Matched the GCE log of
    2026-10-14 (4597b90b...)."""
    parts = [secs[s] for s in (".ucode", ".initrd") if s in secs]
    for s, f in ((".pcrsig", "tpm2-pcr-signature.json"), (".pcrpkey", "tpm2-pcr-public-key.pem"),
                 (".osrel", "os-release"), (".profile", "profile")):
        if s in secs:
            parts.append(cpio_literal(secs[s], ".extra", f))
    return hashlib.sha384(b"".join(_pad4(p) for p in parts)).hexdigest()


def load_options_tag_sha384(secs):
    """The Linux EFI stub measures its LoadOptions: the stub passes .cmdline as UTF-16LE + NUL."""
    c = secs[".cmdline"].rstrip(b"\0").decode("utf-8")
    return hashlib.sha384((c + "\0").encode("utf-16le")).hexdigest()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--uki", required=True)
    ap.add_argument("--tar")
    ap.add_argument("--disk", help="the image's disk.raw (or its first sectors through the GPT entries)")
    ap.add_argument("--version", default="0.0.0")
    ap.add_argument("--x0ne-os", default="unknown", help="the x0ne-OS commit that builds the image")
    ap.add_argument("--x0ne-os-inputs", default="unknown", help="the last commit of its inputs (scripts/cvm-inputs.sh)")
    ap.add_argument("--source-date-epoch", type=int, default=0, help="the committer date of that commit")
    ap.add_argument("--engine", default="unknown")
    ap.add_argument("--snapshot", default="unknown")
    ap.add_argument("--gce-root-spki", default="")
    ap.add_argument("--firmware-cfv-sha384", default="",
                    help="SHA-384 of the endorsed firmware's configuration volume: that RTMR0 event becomes the slot firmware:cfv")
    ap.add_argument("--rtmr0-boot", nargs=3, action="append", default=[], metavar=("MACHINE", "CCEL", "TDREPORT"),
                    help="a real boot of that GCE machine type: its CCEL and the TD report body of its quote (repeatable)")
    ap.add_argument("--rtmr0-report", action="append", default=[], metavar="MACHINE",
                    help="a machine type without a known boot: RTMR0 reported, not checked (not with --rtmr0-boot)")
    ap.add_argument("--out")
    ap.add_argument("--out-v1", help="the same reference, schema v1 (no rtmr1.gpt_event_sha384, rtmr0 reported)")
    ap.add_argument("--print-cmdline", action="store_true")
    a = ap.parse_args()
    secs = sections(a.uki)
    if a.print_cmdline:
        print(secs.get(".cmdline", b"").rstrip(b"\0").decode("utf-8", "replace"))
        return 0
    if not a.disk:
        ap.error("--disk is required: rtmr1 pins the disk's GPT event")
    if not a.rtmr0_boot and not a.rtmr0_report:
        ap.error("--rtmr0-boot (a real boot of the machine type) or --rtmr0-report (no boot known) is required")
    try:
        gpt = gpt_event_sha384(a.disk)
        rtmr0 = rtmr0_policy(a.rtmr0_boot, a.firmware_cfv_sha384, a.rtmr0_report)
    except (OSError, ValueError) as e:
        print(f"reference.py: {e}", file=sys.stderr)
        return 2
    events = {name: hashlib.sha384(secs[name]).hexdigest() for name in MEASURED if name in secs}
    for name in [n for n in MEASURED if n in secs]:
        events["name:" + name] = hashlib.sha384(name.encode() + b"\0").hexdigest()
    events["tag:LoadOptions"] = load_options_tag_sha384(secs)
    events["tag:Linux initrd"] = initrd_tag_sha384(secs)
    tar_sha = hashlib.sha256(open(a.tar, "rb").read()).hexdigest() if a.tar else ""
    ref = {
        "schema": SCHEMA,
        "provider": "gcp",
        "tee": "intel-tdx",
        "image": {
            "name": "x0ne-cvm", "version": a.version,
            "gcp_image": "x0ne-cvm-" + a.version.replace(".", "-"),
            "disk_tar_sha256": tar_sha,
            "source": {"x0ne_os": a.x0ne_os, "x0ne_os_inputs": a.x0ne_os_inputs, "source_date_epoch": a.source_date_epoch,
                       "engine": a.engine, "debian_snapshot": a.snapshot},
        },
        "mrtd": {"policy": "gce-launch-endorsement", "root_spki_sha256": a.gce_root_spki,
                 "ram_gib": {"a3-highgpu-1g": 0}},
        "rtmr0": rtmr0,
        "rtmr1": {"policy": "eventlog", "gpt_event_sha384": gpt,
                  "boot_applications_sha384": [authenticode_sha384(a.uki), kernel_authenticode_sha384(secs)]},
        "rtmr2": {"policy": "eventlog", "events_sha384": events},
        "rtmr3": {"policy": "zero"},
        "td_attributes": {"debug": False},
    }
    text = json.dumps(ref, indent=1, sort_keys=False) + "\n"
    if a.out:
        open(a.out, "w").write(text)
    else:
        sys.stdout.write(text)
    if a.out_v1:
        v1 = json.loads(text)
        v1["schema"] = SCHEMA_V1
        del v1["rtmr1"]["gpt_event_sha384"]
        machines = rtmr0.get("events_sha384") or rtmr0.get("known") or {}
        v1["rtmr0"] = {"policy": "report", "known": {m: [] for m in machines}}
        open(a.out_v1, "w").write(json.dumps(v1, indent=1, sort_keys=False) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
