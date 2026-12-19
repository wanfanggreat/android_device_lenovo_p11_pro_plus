#!/usr/bin/env bash
# Patch stock daxService.apk for Android 17 (LOS24 R4):
#   IPackageManager.setComponentEnabledSetting(ComponentName;III)V was removed
#   (signature gained a String callingPackage param in A17), so the stock call
#   in DaxApplication.ensureVqeAvailabilityForUser throws NoSuchMethodError
#   (an Error, not caught by the stock catch(Exception)) and kills the process
#   in Application.onCreate.
#
# Fix (smali-only):
#   DaxApplication.ensureVqeAvailabilityForUser:
#     1. ActivityThread.getPackageManager() (hidden, returns IPackageManager)
#        -> Context.getPackageManager() (public API)
#     2. IPackageManager.setComponentEnabledSetting(ComponentName,III)
#        -> PackageManager.setComponentEnabledSetting(ComponentName,II)
#        (public API, userId arg dropped: the public API targets the caller's
#         user; for this singleUser persistent app that is the onCreate user.
#         Same-uid own-component calls need no extra permission.)
#     3. Catch narrowing: KEEP the stock .catch Ljava/lang/Exception; and ADD
#        a second .catch Ljava/lang/LinkageError; for the same try range,
#        both to the stock handler (receiver -> Throwable). This replaces the
#        earlier widen-to-Throwable version (38d68986...): a residual linkage
#        Error now degrades to the stock "printStackTrace and continue"
#        behaviour, while every other Error (OOM, AssertionError, ...) still
#        propagates exactly as in stock. See dolby/README.md for the
#        try-block statement analysis behind this scoping.
#   DaxService.onCreate (audio-routes watch):
#     4. The try block (ServiceManager.getService("audio") ->
#        IAudioService$Stub.asInterface -> startWatchingRoutes) only caught
#        RemoteException. Those are hidden/unsupported APIs (@hide /
#        @UnsupportedAppUsage in A17, signatures unchanged in-tree), so a
#        hidden-API denial at ART resolution would surface as a LinkageError
#        (NoSuchMethodError) and escape onCreate, killing the persistent
#        service. ADD .catch Ljava/lang/LinkageError; to the same try range
#        -> existing handler (StringBuilder.append(Object) + Log.w, already
#        type-agnostic). RemoteException handling is unchanged; if the APIs
#        are allowed (platform-signed priv-app) the new catch never fires.
#
# Input recognition (three ways):
#   - stock APK (SHA-256 asserted)                 -> patch it
#   - already patched by THIS script (smali feature probe: public-API calls
#     x2 + LinkageError catches in both methods, no IPackageManager call)
#                                                  -> copy verbatim, idempotent
#   - old Throwable-era patched APK (SHA-256 38d68986...) -> REFUSE: that form
#     predates the LinkageError narrowing; regenerate from the stock APK.
#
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
# Re-running on the patched output is idempotent (copy path above); re-running
# on the stock input rebuilds from asserted bytes with fixed zip metadata, so
# repeated runs produce identical bytes.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ANDROID_TREE="${ANDROID_TREE:-$HOME/android/lineage-24}"
SRC="${1:-$ANDROID_TREE/vendor/lenovo/p11_pro_plus/proprietary/system_ext/priv-app/daxService/daxService.apk}"
OUT="${2:-$SCRIPT_DIR/out/daxService-patched.apk}"
STOCK_SHA256="1bd3303f783d1c7844db6a4f887e1814f38ce55d087ef48ad4ac85ed5a263fd0"
OLD_PATCHED_SHA256="38d68986673a92f35b99c07c55e292a2a39aa27472960834b5eba88d89f6269b"
BAKSMALI_JAR="${BAKSMALI_JAR:-$ANDROID_TREE/prebuilts/extract-tools/common/smali/baksmali.jar}"
SMALI_JAR="${SMALI_JAR:-$ANDROID_TREE/prebuilts/extract-tools/common/smali/smali.jar}"
SMALI_API="${SMALI_API:-28}"   # emits dex 039, same as the stock dex

command -v java >/dev/null || { echo "ERROR: java not on PATH (run inside los24-build FHS env)" >&2; exit 1; }
command -v python3 >/dev/null || { echo "ERROR: python3 not on PATH" >&2; exit 1; }
[ -f "$BAKSMALI_JAR" ] && [ -f "$SMALI_JAR" ] || { echo "ERROR: smali jars not found under $ANDROID_TREE/prebuilts/extract-tools/common/smali/" >&2; exit 1; }
[ -f "$SRC" ] || { echo "ERROR: input APK not found: $SRC" >&2; exit 1; }

