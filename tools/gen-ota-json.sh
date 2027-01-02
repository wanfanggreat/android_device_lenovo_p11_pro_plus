#!/usr/bin/env bash
# Generate ota.json (LineageOS Updater format) for a full OTA zip.
# Usage:
#   gen-ota-json.sh <ota.zip> <github-release-download-url> [output.json]
#   gen-ota-json.sh --self-test
# Output format follows packages/apps/Updater README/NetworkUpdate.kt:
# top-level array of {datetime, files[{filename,sha256,size,url,
# os_sdk_level,os_patch_level,ota_property_files}], type, version}.
set -euo pipefail

err() { echo "gen-ota-json: ERROR: $*" >&2; }

need_cmd() {
    command -v "$1" >/dev/null 2>&1 || { err "missing dependency: $1"; exit 3; }
}

usage() {
    echo "Usage: $0 <ota.zip> <release-url> [output.json]" >&2
    echo "       $0 --self-test" >&2
}

run_generator() {
    local zip="$1" url="$2" out="${3:-ota.json}"
    [ -f "$zip" ] || { err "OTA zip not found: $zip"; exit 2; }
    case "$url" in
        https://*) ;;
        *) err "release URL must start with https:// (Updater enforces HTTPS): $url"; exit 2 ;;
    esac
    local tmp; tmp=$(mktemp -d)
    # shellcheck disable=SC2064
    trap "rm -rf '$tmp'" RETURN
    unzip -p "$zip" META-INF/com/android/metadata > "$tmp/metadata" \
        || { err "META-INF/com/android/metadata not found in $zip"; exit 2; }
    local size sha base
    size=$(stat -c %s "$zip")
    sha=$(sha256sum "$zip" | cut -d' ' -f1)
    base=$(basename "$zip")
    local grc=0
    python3 - "$tmp/metadata" "$base" "$url" "$size" "$sha" "$out" <<'PY' || grc=$?
import json, os, re, sys
meta_path, filename, url, size_s, sha, out_path = sys.argv[1:7]
meta = {}
for line in open(meta_path, encoding="utf-8", errors="replace"):
    line = line.strip()
    if "=" in line:
        k, v = line.split("=", 1)
        meta[k.strip().lower()] = v.strip()

def first(keys):
    for k in keys:
        if meta.get(k):
            return meta[k]
    return None

# datetime: post-timestamp is seconds in current AB metadata; *_ll variants are ms.
raw_ts = first(["post-timestamp", "post_timestamp_ll", "post-timestamp-ll",
                "post_timestamp", "post-timestamp-ms"])
if raw_ts is None:
    sys.exit("gen-ota-json: ERROR: post-timestamp not found in metadata, refusing to generate")
try:
    ts = int(raw_ts)
except ValueError:
    sys.exit(f"gen-ota-json: ERROR: post-timestamp is not an integer: {raw_ts!r}")
if ts >= 10**12:      # milliseconds -> seconds
    ts //= 1000
elif ts < 10**9:
    sys.exit(f"gen-ota-json: ERROR: post-timestamp out of range: {raw_ts!r}")
datetime = ts

KNOWN_TYPES = {"UNOFFICIAL", "OFFICIAL", "NIGHTLY", "WEEKLY",
               "EXPERIMENTAL", "SNAPSHOT", "STABLE", "RELEASE"}
m = re.match(r"^lineage-(.+)-([A-Za-z]+)-([A-Za-z0-9_]+)\.zip$", filename)
fname_version = fname_type = None
if m and m.group(2).upper() in KNOWN_TYPES:
    fname_version = f"{m.group(1)}-{m.group(2).upper()}-{m.group(3)}"
    fname_type = m.group(2).upper()

# romtype: explicit keys first; ota-type is "AB" in real metadata, only accept known romtypes.
romtype = None
for k in ["romtype", "lineage-romtype", "ota-romtype", "releasetype", "release-type", "type", "ota-type"]:
    v = (meta.get(k) or "").upper()
    if v in KNOWN_TYPES:
        romtype = v
        break
if romtype is None:
    romtype = fname_type or "UNOFFICIAL"

# version: explicit key, else filename lineage pattern (real post-build
# fingerprint is the stock fingerprint and would be misleading), else
# fingerprint/incremental segment, else post-build-incremental.
version = first(["ota-version", "version", "lineage-version", "ro.lineage.version"])
if not version and fname_version:
    version = fname_version
if not version:
    fp = first(["post-build-fingerprint", "fingerprint", "post-build"])
    if fp and ":" in fp:
        segs = fp.split(":", 1)[1].split("/")
        if len(segs) >= 3:
            version = f"{segs[0]}-{segs[2].split(':')[0]}"
        elif segs and segs[0]:
            version = segs[0]
if not version:
    version = first(["post-build-incremental", "post_build_incremental"])
if not version:
    sys.exit("gen-ota-json: ERROR: version not found (no ota-version/fingerprint/filename), refusing to generate")

# os_sdk_level: from metadata; must NOT be < device SDK_INT or Updater filters
# the update as a downgrade (UpdatesRepository.filterUpdates). This device: SDK 37.
sdk_raw = first(["post-sdk-level"])
if sdk_raw:
    try:
        sdk = int(sdk_raw)
    except ValueError:
        sys.exit(f"gen-ota-json: ERROR: post-sdk-level is not an integer: {sdk_raw!r}")
elif os.environ.get("OTA_OS_SDK_LEVEL"):
    sdk = int(os.environ["OTA_OS_SDK_LEVEL"])
else:
    print("gen-ota-json: WARNING: no post-sdk-level in metadata, falling back to SDK 37", file=sys.stderr)
    sdk = 37

