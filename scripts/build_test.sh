#!/bin/bash
# Build the release targets that a Linux host can build, in containers that
# match CI. Windows and macOS are covered by .github/workflows/build-test.yml.
#
# usage: scripts/build_test.sh [linux|android|all]
#
# Builds the current working tree, uncommitted changes included. Nothing is
# written to the tree except logs in build/build_test/.
set -euo pipefail
cd "$(dirname "$0")/.."

case "${1:-all}" in
  all) targets=(linux android) ;;
  linux | android) targets=("$1") ;;
  *) echo "usage: $0 [linux|android|all]" >&2; exit 2 ;;
esac

command -v docker > /dev/null || { echo "docker is required" >&2; exit 1; }

for module in v2ray-core libv2raymobile hev-socks5-tunnel; do
  if [[ -z "$(ls -A "third_party/$module" 2> /dev/null)" ]]; then
    echo "third_party/$module is empty, run: git submodule update --init --recursive" >&2
    exit 1
  fi
done
if git submodule status --recursive | grep '^+'; then
  echo "warning: submodules above differ from the pinned commits that CI builds" >&2
fi

flutter_version="$(sed -n 's/.*"flutter": *"\([^"]*\)".*/\1/p' .fvmrc)"
logs="$PWD/build/build_test"
mkdir -p "$logs"
results="$(mktemp -d)"
trap 'rm -rf "$results"' EXIT

# Tracked files (submodules included) plus untracked files that are not ignored.
source_tar () {
  { git ls-files -z --recurse-submodules; git ls-files -z --others --exclude-standard; } \
    | while IFS= read -r -d '' file; do
        if [[ -e $file || -L $file ]]; then printf '%s\0' "$file"; fi
      done \
    | tar -c --no-recursion --null -T -
}

# Containers do not inherit the host's proxy, and Java ignores *_proxy.
env_args=()
java_options=""
add_proxy () {
  local name="$1" value="$2"
  [[ -n $value ]] || return 0
  env_args+=("$name=$value" "${name^^}=$value")
  if [[ $name != no_proxy && $value =~ ^https?://([^/@]*@)?([^:/]+):([0-9]+) ]]; then
    java_options+=" -D${name%_proxy}.proxyHost=${BASH_REMATCH[2]} -D${name%_proxy}.proxyPort=${BASH_REMATCH[3]}"
  fi
}
add_proxy http_proxy "${http_proxy:-${HTTP_PROXY:-}}"
add_proxy https_proxy "${https_proxy:-${HTTPS_PROXY:-}}"
add_proxy no_proxy "${no_proxy:-${NO_PROXY:-}}"
[[ -z $java_options ]] || env_args+=("JAVA_TOOL_OPTIONS=${java_options# }")
[[ -z ${GOPROXY:-} ]] || env_args+=("GOPROXY=$GOPROXY")

image () { echo "anyportal-build-test:$1-$flutter_version"; }

cells () {
  case "$1" in
    linux) echo linux ;;
    android) echo android-apilatest android-api28 ;;
  esac
}

run_target () {
  local target="$1"
  local mounts=(
    -v "$PWD/scripts/build_test/cells.sh:/cells.sh:ro"
    -v "$results:/results"
    -v "anyportal-build-test-$target-pub:/root/.pub-cache"
  )
  if [[ $target == android ]]; then
    mounts+=(
      -v anyportal-build-test-gradle:/root/.gradle
      -v anyportal-build-test-go:/root/go
      -v anyportal-build-test-go-build:/root/.cache/go-build
    )
  fi
  # shellcheck disable=SC2046
  source_tar | docker run --rm -i --network host "${env_args[@]/#/--env=}" "${mounts[@]}" "$(image "$target")" \
    bash /cells.sh "$target" $(cells "$target")
}

# Images share layers, so build them one after another, then run in parallel.
ready=()
for target in "${targets[@]}"; do
  rm -f "$logs/$target-image.log" "$logs/$target.log"
  echo "$target: preparing image, log: $logs/$target-image.log"
  build_args=()
  for arg in "${env_args[@]}"; do
    # Docker rejects build args that the stage does not declare.
    case "$arg" in
      GOPROXY=*) ;;
      JAVA_TOOL_OPTIONS=*) [[ $target != android ]] || build_args+=("--build-arg=$arg") ;;
      *) build_args+=("--build-arg=$arg") ;;
    esac
  done
  if docker build --network host --target "$target" "${build_args[@]}" \
    --build-arg "FLUTTER_VERSION=$flutter_version" \
    -t "$(image "$target")" scripts/build_test > "$logs/$target-image.log" 2>&1; then
    ready+=("$target")
  else
    echo "$target: image build failed" >&2
    tail -n 20 "$logs/$target-image.log" >&2
    for cell in $(cells "$target"); do echo "fail (image)" > "$results/$cell"; done
  fi
done

for target in "${ready[@]}"; do
  echo "$target: building, log: $logs/$target.log"
  run_target "$target" > "$logs/$target.log" 2>&1 &
done
wait

status=0
echo
for target in "${targets[@]}"; do
  for cell in $(cells "$target"); do
    result="$(cat "$results/$cell" 2> /dev/null || echo "fail (did not run)")"
    printf '%-20s %s\n' "$cell" "$result"
    [[ $result == pass ]] || status=1
  done
done
exit "$status"
