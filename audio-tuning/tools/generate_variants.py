#!/usr/bin/env python3
# Copyright (C) 2026 The TB-J716F Project
# SPDX-License-Identifier: Apache-2.0
"""Generate the optional stock audio-tuning variants kept in this repo.

The vendor blob tree (vendor/lenovo/p11_pro_plus) is not in git, so the
R3 mixer_paths.xml cannot be reproduced from the manifest alone.  The
variants below are therefore committed as full files under
audio-tuning/, and this script regenerates them byte-for-byte from the
checked-out bases so any hand edit is detectable:

  * mixer_paths_dsp.xml
      base: vendor/lenovo/p11_pro_plus/proprietary/vendor/etc/mixer_paths.xml
            (SHA-256 MIXER_BASE_SHA256, R3 ASP variant)
      edit: in the <path name="speaker"> and <path name="speaker-mono">
            blocks only, SPK1..4 "PCM Source" ASP -> DSP (8 lines).
            This is exactly the reverse of the stock->R3 diff in
            audio-rca evidence/tuning/mixer_paths.diff.  Every other
            byte (incl. the initial <ctl> defaults, which stay ASP)
            is preserved.

  * mixer_paths_asp_chfix.xml
      base: same mixer base as above (R3 ASP variant, hash-checked)
      edit: SPK2/SPK3 "ASPRX1 Slot Position" 0 -> 1 and
            "ASPRX2 Slot Position" 1 -> 0 (4 lines, init defaults
            only).  ASP passthrough feeds every amp from ASPRX1, so
            the right-hand amps must listen to frame slot 1 (the
            right channel) on ASPRX1; with the stock 0/1 slots every
            amp plays the left channel only and right-only content
            is silent everywhere.  Live-verified on device
            2026-12-20 (left-only -> SPK1/SPK4, right-only ->
            SPK2/SPK3).  The DSP variant above is generated from the
            untouched base and does NOT inherit these slot values
            (stock DSP channel mapping is unchanged).

  * default_volume_tables_stock_speaker.xml
      base: frameworks/av/services/audiopolicy/config/default_volume_tables.xml
            (SHA-256 VOLUME_BASE_SHA256, the file device.mk installs
            to /vendor/etc/default_volume_tables.xml in R3)
      edit: inside DEFAULT_DEVICE_CATEGORY_SPEAKER_VOLUME_CURVE only,
            replace the three non-100 points with the stock ZUI 15 values
            from evidence/tuning/stock/default_volume_tables.xml
            (SHA-256 39da332fc97c6b7bfa3bb3aaf3b7e2d24ea60cdf4bf63cea9248b924b83ca3a4;
            curve 1,-4600 / 20,-3600 / 60,-1800 / 100,0).
            DEFAULT_MEDIA_VOLUME_CURVE, the ASSISTANT curves and every
            other reference stay at their R3 values.

Both bases are hash-checked: if a base changed (vendor re-extract,
manifest bump), the script refuses to run instead of silently
producing a variant from the wrong input.  Re-derive the expected
hashes and stock points deliberately, then update the constants.

Usage (run in the android source tree on nixos):
  generate_variants.py [--source-root DIR] [--only mixer|volume] [--check]
--check regenerates in memory and compares with the committed files.
"""
import argparse
import difflib
import hashlib
import re
import sys
from pathlib import Path

MIXER_BASE_SHA256 = (
    "c68ddda8c48c246a5876ccc728940fa5e9419aa05218c203961db7150e1b0def"
)
VOLUME_BASE_SHA256 = (
    "9b865f9fe272bdd0f23357f630da21ffd73742358e7e33bfcdf6c853e9e59f79"
)
MIXER_BASE_POINTS_R3 = ["1,-5800", "20,-4000", "60,-1700", "100,0"]
# Stock ZUI 15.0.485 DEFAULT_DEVICE_CATEGORY_SPEAKER_VOLUME_CURVE points.
STOCK_SPEAKER_POINTS = ["1,-4600", "20,-3600", "60,-1800", "100,0"]

MIXER_REL = "vendor/lenovo/p11_pro_plus/proprietary/vendor/etc/mixer_paths.xml"
VOLUME_REL = (
    "frameworks/av/services/audiopolicy/config/default_volume_tables.xml"
)


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def read_base(path: Path, expected: str) -> str:
    data = path.read_bytes()
    digest = sha256(data)
    if digest != expected:
        raise SystemExit(
            f"error: base hash mismatch for {path}\n"
            f"  expected {expected}\n  got      {digest}\n"
            "Refusing to generate from an unexpected base; if this is an "
            "intentional vendor/frameworks update, review the diff and "
            "update the expected hash in this script deliberately."
        )
    return data.decode("utf-8")