file_entry = {"filename": filename, "sha256": sha, "size": int(size_s), "url": url,
              "os_sdk_level": sdk}
patch = first(["post-security-patch-level"])
if patch and re.fullmatch(r"\d{4}-\d{2}-\d{2}", patch):
    file_entry["os_patch_level"] = patch
opf = first(["ota-property-files"])
if opf:
    file_entry["ota_property_files"] = opf.rstrip()

if not re.fullmatch(r"[0-9a-f]{64}", sha):
    sys.exit("gen-ota-json: ERROR: computed sha256 malformed")
entry = {"datetime": datetime, "files": [file_entry], "type": romtype, "version": version}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump([entry], f, indent=2)
    f.write("\n")
PY
    trap - RETURN
    rm -rf "$tmp"
    [ "$grc" -eq 0 ] && cat "$out"
    return "$grc"
}

validate_case() { # $1=json $2=expected-datetime $3=expected-type $4=expected-version $5=expected-sdk
    python3 - "$1" "$2" "$3" "$4" "$5" <<'PY'
import hashlib, json, sys
path, exp_dt, exp_type, exp_ver, exp_sdk = sys.argv[1:6]
data = json.load(open(path))
assert isinstance(data, list) and len(data) == 1, "top level must be a 1-element array"
e = data[0]
for k in ["datetime", "files", "type", "version"]:
    assert k in e, f"missing top-level {k}"
assert e["datetime"] == int(exp_dt), e["datetime"]
assert e["type"] == exp_type, e["type"]
assert e["version"] == exp_ver, e["version"]
assert isinstance(e["files"], list) and e["files"], "files[0] missing"
f = e["files"][0]
for k in ["filename", "sha256", "size", "url"]:
    assert k in f, f"missing files[0].{k}"
assert len(f["sha256"]) == 64 and all(c in "0123456789abcdef" for c in f["sha256"])
assert f["os_sdk_level"] == int(exp_sdk), f["os_sdk_level"]
assert f["url"].startswith("https://")
print("validate OK:", path)
PY
}

self_test() {
    need_cmd zip; need_cmd unzip; need_cmd python3; need_cmd sha256sum
    local tmp; tmp=$(mktemp -d)
    trap "rm -rf '$tmp'" RETURN
    # Case A: mirrors real AB metadata (ota-type=AB, post-timestamp in ms here)
    mkdir -p "$tmp/a/META-INF/com/android"
    cat > "$tmp/a/META-INF/com/android/metadata" <<'EOF'
ota-property-files=payload.bin:4538:1168711617,payload_properties.txt:1168716213:156
ota-type=AB
post-build-incremental=1798808879
post-sdk-level=37
post-security-patch-level=2026-12-01
post-timestamp=1798808879000
pre-device=p11_pro_plus
EOF
    (cd "$tmp/a" && zip -qr "$tmp/lineage-24.0-20270101-UNOFFICIAL-p11_pro_plus.zip" META-INF)
    run_generator "$tmp/lineage-24.0-20270101-UNOFFICIAL-p11_pro_plus.zip" \
        "https://github.com/wanfanggreat/android_device_lenovo_p11_pro_plus/releases/download/test/lineage-24.0-20270101-UNOFFICIAL-p11_pro_plus.zip" \
        "$tmp/outA.json"
    validate_case "$tmp/outA.json" 1798808879 UNOFFICIAL 24.0-20270101-UNOFFICIAL-p11_pro_plus 37
    python3 - "$tmp/outA.json" "$tmp/lineage-24.0-20270101-UNOFFICIAL-p11_pro_plus.zip" <<'PY'
import json, sys
f = json.load(open(sys.argv[1]))[0]["files"][0]
assert f["os_patch_level"] == "2026-12-01", f
assert f["ota_property_files"].startswith("payload.bin:"), f
print("case A extra fields OK")
PY
    # Case B: *_ll timestamp variant, explicit romtype, fingerprint version fallback, no post-sdk-level
    mkdir -p "$tmp/b/META-INF/com/android"
    cat > "$tmp/b/META-INF/com/android/metadata" <<'EOF'
ota-type=UNOFFICIAL
post-build-fingerprint=Lenovo/lineage_p11_pro_plus/p11_pro_plus:17/ABC123/1798808879:userdebug/release-keys
post_timestamp_ll=1798808879000
EOF
    (cd "$tmp/b" && zip -qr "$tmp/test-ota.zip" META-INF)
    run_generator "$tmp/test-ota.zip" "https://example.com/test-ota.zip" "$tmp/outB.json"
    validate_case "$tmp/outB.json" 1798808879 UNOFFICIAL 17-1798808879 37
    # Case C: no timestamp must be refused
    mkdir -p "$tmp/c/META-INF/com/android"
    printf 'ota-type=AB\npost-sdk-level=37\n' > "$tmp/c/META-INF/com/android/metadata"
    (cd "$tmp/c" && zip -qr "$tmp/bad.zip" META-INF)
    if run_generator "$tmp/bad.zip" "https://example.com/bad.zip" "$tmp/outC.json" >"$tmp/caseC.log" 2>&1; then
        err "self-test case C FAILED: generator accepted metadata without post-timestamp"; exit 1
    fi
    echo "case C correctly refused (no post-timestamp):"
    cat "$tmp/caseC.log"
    echo "SELF-TEST PASS"
}

main() {
    if [ "${1:-}" = "--self-test" ]; then
        self_test
        return
    fi
    need_cmd unzip; need_cmd python3; need_cmd sha256sum
    if [ $# -lt 2 ]; then
        usage
        err "expected <ota.zip> <release-url>"
        exit 2
    fi
    run_generator "$1" "$2" "${3:-ota.json}"
}

main "$@"
