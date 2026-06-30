#!/usr/bin/env bash
# Usage: update-secure-rebuild-config.sh <source_tag> <release_tag> <release_number> <editions>
# editions set by the comma: "","-ee","-de" или "-ee","-de"
#
# Example: ./update-secure-rebuild-config.sh 9.4.0.81 9.4.0.1 1 '["","-ee","-de"]'

set -euo pipefail

SOURCE_TAG="$1"
RELEASE_TAG="$2"
RELEASE_NUMBER="$3"
EDITIONS="$4"
CONFIG="${CONFIG:-.github/secure-rebuild.json}"

MINOR="${RELEASE_TAG%.*}"
SHORTER="${MINOR%.*}"

if [ "${RELEASE_NUMBER}" = "1" ]; then
  jq --arg src  "${SOURCE_TAG}" \
     --arg rel  "${RELEASE_TAG}" \
     --arg s1   "${MINOR}" \
     --arg s2   "${SHORTER}" \
     --argjson eds "${EDITIONS}" \
  '
    .releases = {
      current: {
        source_tag:  $src,
        release_tag: $rel,
        short_tags:  [$s1, $s2],
        editions:    $eds
      },
      previous: .releases.current
    }
  ' "${CONFIG}" > "${CONFIG}.tmp"
else
  jq --arg src "${SOURCE_TAG}" \
     --arg rel "${RELEASE_TAG}" \
     --arg s1  "${MINOR}" \
     --arg s2  "${SHORTER}" \
     --argjson eds "${EDITIONS}" \
  '
    .releases.current = {
      source_tag:  $src,
      release_tag: $rel,
      short_tags:  [$s1, $s2],
      editions:    $eds
    }
  ' "${CONFIG}" > "${CONFIG}.tmp"
fi

mv "${CONFIG}.tmp" "${CONFIG}"

echo "Updated ${CONFIG}:"
cat "${CONFIG}"