def read_mixer_base(path: Path) -> str:
    """Return the original (pre-ASP-fix) mixer base text.

    The vendor file may already carry the ASP channel fix
    (--apply-asp-to-vendor).  In that_case reverse the four slot
    edits and verify the result hashes to MIXER_BASE_SHA256, so
    the DSP variant is always generated from the untouched base.
    """
    data = path.read_bytes()
    if sha256(data) == MIXER_BASE_SHA256:
        return data.decode("utf-8")
    text = data.decode("utf-8")
    reversals = [
        ('<ctl name= "SPK2 ASPRX1 Slot Position" value="1" />',
         '<ctl name= "SPK2 ASPRX1 Slot Position" value="0" />'),
        ('<ctl name= "SPK2 ASPRX2 Slot Position" value="0" />',
         '<ctl name= "SPK2 ASPRX2 Slot Position" value="1" />'),
        ('<ctl name= "SPK3 ASPRX1 Slot Position" value="1" />',
         '<ctl name= "SPK3 ASPRX1 Slot Position" value="0" />'),
        ('<ctl name= "SPK3 ASPRX2 Slot Position" value="0" />',
         '<ctl name= "SPK3 ASPRX2 Slot Position" value="1" />'),
    ]
    for new, old in reversals:
        if text.count(new) != 1:
            raise SystemExit(
                f"error: base hash mismatch for {path} and reversed "
                f"ASP-fix slot line not unique: {new!r}"
            )
        text = text.replace(new, old, 1)
    if sha256(text.encode("utf-8")) != MIXER_BASE_SHA256:
        raise SystemExit(
            f"error: base hash mismatch for {path} even after reversing "
            "the ASP channel fix; refusing to generate"
        )
    return text



def gen_mixer(base: str) -> str:
    out = []
    current_path = None
    changed = 0
    path_re = re.compile(r'^\s*<path name="([^"]+)"')
    pcm_re = re.compile(
        r'(<ctl name="SPK[1-4] PCM Source" value=")ASP(")'
    )
    for line in base.splitlines(keepends=True):
        m = path_re.match(line)
        if m:
            current_path = m.group(1)
        elif "</path>" in line:
            current_path = None
        if current_path in ("speaker", "speaker-mono"):
            new_line, n = pcm_re.subn(r"\g<1>DSP\g<2>", line)
            if n:
                changed += n
                line = new_line
        out.append(line)
    if changed != 8:
        raise SystemExit(
            f"error: expected exactly 8 PCM Source changes, got {changed}"
        )
    text = "".join(out)
    # The initial <ctl> defaults (outside any path) must stay ASP.
    if text.count('PCM Source" value="ASP"') != 4:
        raise SystemExit("error: initial PCM Source defaults were altered")
    if text.count('PCM Source" value="DSP"') != 8:
        raise SystemExit("error: unexpected DSP PCM Source count")
    return text


def gen_mixer_asp_chfix(base: str) -> str:
    edits = [
        ('<ctl name= "SPK2 ASPRX1 Slot Position" value="0" />',
         '<ctl name= "SPK2 ASPRX1 Slot Position" value="1" />'),
        ('<ctl name= "SPK2 ASPRX2 Slot Position" value="1" />',
         '<ctl name= "SPK2 ASPRX2 Slot Position" value="0" />'),
        ('<ctl name= "SPK3 ASPRX1 Slot Position" value="0" />',
         '<ctl name= "SPK3 ASPRX1 Slot Position" value="1" />'),
        ('<ctl name= "SPK3 ASPRX2 Slot Position" value="1" />',
         '<ctl name= "SPK3 ASPRX2 Slot Position" value="0" />'),
    ]
    text = base
    for old, new in edits:
        n = text.count(old)
        if n != 1:
            raise SystemExit(
                f"error: expected exactly one occurrence of {old!r}, got {n}"
            )
        text = text.replace(old, new, 1)
    if text.count('PCM Source" value="DSP"') != 0:
        raise SystemExit("error: ASP chfix variant acquired DSP sources")
    return text


