#!/usr/bin/env bash
# Patch stock daxService.apk for Android 17 (LOS24 R4):
#   IPackageManager.setComponentEnabledSetting(ComponentName;III)V was removed
#   (signature gained a String callingPackage param in A17), so the stock call
#   in DaxApplication.ensureVqeAvailabilityForUser throws NoSuchMethodError
#   (an Error, not caught by the stock catch(Exception)) and kills the process
#   in Application.onCreate.
#
# Fix (smali-only, this one method):
#   1. ActivityThread.getPackageManager() (hidden, returns IPackageManager)
#      -> Context.getPackageManager() (public API)
#   2. IPackageManager.setComponentEnabledSetting(ComponentName,III)
#      -> PackageManager.setComponentEnabledSetting(ComponentName,II)
#      (public API, userId arg dropped: the public API targets the caller's
#       user; for this singleUser persistent app that is the onCreate user.
#       Same-uid own-component calls need no extra permission.)
#   3. .catch Ljava/lang/Exception; -> Ljava/lang/Throwable; (+ handler call)
#      so any residual linkage Error in the try block degrades to the stock
#      "printStackTrace and continue" behaviour instead of a crash loop.
#
# Input must be the byte-identical stock APK (SHA-256 asserted below).
# Output goes to staging; the vendor tree file is never modified.
# The stock (Lenovo) signature entries are stripped from the output: the
# patched APK must be re-signed by the build (android_app_import with
# certificate: "platform" does this when the APK is placed in the vendor tree).
#
# Tools (no system toolchain changes): baksmali/smali 2.3.3 jars already in
# the LOS24 source tree at prebuilts/extract-tools/common/smali/:
#   baksmali.jar SHA-256 9b821ea330526f97231888402664b50617b81561e8b2d6bc21c55c358bc8440f
#   smali.jar    SHA-256 b8f790266a640a0de35391dc91fc12c7519ae4c5501f12496b138003fe4631ef
# Requires a JDK on PATH. On nixos run inside the FHS build env, e.g.:
#   ~/build/env/los24/result/bin/los24-build -c 'bash device/lenovo/p11_pro_plus/dolby/patch-daxservice.sh'
#
# Usage: patch-daxservice.sh [SRC_APK] [OUT_APK]
# Re-running is idempotent: output is rebuilt from the asserted stock input
# with fixed zip metadata, so repeated runs produce identical bytes.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ANDROID_TREE="${ANDROID_TREE:-$HOME/android/lineage-24}"
SRC="${1:-$ANDROID_TREE/vendor/lenovo/p11_pro_plus/proprietary/system_ext/priv-app/daxService/daxService.apk}"
OUT="${2:-$SCRIPT_DIR/out/daxService-patched.apk}"
EXPECTED_SHA256="1bd3303f783d1c7844db6a4f887e1814f38ce55d087ef48ad4ac85ed5a263fd0"
BAKSMALI_JAR="${BAKSMALI_JAR:-$ANDROID_TREE/prebuilts/extract-tools/common/smali/baksmali.jar}"
SMALI_JAR="${SMALI_JAR:-$ANDROID_TREE/prebuilts/extract-tools/common/smali/smali.jar}"
SMALI_API="${SMALI_API:-28}"   # emits dex 039, same as the stock dex

command -v java >/dev/null || { echo "ERROR: java not on PATH (run inside los24-build FHS env)" >&2; exit 1; }
command -v python3 >/dev/null || { echo "ERROR: python3 not on PATH" >&2; exit 1; }
[ -f "$BAKSMALI_JAR" ] && [ -f "$SMALI_JAR" ] || { echo "ERROR: smali jars not found under $ANDROID_TREE/prebuilts/extract-tools/common/smali/" >&2; exit 1; }

ACTUAL_SHA256="$(sha256sum "$SRC" | awk '{print $1}')"
if [ "$ACTUAL_SHA256" != "$EXPECTED_SHA256" ]; then
  echo "ERROR: input SHA-256 mismatch" >&2
  echo "  expected: $EXPECTED_SHA256" >&2
  echo "  actual:   $ACTUAL_SHA256 ($SRC)" >&2
  exit 1
fi

WORK="$(mktemp -d "$SCRIPT_DIR/work-run.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$(dirname "$OUT")" "$WORK/orig" "$WORK/patched"

python3 - "$SRC" "$WORK/orig/classes.dex" <<'PYEOF'
import sys, zipfile
src, dst = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(src) as z:
    with open(dst, "wb") as f:
        f.write(z.read("classes.dex"))
PYEOF

java -jar "$BAKSMALI_JAR" disassemble "$WORK/orig/classes.dex" -o "$WORK/smali-orig"
cp -a "$WORK/smali-orig" "$WORK/smali-patched"

