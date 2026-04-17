#!/usr/bin/env bash
# Bootstrap doc_api for the godot-pack-api skill.
#
# Sparse-clones the Godot source at a pinned tag and runs the XML-to-Markdown
# converter twice (once per language) to produce two per-class reference
# trees at:
#   doc_api/gdscript/    — primary reference (user is primarily GDScript)
#   doc_api/csharp/      — fallback reference (mixed-language projects)
#
# Idempotent: re-running is a no-op if both trees are already present.
# First run takes 30-60 seconds (sparse clone + 2x conversion).
#
# Windows note: safe to run under Git Bash on Windows 11. No POSIX-only
# features. Uses git, python3, and basic POSIX utilities.

set -euo pipefail

SKILL_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TOOLS_DIR="$SKILL_DIR/tools"
DOC_SOURCE="$SKILL_DIR/doc_source"
DOC_API="$SKILL_DIR/doc_api"

# Pinned Godot release. Bump this when the target project upgrades Godot.
# The doc_api will be regenerated on the next run after a bump.
GODOT_TAG="4.6.2-stable"

# ─── Idempotency check ────────────────────────────────────────
# Grep pattern is whitespace-tolerant because the manifest is written
# via cat-heredoc with a space after the colon (`"godot_tag": "..."`).
# A zero-whitespace pattern misses it and forces a pointless regeneration.
if [ -f "$DOC_API/gdscript/_common.md" ] && [ -f "$DOC_API/csharp/_common.md" ]; then
  if [ -f "$DOC_API/.manifest.json" ] && grep -q "\"godot_tag\":[[:space:]]*\"$GODOT_TAG\"" "$DOC_API/.manifest.json"; then
    echo "doc_api already bootstrapped at $DOC_API (both languages, pinned at $GODOT_TAG)"
    echo "Delete $DOC_API/ and re-run to regenerate."
    exit 0
  else
    echo "doc_api exists but manifest says it's pinned at a different Godot tag."
    echo "Regenerating against $GODOT_TAG..."
    rm -rf "$DOC_API"
  fi
fi

# ─── Prerequisites ────────────────────────────────────────────
command -v git >/dev/null 2>&1 || { echo "Error: git is required" >&2; exit 1; }

# Detect a working Python 3 interpreter. On Windows, `python3` is often
# the broken Microsoft Store App Execution Alias (exits 49 with a nag),
# while `python` is the real interpreter. Try each candidate with an
# actual `-c 'print(1)'` invocation to prove it executes.
PYTHON_CMD=""
for _py in python3 python "py -3"; do
  if eval "$_py --version" 2>&1 | grep -qE '^Python 3\.'; then
    if eval "$_py -c 'print(1)'" >/dev/null 2>&1; then
      PYTHON_CMD="$_py"
      break
    fi
  fi
done
if [ -z "$PYTHON_CMD" ]; then
  echo "Error: Python 3 is required but no working interpreter was found." >&2
  echo "       Tried: python3, python, py -3" >&2
  echo "       On Windows, check that python.exe is on PATH and that the" >&2
  echo "       Microsoft Store App Execution Alias for python3 is disabled." >&2
  exit 1
fi
echo "Using Python: $PYTHON_CMD ($($PYTHON_CMD --version 2>&1))"

echo "Bootstrapping doc_api for Godot $GODOT_TAG..."
echo "(first run takes 30-60 s: sparse clone + 2x conversion)"

# ─── Sparse clone at the pinned tag ───────────────────────────
# Core classes live in doc/classes/. Module-specific classes like
# MultiplayerSynchronizer, MultiplayerSpawner, @GDScript live in
# modules/<module>/doc_classes/. We need both.
if [ ! -d "$DOC_SOURCE/godot/doc/classes" ]; then
  mkdir -p "$DOC_SOURCE"
  echo "Cloning godotengine/godot @ $GODOT_TAG (sparse, blob-filtered)..."
  git clone --depth 1 --filter=blob:none --sparse --branch "$GODOT_TAG" \
    https://github.com/godotengine/godot.git "$DOC_SOURCE/godot"
fi