def gen_volume(base: str) -> str:
    lines = base.splitlines(keepends=True)
    ref_start = None
    for i, line in enumerate(lines):
        if 'name="DEFAULT_DEVICE_CATEGORY_SPEAKER_VOLUME_CURVE"' in line:
            ref_start = i
            break
    if ref_start is None:
        raise SystemExit("error: SPEAKER volume curve reference not found")

    points_idx = []
    for i in range(ref_start + 1, len(lines)):
        if "</reference>" in lines[i]:
            break
        if "<point>" in lines[i]:
            points_idx.append(i)
    if len(points_idx) != 4:
        raise SystemExit(
            f"error: expected 4 speaker points, got {len(points_idx)}"
        )

    def point_of(idx: int) -> str:
        return re.search(r"<point>([^<]+)</point>", lines[idx]).group(1)

    base_points = [point_of(i) for i in points_idx]
    if base_points != MIXER_BASE_POINTS_R3:
        raise SystemExit(
            f"error: unexpected R3 speaker points {base_points}, "
            f"expected {MIXER_BASE_POINTS_R3}"
        )
    for idx, stock in zip(points_idx, STOCK_SPEAKER_POINTS):
        lines[idx] = re.sub(
            r"<point>[^<]+</point>", f"<point>{stock}</point>", lines[idx]
        )
    return "".join(lines)


def show_diff(name: str, base: str, variant: str) -> None:
    diff = difflib.unified_diff(
        base.splitlines(keepends=True),
        variant.splitlines(keepends=True),
        fromfile=f"base/{name}",
        tofile=f"variant/{name}",
    )
    sys.stdout.writelines(diff)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument(
        "--source-root",
        default=str(Path.home() / "android/lineage-24"),
        help="android source tree root (default ~/android/lineage-24)",
    )
    ap.add_argument(
        "--only",
        choices=["mixer", "volume", "aspchfix"],
        help="generate/check only one variant",
    )
    ap.add_argument(
        "--apply-asp-to-vendor",
        action="store_true",
        help="write the ASP channel-fixed mixer over the vendor tree "
        "file at MIXER_REL (hash-asserted, idempotent)",
    )
    ap.add_argument(
        "--check",
        action="store_true",
        help="compare regenerated variants with the committed files",
    )
    args = ap.parse_args()

    root = Path(args.source_root)
    out_dir = Path(__file__).resolve().parent.parent

    jobs = [
        (
            "mixer",
            MIXER_REL,
            MIXER_BASE_SHA256,
            gen_mixer,
            out_dir / "mixer_paths_dsp.xml",
        ),
        (
            "aspchfix",
            MIXER_REL,
            MIXER_BASE_SHA256,
            gen_mixer_asp_chfix,
            out_dir / "mixer_paths_asp_chfix.xml",
        ),
        (
            "volume",
            VOLUME_REL,
            VOLUME_BASE_SHA256,
            gen_volume,
            out_dir / "default_volume_tables_stock_speaker.xml",
        ),
    ]

    if args.apply_asp_to_vendor:
        target = root / MIXER_REL
        current = target.read_bytes()
        backup = target.with_suffix(".xml.orig")
        if backup.exists():
            expected_fixed = gen_mixer_asp_chfix(
                backup.read_bytes().decode("utf-8")
            ).encode("utf-8")
            if current == expected_fixed:
                print(f"asp-to-vendor: {target} already fixed, no change")
                return 0
        fixed = gen_mixer_asp_chfix(read_base(target, MIXER_BASE_SHA256))
        fixed_bytes = fixed.encode("utf-8")
        if not backup.exists():
            backup.write_bytes(current)
        target.write_bytes(fixed_bytes)
        print(f"asp-to-vendor: wrote fixed ASP mixer to {target} "
              f"sha256={sha256(fixed_bytes)} (backup: {backup})")
        return 0

    rc = 0
    for name, rel, expected, gen, out_path in jobs:
        if args.only and args.only != name:
            continue
        base = (
            read_mixer_base(root / rel)
            if rel == MIXER_REL
            else read_base(root / rel, expected)
        )
        variant = gen(base)
        print(f"== {name}: base {rel} sha256 ok")
        show_diff(out_path.name, base, variant)
        if args.check:
            committed = (
                out_path.read_bytes().decode("utf-8")
                if out_path.exists()
                else None
            )
            if committed != variant:
                print(f"CHECK FAIL: {out_path} differs from regenerated "
                      "variant (or is missing)", file=sys.stderr)
                rc = 1
            else:
                print(f"CHECK OK: {out_path} matches regeneration")
        else:
            out_path.write_bytes(variant.encode("utf-8"))
            print(f"wrote {out_path} sha256={sha256(variant.encode())}")
    return rc


if __name__ == "__main__":
    raise SystemExit(main())
