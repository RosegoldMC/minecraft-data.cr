#!/usr/bin/env bash
# Extract raw data from a Minecraft server+client jar into <work>/ for transform.cr.
#
# Usage: extract.sh <version> <work_dir>
#   Downloads server.jar + client.jar for <version> from Mojang's piston meta,
#   runs vanilla --reports, and pulls block tags + enchantments (server jar) and
#   en_us.json (client jar). Requires Java matching the version (26.3 -> Java 25),
#   curl, git, jq, unzip, and sha1sum or shasum.
#
#   Particle sources come from extremeheat/extracted_minecraft_data's client<version>
#   branch. If it doesn't exist yet, set DECOMPILED_FROM=<other version> to use that
#   version's branch; the particle and position-source classes must be byte-identical
#   in both client jars.
set -euo pipefail

VERSION="${1:?usage: extract.sh <version> <work_dir>}"
WORK="${2:?usage: extract.sh <version> <work_dir>}"
mkdir -p "$WORK"
cd "$WORK"

MANIFEST_URL="https://piston-meta.mojang.com/mc/game/version_manifest_v2.json"
DECOMPILED_REPO="https://github.com/extremeheat/extracted_minecraft_data.git"
REGISTRATION_CLASSES='^net/minecraft/(core/particles/ParticleTypes|world/level/gameevent/PositionSourceType)(\$[^/]*)?\.class$'

version_json() {
  local url
  url=$(jq -r --arg v "$1" '.versions[] | select(.id==$v) | .url' version_manifest.json | head -1)
  [ -n "$url" ] || { echo "version $1 not found in manifest" >&2; exit 1; }
  curl -fsS "$url" -o "$1.json"
}

sha1_hash() {
  if command -v sha1sum >/dev/null 2>&1; then
    sha1sum "$@" | cut -d' ' -f1
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 1 "$@" | cut -d' ' -f1
  else
    echo "need sha1sum or shasum" >&2
    return 1
  fi
}

fetch_jar() {
  local json=$1 kind=$2 dest=$3 sha1
  sha1=$(jq -r ".downloads.$kind.sha1" "$json")
  if [ ! -f "$dest" ]; then
    echo ">> Downloading $dest"
    mkdir -p "$(dirname "$dest")"
    curl -fsS "$(jq -r ".downloads.$kind.url" "$json")" -o "$dest.part"
    mv "$dest.part" "$dest"
  fi
  [ "$(sha1_hash "$dest")" = "$sha1" ] || { echo "$dest: SHA-1 does not match $json ($sha1)" >&2; exit 1; }
}

registration_class_hashes() {
  unzip -Z1 "$1" | { grep -E "$REGISTRATION_CLASSES" || true; } | sort | while read -r entry; do
    echo "$entry $(unzip -p "$1" "$entry" | sha1_hash)"
  done
}

echo ">> Resolving $VERSION from version manifest"
curl -fsS "$MANIFEST_URL" -o version_manifest.json
version_json "$VERSION"

REQ_JAVA=$(jq -r '.javaVersion.majorVersion' "$VERSION.json")
echo ">> Requires Java $REQ_JAVA; current: $(java -version 2>&1 | head -1)"

fetch_jar "$VERSION.json" server server.jar
fetch_jar "$VERSION.json" client client.jar

echo ">> Running vanilla --reports"
rm -rf generated
java -DbundlerMainClass=net.minecraft.data.Main -jar server.jar --reports >/dev/null 2>&1
rm -rf reports && cp -r generated/reports reports

echo ">> Locating inner (unbundled) server jar for data files"
INNER=$(unzip -Z1 server.jar | grep -E 'META-INF/versions/.*/server-.*\.jar' | head -1)
if [ -n "$INNER" ]; then
  unzip -o -q server.jar "$INNER" -d _inner
  DATA_JAR="_inner/$INNER"
else
  DATA_JAR="server.jar"   # non-bundled (older versions)
fi

echo ">> Extracting block + item tags + enchantments"
rm -rf jar-data && mkdir -p jar-data
( cd jar-data && unzip -o -q "../$DATA_JAR" 'data/minecraft/tags/block/*' 'data/minecraft/tags/item/*' 'data/minecraft/enchantment/*' )
# flatten to jar-data/tags/{block,item}/... and jar-data/enchantment/...
mv jar-data/data/minecraft/tags jar-data/tags
mv jar-data/data/minecraft/enchantment jar-data/enchantment
rm -rf jar-data/data

echo ">> Extracting en_us.json"
rm -rf lang && mkdir -p lang
unzip -o -q client.jar 'assets/minecraft/lang/en_us.json' -d _client
cp _client/assets/minecraft/lang/en_us.json lang/en_us.json

echo ">> Fetching Mojang-mapped particle registrations"
DECOMPILED_VERSION="${DECOMPILED_FROM:-$VERSION}"
if [ "$DECOMPILED_VERSION" = "$VERSION" ]; then
  status=0
  git ls-remote --exit-code --heads "$DECOMPILED_REPO" "client$VERSION" >/dev/null || status=$?
  if [ "$status" -eq 2 ]; then
    echo "$DECOMPILED_REPO has no client$VERSION branch." >&2
    candidate=$(git ls-remote --heads "$DECOMPILED_REPO" "client$VERSION-*" | sed 's|.*refs/heads/client||' |
      jq -Rnr --slurpfile manifest version_manifest.json \
        '[inputs] as $branches | $manifest[0].versions | map(select(.id as $id | $branches | index($id))) | max_by(.releaseTime) | .id // empty')
    [ -z "$candidate" ] || echo "Retry with DECOMPILED_FROM=$candidate; extraction checks that its registration classes match." >&2
  fi
  [ "$status" -eq 0 ] || exit 1
else
  echo ">> Checking that $DECOMPILED_VERSION has the same particle and position-source classes"
  version_json "$DECOMPILED_VERSION"
  fetch_jar "$DECOMPILED_VERSION.json" client "decompiled-from/$DECOMPILED_VERSION/client.jar"
  expected=$(registration_class_hashes client.jar)
  [ -n "$expected" ] || { echo "no registration classes found in client.jar" >&2; exit 1; }
  if [ "$expected" != "$(registration_class_hashes "decompiled-from/$DECOMPILED_VERSION/client.jar")" ]; then
    echo "particle or position-source classes differ between $VERSION and $DECOMPILED_VERSION; DECOMPILED_FROM=$DECOMPILED_VERSION cannot be used" >&2
    exit 1
  fi
fi
rm -rf decompiled
git clone -q --depth 1 --branch "client$DECOMPILED_VERSION" "$DECOMPILED_REPO" decompiled

echo ">> Done. Block tags: $(find jar-data/tags/block -name '*.json' | wc -l), enchantments: $(ls jar-data/enchantment/*.json | wc -l)"