# Expand or reconfigure sparse-checkout to include both core and module
# doc XML. Uses --no-cone so we can match with wildcards. Safe to re-run;
# if the checkout is already configured, this is an idempotent no-op.
git -C "$DOC_SOURCE/godot" sparse-checkout init --no-cone 2>/dev/null || true
git -C "$DOC_SOURCE/godot" sparse-checkout set \
  'doc/classes/*.xml' \
  'modules/*/doc_classes/*.xml' >/dev/null

# ─── Verify tag pinning (drift detection) ─────────────────────
ACTUAL_TAG="$(git -C "$DOC_SOURCE/godot" describe --tags --exact-match HEAD 2>/dev/null || echo "<unknown>")"
if [ "$ACTUAL_TAG" != "$GODOT_TAG" ]; then
  echo "WARNING: cached Godot source is at $ACTUAL_TAG, expected $GODOT_TAG" >&2
  echo "         delete $DOC_SOURCE/ to force a fresh clone at the correct tag" >&2
fi

# ─── Consolidate core + module XML into a single staging dir ──
# The converter takes a single input dir, so we merge all class XML
# files from doc/classes/ and modules/*/doc_classes/ into one place
# before invoking it. This also lets a single run produce a single
# _common.md / _other.md index with every class in one view.
XML_STAGING="$DOC_SOURCE/xml_staging"
rm -rf "$XML_STAGING"
mkdir -p "$XML_STAGING"
cp "$DOC_SOURCE/godot/doc/classes"/*.xml "$XML_STAGING/" 2>/dev/null || true
# Each module has its own doc_classes; flatten them all into staging.
while IFS= read -r xml; do
  cp "$xml" "$XML_STAGING/"
done < <(find "$DOC_SOURCE/godot/modules" -type f -name '*.xml' -path '*/doc_classes/*' 2>/dev/null)

XML_DIR="$XML_STAGING"
XML_COUNT="$(find "$XML_DIR" -maxdepth 1 -name '*.xml' -type f 2>/dev/null | wc -l | tr -d ' ')"
if [ "$XML_COUNT" -lt 100 ]; then
  echo "Error: expected 800+ class XML files in $XML_DIR, found $XML_COUNT" >&2
  echo "The sparse clone may have failed or the Godot layout changed." >&2
  exit 1
fi
echo "Found $XML_COUNT class XML files (core + modules consolidated)."

# ─── Run the converter (once per language) ───────────────────
run_converter() {
  local lang="$1"
  local out="$DOC_API/$lang"
  mkdir -p "$out"
  echo "  -> $out"
  # PYTHONUTF8=1 forces Python's file I/O to UTF-8 regardless of locale.
  # Required on Windows where the default codec is cp1252 and cannot encode
  # characters like U+2192 that appear in Godot's class descriptions.
  PYTHONUTF8=1 PYTHONPATH="$TOOLS_DIR" $PYTHON_CMD "$TOOLS_DIR/godot_api_converter.py" \
    -i "$XML_DIR" \
    --split-dir "$out" \
    --class-desc full \
    --method-desc full \
    --property-desc full \
    --signal-desc full \
    --constant-desc full \
    --include-virtual \
    --full-signals \
    --lang "$lang"
}

echo "Generating doc_api/gdscript/ (primary language)..."
run_converter gdscript

echo "Generating doc_api/csharp/ (fallback language)..."
run_converter csharp

# ─── Manifest (version drift detection on subsequent runs) ────
GDSCRIPT_COUNT="$(find "$DOC_API/gdscript" -maxdepth 1 -name '*.md' -type f 2>/dev/null | wc -l | tr -d ' ')"
CSHARP_COUNT="$(find "$DOC_API/csharp" -maxdepth 1 -name '*.md' -type f 2>/dev/null | wc -l | tr -d ' ')"

cat > "$DOC_API/.manifest.json" <<MANIFEST
{
  "godot_tag": "$GODOT_TAG",
  "generated_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "languages": ["gdscript", "csharp"],
  "gdscript_files": $GDSCRIPT_COUNT,
  "csharp_files": $CSHARP_COUNT,
  "xml_input_files": $XML_COUNT
}
MANIFEST

echo ""
echo "doc_api ready at $DOC_API"
echo "  gdscript: $GDSCRIPT_COUNT files"
echo "  csharp:   $CSHARP_COUNT files"
echo "  manifest: $DOC_API/.manifest.json"