ACTUAL_SHA256="$(sha256sum "$SRC" | awk '{print $1}')"

# --- input recognition -------------------------------------------------------
if [ "$ACTUAL_SHA256" = "$OLD_PATCHED_SHA256" ]; then
  echo "ERROR: input is the old Throwable-era patched APK (SHA-256 $ACTUAL_SHA256)." >&2
  echo "  That form predates the LinkageError narrowing; copying it would keep" >&2
  echo "  the too-wide catch. Regenerate from the stock APK instead, e.g.:" >&2
  echo "    patch-daxservice.sh ~/work/audio-r3/staging/daxpatch/daxService-stock-backup.apk" >&2
  exit 1
fi

# Probe: does this (non-stock) APK already carry this script's patched form?
probe_current_form() {
  local probe_dir
  probe_dir="$(mktemp -d)"
  python3 - "$SRC" "$probe_dir/classes.dex" <<'PYEOF'
import sys, zipfile
src, dst = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(src) as z:
    with open(dst, "wb") as f:
        f.write(z.read("classes.dex"))
PYEOF
  java -jar "$BAKSMALI_JAR" disassemble "$probe_dir/classes.dex" -o "$probe_dir/smali" >/dev/null 2>&1
  local app="$probe_dir/smali/com/dolby/daxservice/DaxApplication.smali"
  local svc="$probe_dir/smali/com/dolby/daxservice/DaxService.smali"
  local ok=1
  [ "$(grep -c 'Landroid/content/pm/PackageManager;->setComponentEnabledSetting(Landroid/content/ComponentName;II)V' "$app" || true)" = "2" ] || ok=0
  grep -q '.catch Ljava/lang/LinkageError;' "$app" || ok=0
  grep -q '.catch Ljava/lang/LinkageError;' "$svc" || ok=0
  ! grep -q '.catch Ljava/lang/Throwable;' "$app" || ok=0
  ! grep -rq 'Landroid/content/pm/IPackageManager;->setComponentEnabledSetting' "$probe_dir/smali" || ok=0
  rm -rf "$probe_dir"
  [ "$ok" = "1" ]
}

if [ "$ACTUAL_SHA256" != "$STOCK_SHA256" ]; then
  if probe_current_form; then
    mkdir -p "$(dirname "$OUT")"
    cp "$SRC" "$OUT"
    echo "input already patched by this script (smali feature probe passed); copied verbatim (idempotent)"
    echo "input : $SRC"
    echo "        sha256=$ACTUAL_SHA256"
    echo "output: $OUT"
    echo "        sha256=$(sha256sum "$OUT" | awk '{print $1}')"
    echo "OK"
    exit 0
  fi
  echo "ERROR: input SHA-256 mismatch and not recognised as already patched" >&2
  echo "  expected stock: $STOCK_SHA256" >&2
  echo "  actual:         $ACTUAL_SHA256 ($SRC)" >&2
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

python3 - "$WORK/smali-patched/com/dolby/daxservice/DaxApplication.smali" "$WORK/smali-patched/com/dolby/daxservice/DaxService.smali" <<'PYEOF'
import sys
app_path, svc_path = sys.argv[1], sys.argv[2]

def sub(path, pairs):
    text = open(path).read()
    for old, new in pairs:
        n = text.count(old)
        if n != 1:
            sys.exit(f"ERROR: expected exactly 1 occurrence, got {n}: {old.strip()}")
        text = text.replace(old, new)
    open(path, "w").write(text)

# --- DaxApplication.ensureVqeAvailabilityForUser ---
sub(app_path, [
    # 1. hidden ActivityThread.getPackageManager() -> public Context.getPackageManager()
    ("    invoke-static {}, Landroid/app/ActivityThread;->getPackageManager()Landroid/content/pm/IPackageManager;",
     "    invoke-virtual {p0}, Landroid/content/Context;->getPackageManager()Landroid/content/pm/PackageManager;"),
    # 2a. VQE-available branch: IPackageManager.(CN,III) -> PackageManager.(CN,II)
    ("    invoke-interface {v0, v2, v4, v4, p1}, Landroid/content/pm/IPackageManager;->setComponentEnabledSetting(Landroid/content/ComponentName;III)V",
     "    invoke-virtual {v0, v2, v4, v4}, Landroid/content/pm/PackageManager;->setComponentEnabledSetting(Landroid/content/ComponentName;II)V"),
    # 2b. VQE-unavailable branch
    ("    invoke-interface {v0, v2, p0, v4, p1}, Landroid/content/pm/IPackageManager;->setComponentEnabledSetting(Landroid/content/ComponentName;III)V",
     "    invoke-virtual {v0, v2, p0, v4}, Landroid/content/pm/PackageManager;->setComponentEnabledSetting(Landroid/content/ComponentName;II)V"),
    # 3. Keep stock catch(Exception); ADD catch(LinkageError) for the same try
    #    range, both to the stock handler. (Earlier patch widened to a single
    #    Throwable catch; this scopes the widening to LinkageError only.)
    ("    .catch Ljava/lang/Exception; {:try_start_27 .. :try_end_59} :catch_5a",
     "    .catch Ljava/lang/Exception; {:try_start_27 .. :try_end_59} :catch_5a\n"
     "    .catch Ljava/lang/LinkageError; {:try_start_27 .. :try_end_59} :catch_5a"),
    # 3b. Shared handler now receives Exception|LinkageError: receiver -> Throwable
    ("    invoke-virtual {p0}, Ljava/lang/Exception;->printStackTrace()V",
     "    invoke-virtual {p0}, Ljava/lang/Throwable;->printStackTrace()V"),
])

