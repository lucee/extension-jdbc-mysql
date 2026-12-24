#!/bin/bash
# LDEV-7223: fail the build when the extension's bundled maven folder is incomplete:
# - every bundled pom's <parent> pom must be bundled (recursively, as each bundled pom is checked)
# - every compile/runtime dependency (not optional, not test/provided/system/import) must be bundled:
#   the pom, plus the jar unless the dependency is <type>pom</type>
# Lucee would otherwise download the missing artifact on first use, and the driver could not be loaded offline.

MAVEN_DIR="$1"

if [ ! -d "$MAVEN_DIR" ]; then
    echo "✗ maven folder not found: $MAVEN_DIR"
    exit 1
fi

missing=0

tag() { echo "$1" | sed -n "s/.*<$2>[[:space:]]*\([^<]*[^<[:space:]]\)[[:space:]]*<\/$2>.*/\1/p" | head -1; }

# check_artifact <group> <artifact> <version> <type> <declared-in> <kind>
check_artifact() {
    local group="$1" artifact="$2" version="$3" type="$4" pom="$5" kind="$6"
    if [ -z "$group" ] || [ -z "$artifact" ] || [ -z "$version" ] || [[ "$version" == *'$'* ]]; then
        echo "✗ cannot verify $kind in $(basename "$pom"): $group:$artifact:$version"
        missing=1
        return
    fi
    local path="$MAVEN_DIR/$(echo "$group" | tr '.' '/')/$artifact/$version"
    if [ ! -f "$path/$artifact-$version.pom" ]; then
        echo "✗ $kind not bundled: $group:$artifact:$version (pom, declared in $(basename "$pom"))"
        missing=1
    elif [ "$type" != "pom" ] && [ ! -f "$path/$artifact-$version.jar" ]; then
        echo "✗ $kind not bundled: $group:$artifact:$version (jar, declared in $(basename "$pom"))"
        missing=1
    else
        echo "✓ bundled $kind: $group:$artifact:$version"
    fi
}

while read -r pom; do
    flat=$(tr -d '\n\r' < "$pom")

    # parent pom (only the pom is needed)
    parent=$(echo "$flat" | sed -n 's/.*\(<parent>.*<\/parent>\).*/\1/p')
    if [ -n "$parent" ]; then
        check_artifact "$(tag "$parent" groupId)" "$(tag "$parent" artifactId)" "$(tag "$parent" version)" "pom" "$pom" "parent"
    fi

    # direct dependencies only (dependencyManagement only declares versions, nothing is resolved from it)
    deps=$(echo "$flat" | sed 's/<dependencyManagement>.*<\/dependencyManagement>//' \
        | sed -n 's/.*<dependencies>\(.*\)<\/dependencies>.*/\1/p' \
        | sed 's/<dependency>/\n<dependency>/g' | grep '<dependency>')
    [ -z "$deps" ] && continue

    while read -r dep; do
        optional=$(tag "$dep" optional)
        scope=$(tag "$dep" scope)
        type=$(tag "$dep" type)
        [ -z "$type" ] && type=jar
        [ "$optional" = "true" ] && continue
        case "$scope" in test|provided|system|import) continue ;; esac
        check_artifact "$(tag "$dep" groupId)" "$(tag "$dep" artifactId)" "$(tag "$dep" version)" "$type" "$pom" "dependency"
    done <<< "$deps"
done < <(find "$MAVEN_DIR" -name "*.pom" -type f)

if [ $missing -ne 0 ]; then
    echo "Bundled maven folder is incomplete, the extension would need a download on first use"
    exit 1
fi
echo "Bundled maven folder is complete"
