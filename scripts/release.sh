#!/usr/bin/env bash
# One way to release every product in release/products.json.
#   scripts/release.sh list
#   scripts/release.sh start <product> <x.y.z> [--skip-tests]   release branch from develop, version bump, tests, PR to main
#   scripts/release.sh tag <product>                            after that PR is merged: tag main, which starts the deploy
set -euo pipefail
cd "$(dirname "$0")/.."

MANIFEST=release/products.json
command="${1:-}"
product() { jq -e --arg id "$1" '.products[] | select(.id == $id)' "$MANIFEST" 2>/dev/null || { echo "Unknown product: $1. Run: scripts/release.sh list" >&2; exit 2; }; }
field() { jq -r --arg key "$2" '.[$key] // empty' <<<"$1"; }
# The version a product has in a given tree: an app's is in the manifest, a service's in its package.json.
version_at() { # <ref> <product json>
  if [[ "$(field "$2" kind)" == "service" ]]; then git show "$1:$(field "$2" versionFile)" | jq -r .version
  else git show "$1:$MANIFEST" | jq -r --arg id "$(field "$2" id)" '.products[] | select(.id == $id) | .currentVersion'; fi
}

case "$command" in
  list)
    git fetch -q origin develop 2>/dev/null || true
    jq -c '.products[]' "$MANIFEST" | while read -r p; do
      printf '%-24s %-8s %-8s %s<version>\n' "$(field "$p" id)" "$(field "$p" kind)" "$(version_at HEAD "$p")" "$(field "$p" tagPrefix)"
    done
    ;;

  start)
    id="${2:-}"; version="${3:-}"; skip_tests="${4:-}"
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Usage: scripts/release.sh start <product> <x.y.z> [--skip-tests]" >&2; exit 2; }
    p="$(product "$id")"; kind="$(field "$p" kind)"; path="$(field "$p" path)"
    git diff --cached --quiet || { echo "There are staged changes: commit or unstage them first." >&2; exit 2; }
    git fetch -q origin develop
    git checkout -q -b "release/$id-$version" origin/develop
    current="$(version_at HEAD "$p")"
    [[ "$current" != "$version" ]] || { echo "$id is already at $version." >&2; exit 2; }
    echo "Releasing $(field "$p" name): $current -> $version"

    if [[ "$kind" == "service" ]]; then
      (cd "$path" && npm version "$version" --no-git-tag-version >/dev/null)
      git add "$path/package.json"; [[ ! -f "$path/package-lock.json" ]] || git add "$path/package-lock.json"
    else
      # Every place the app states its version: Info.plists, the Xcode project, and project.yml where it has one.
      c="${current//./\\.}"
      while IFS= read -r file; do
        perl -pi -e "s{<string>$c</string>}{<string>$version</string>}g; s{MARKETING_VERSION = $c;}{MARKETING_VERSION = $version;}g; s{MARKETING_VERSION: \"$c\"}{MARKETING_VERSION: \"$version\"}g; s{'MARKETING_VERSION' => '$c'}{'MARKETING_VERSION' => '$version'}g" "$file"
        git add "$file"
      done < <(grep -rlE "<string>$c</string>|MARKETING_VERSION = $c;|MARKETING_VERSION: \"$c\"|'MARKETING_VERSION' => '$c'" "$path" --include=Info.plist --include=project.pbxproj --include=project.yml --include=add_mac_target.rb | grep -v '/build/')
      jq --arg id "$id" --arg v "$version" '(.products[] | select(.id == $id) | .currentVersion) = $v' "$MANIFEST" > "$MANIFEST.tmp" && mv "$MANIFEST.tmp" "$MANIFEST"
      bash scripts/release_manifest.sh
      git add "$MANIFEST" release/apps.json release/services.json
      notes="$(field "$p" whatsNew)"
      if [[ -n "$notes" ]] && ! grep -q "\"$version\"" "$notes"; then
        echo "Add the What's New entry for $version to $notes, then run:" >&2
        echo "  git add $notes && scripts/release.sh continue $id" >&2
        exit 3
      fi
      [[ -z "$notes" ]] || git add "$notes"
    fi
    exec "$0" continue "$id" "$skip_tests"
    ;;

  continue)
    id="${2:-}"; skip_tests="${3:-}"
    p="$(product "$id")"
    branch="$(git rev-parse --abbrev-ref HEAD)"; version="${branch##*-}"
    [[ "$branch" == "release/$id-$version" ]] || { echo "Not on a release branch of $id (on $branch)." >&2; exit 2; }
    notes="$(field "$p" whatsNew)"
    if [[ -n "$notes" ]]; then grep -q "\"$version\"" "$notes" || { echo "$notes has no entry for $version." >&2; exit 3; }; git add "$notes"; fi
    if [[ "$skip_tests" != "--skip-tests" ]]; then (cd "$(field "$p" path)" && eval "$(field "$p" testCommand)"); fi
    git commit -q -m "Release $(field "$p" name) $version"
    # RELEASE_DRY_RUN=1 stops here: the branch and commit exist locally, nothing is pushed.
    if [[ -n "${RELEASE_DRY_RUN:-}" ]]; then git show --stat --format='%s' HEAD; exit 0; fi
    git push -q -u origin "$branch"
    gh pr create --base main --title "Release $(field "$p" name) $version" \
      --body "Release branch made by \`scripts/release.sh start $id $version\`. After the merge: \`scripts/release.sh tag $id\`."
    ;;

  tag)
    id="${2:-}"; p="$(product "$id")"
    git fetch -q origin main --tags
    version="$(version_at origin/main "$p")"; tag="$(field "$p" tagPrefix)$version"
    ! git rev-parse -q --verify "refs/tags/$tag" >/dev/null || { echo "$tag already exists: is the release PR merged?" >&2; exit 2; }
    git tag "$tag" origin/main
    git push -q origin "refs/tags/$tag"
    echo "Tagged $tag on main. The deploy starts from the tag."
    ;;

  *)
    sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2
    ;;
esac