# --- DaxService.onCreate: audio-routes watch try block ---
# Handler (:catch_7b) is StringBuilder.append(Object)+Log.w, already
# type-agnostic, so no handler change is needed.
sub(svc_path, [
    # 4. Keep catch(RemoteException); ADD catch(LinkageError) for same range.
    ("    .catch Landroid/os/RemoteException; {:try_start_66 .. :try_end_7a} :catch_7b",
     "    .catch Landroid/os/RemoteException; {:try_start_66 .. :try_end_7a} :catch_7b\n"
     "    .catch Ljava/lang/LinkageError; {:try_start_66 .. :try_end_7a} :catch_7b"),
])
print("patched DaxApplication.smali (5 substitutions) + DaxService.smali (1 substitution)")
PYEOF

DIFF_OUT="$(dirname "$OUT")/smali-diff.txt"
{
  diff -u --label "a/com/dolby/daxservice/DaxApplication.smali (stock)" \
          --label "b/com/dolby/daxservice/DaxApplication.smali (patched)" \
          "$WORK/smali-orig/com/dolby/daxservice/DaxApplication.smali" \
          "$WORK/smali-patched/com/dolby/daxservice/DaxApplication.smali" || true
  diff -u --label "a/com/dolby/daxservice/DaxService.smali (stock)" \
          --label "b/com/dolby/daxservice/DaxService.smali (patched)" \
          "$WORK/smali-orig/com/dolby/daxservice/DaxService.smali" \
          "$WORK/smali-patched/com/dolby/daxservice/DaxService.smali" || true
} > "$DIFF_OUT"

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
CHECK_APP="$WORK/smali-check/com/dolby/daxservice/DaxApplication.smali"
CHECK_SVC="$WORK/smali-check/com/dolby/daxservice/DaxService.smali"
grep -q 'Landroid/content/pm/PackageManager;->setComponentEnabledSetting(Landroid/content/ComponentName;II)V' "$CHECK_APP" \
  || { echo "ERROR: patched public-API call not found" >&2; exit 1; }
if grep -rq 'Landroid/content/pm/IPackageManager;->setComponentEnabledSetting' "$WORK/smali-check"; then
  echo "ERROR: IPackageManager.setComponentEnabledSetting remains somewhere in dex" >&2; exit 1
fi
grep -q '.catch Ljava/lang/Exception;' "$CHECK_APP" \
  || { echo "ERROR: stock catch(Exception) missing in DaxApplication" >&2; exit 1; }
grep -q '.catch Ljava/lang/LinkageError;' "$CHECK_APP" \
  || { echo "ERROR: catch(LinkageError) missing in DaxApplication" >&2; exit 1; }
if grep -q '.catch Ljava/lang/Throwable;' "$CHECK_APP"; then
  echo "ERROR: too-wide catch(Throwable) still present in DaxApplication" >&2; exit 1
fi
grep -q 'invoke-virtual {p0}, Ljava/lang/Throwable;->printStackTrace()V' "$CHECK_APP" \
  || { echo "ERROR: Throwable printStackTrace receiver missing" >&2; exit 1; }
grep -q '.catch Landroid/os/RemoteException;' "$CHECK_SVC" \
  || { echo "ERROR: stock catch(RemoteException) missing in DaxService.onCreate" >&2; exit 1; }
grep -q '.catch Ljava/lang/LinkageError;' "$CHECK_SVC" \
  || { echo "ERROR: catch(LinkageError) missing in DaxService.onCreate routes try" >&2; exit 1; }
N_CALLS="$(grep -c 'PackageManager;->setComponentEnabledSetting(Landroid/content/ComponentName;II)V' "$CHECK_APP")"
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
echo "smali diff saved to: $DIFF_OUT"
echo "OK"