python3 - "$WORK/smali-patched/com/dolby/daxservice/DaxApplication.smali" <<'PYEOF'
import sys
path = sys.argv[1]
text = open(path).read()
subs = [
    # 1. hidden ActivityThread.getPackageManager() -> public Context.getPackageManager()
    ("    invoke-static {}, Landroid/app/ActivityThread;->getPackageManager()Landroid/content/pm/IPackageManager;",
     "    invoke-virtual {p0}, Landroid/content/Context;->getPackageManager()Landroid/content/pm/PackageManager;"),
    # 2a. VQE-available branch: IPackageManager.(CN,III) -> PackageManager.(CN,II)
    ("    invoke-interface {v0, v2, v4, v4, p1}, Landroid/content/pm/IPackageManager;->setComponentEnabledSetting(Landroid/content/ComponentName;III)V",
     "    invoke-virtual {v0, v2, v4, v4}, Landroid/content/pm/PackageManager;->setComponentEnabledSetting(Landroid/content/ComponentName;II)V"),
    # 2b. VQE-unavailable branch
    ("    invoke-interface {v0, v2, p0, v4, p1}, Landroid/content/pm/IPackageManager;->setComponentEnabledSetting(Landroid/content/ComponentName;III)V",
     "    invoke-virtual {v0, v2, p0, v4}, Landroid/content/pm/PackageManager;->setComponentEnabledSetting(Landroid/content/ComponentName;II)V"),
    # 3. catch Exception -> Throwable (NoSuchMethodError is an Error)
    ("    .catch Ljava/lang/Exception; {:try_start_27 .. :try_end_59} :catch_5a",
     "    .catch Ljava/lang/Throwable; {:try_start_27 .. :try_end_59} :catch_5a"),
    ("    invoke-virtual {p0}, Ljava/lang/Exception;->printStackTrace()V",
     "    invoke-virtual {p0}, Ljava/lang/Throwable;->printStackTrace()V"),
]
for old, new in subs:
    n = text.count(old)
    if n != 1:
        sys.exit(f"ERROR: expected exactly 1 occurrence, got {n}: {old.strip()}")
    text = text.replace(old, new)
open(path, "w").write(text)
print("patched DaxApplication.smali: 5 substitutions applied")
PYEOF

diff -u --label "a/com/dolby/daxservice/DaxApplication.smali (stock)" \
        --label "b/com/dolby/daxservice/DaxApplication.smali (patched)" \
        "$WORK/smali-orig/com/dolby/daxservice/DaxApplication.smali" \
        "$WORK/smali-patched/com/dolby/daxservice/DaxApplication.smali" \
        > "$SCRIPT_DIR/out/smali-diff.txt" || true

# -j 1: parallel assembly makes dex id ordering nondeterministic run-to-run;
# single-threaded assembly keeps the output byte-identical across reruns.
java -jar "$SMALI_JAR" assemble -j 1 -a "$SMALI_API" -o "$WORK/patched/classes.dex" "$WORK/smali-patched"

# Rebuild the APK: copy every stock entry verbatim (order, compression,
# timestamps preserved) except classes.dex; drop stale signature entries.
python3 - "$SRC" "$WORK/patched/classes.dex" "$OUT" <<'PYEOF'
import sys, zipfile
src, new_dex, dst = sys.argv[1], sys.argv[2], sys.argv[3]
dex = open(new_dex, "rb").read()
skipped = []
with zipfile.ZipFile(src) as zin, zipfile.ZipFile(dst, "w") as zout:
    for info in zin.infolist():
        name = info.filename
        upper = name.upper()
        if name.startswith("META-INF/") and (upper.endswith((".SF", ".RSA", ".DSA", ".EC")) or upper.endswith("/MANIFEST.MF")):
            skipped.append(name)
            continue
        data = dex if name == "classes.dex" else zin.read(name)
        out_info = zipfile.ZipInfo(name, date_time=info.date_time)
        out_info.compress_type = info.compress_type
        out_info.external_attr = info.external_attr
        out_info.internal_attr = info.internal_attr
        out_info.create_system = info.create_system
        zout.writestr(out_info, data)
print("stripped stale signature entries:", ", ".join(skipped) if skipped else "(none)")
PYEOF

# ---- verification (fail loudly) ----
java -jar "$BAKSMALI_JAR" disassemble "$WORK/patched/classes.dex" -o "$WORK/smali-check"
CHECK="$WORK/smali-check/com/dolby/daxservice/DaxApplication.smali"
grep -q 'Landroid/content/pm/PackageManager;->setComponentEnabledSetting(Landroid/content/ComponentName;II)V' "$CHECK" \
  || { echo "ERROR: patched public-API call not found" >&2; exit 1; }
if grep -q 'IPackageManager;->setComponentEnabledSetting' "$CHECK"; then
  echo "ERROR: stale IPackageManager call still present" >&2; exit 1
fi
if grep -rq 'Landroid/content/pm/IPackageManager;->setComponentEnabledSetting' "$WORK/smali-check"; then
  echo "ERROR: IPackageManager.setComponentEnabledSetting remains somewhere in dex" >&2; exit 1
fi
grep -q '.catch Ljava/lang/Throwable;' "$CHECK" || { echo "ERROR: catch Throwable missing" >&2; exit 1; }
N_CALLS="$(grep -c 'PackageManager;->setComponentEnabledSetting(Landroid/content/ComponentName;II)V' "$CHECK")"
[ "$N_CALLS" = "2" ] || { echo "ERROR: expected 2 patched calls, got $N_CALLS" >&2; exit 1; }

for AAPT2 in "$ANDROID_TREE/out/host/linux-x86/bin/aapt2" "$ANDROID_TREE/prebuilts/sdk/tools/linux/bin/aapt2"; do
  if [ -x "$AAPT2" ]; then
    echo "--- aapt2 dump badging ($AAPT2) ---"
    "$AAPT2" dump badging "$OUT" 2>/dev/null | head -5 || true
    break
  fi
done

echo "input : $SRC"
echo "        sha256=$ACTUAL_SHA256"
echo "output: $OUT"
echo "        sha256=$(sha256sum "$OUT" | awk '{print $1}')"
echo "smali diff saved to: $SCRIPT_DIR/out/smali-diff.txt"
echo "OK"
