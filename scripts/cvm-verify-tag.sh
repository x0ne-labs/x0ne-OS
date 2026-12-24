#!/bin/bash
# The tag of a release run, held to what the run builds. Run by the verify-tag job of
# .github/workflows/cvm-release.yml in the checkout of the event; tried by make test-cvm-rebuild with a stub gh.
# GitHub marks a tag "verified" only if it is annotated and signed by a key registered on the tagger's account: a
# lightweight or unsigned tag stops here. The tag object is read through the ref, after the event: a ref moved in
# between gives another signed object. So the object must carry the tag name of this event and point at the
# commit checked out here, the one the next jobs build.
# Environment: TAG, GITHUB_REPOSITORY, and gh's own (GH_TOKEN). Exit 1 with an ::error:: line on any miss.
set -euo pipefail
: "${TAG:?TAG: the tag of the event}" "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY: owner/name}"
stop() { echo "::error::$*"; exit 1; }
obj=$(gh api "repos/${GITHUB_REPOSITORY}/git/ref/tags/${TAG}" --jq '.object.type + " " + .object.sha') || stop "gh could not read the ref of ${TAG}"
read -r type sha <<< "$obj"
[ "$type" = tag ] || stop "${TAG} is a lightweight tag"
[[ $sha =~ ^[0-9a-f]{40}$ ]] || stop "${TAG}: the ref names no tag object"
ans=$(gh api "repos/${GITHUB_REPOSITORY}/git/tags/${sha}" \
  --jq '[.tag, .object.type, .object.sha, (.verification.verified | tostring), .verification.reason] | join(" ")') || stop "gh could not read the tag object ${sha}"
read -r name ttype target verified reason <<< "$ans"
echo "signature: ${verified} ${reason}"
[ "$verified" = true ] || stop "${TAG} is not signed by a verified key"
[ "$name" = "$TAG" ] || stop "the signed tag object names ${name}, this run is for ${TAG}"
head=$(git rev-parse --verify -q 'HEAD^{commit}') || stop "no checkout here: nothing to hold the tag to"
[ "$ttype" = commit ] && [ "$target" = "$head" ] || stop "the signed tag points at ${ttype} ${target}, this run builds ${head}"
