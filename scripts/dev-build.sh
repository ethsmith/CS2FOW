#!/usr/bin/env bash
# Fast incremental Linux (SteamRT3) builds for development.
#
# Keeps one long-lived container whose dependencies (.build-deps/linux) and build tree (build-linux) live in Docker
# volumes, not on the Windows bind mount, so headers are read from the Linux filesystem and AMBuild only recompiles
# what changed.
#
#   scripts/dev-build.sh          incremental build; copies the plugin to build-dev/cs2fow.so
#   scripts/dev-build.sh full     the full verified pipeline (scripts/build.py: tests, ABI check, package)
#   scripts/dev-build.sh reset    remove the container and its volumes (next build starts clean)
set -euo pipefail
export MSYS_NO_PATHCONV=1

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -W 2>/dev/null || pwd)"
name=cs2fow-dev
image="$(python -c "import json,sys;print(json.load(open(sys.argv[1]))['steamrt3_image'])" "$repo/build-dependencies.json")"

if [[ "${1:-}" == "reset" ]]; then
  docker rm -f "$name" >/dev/null 2>&1 || true
  docker volume rm cs2fow-deps cs2fow-build >/dev/null 2>&1 || true
  echo "removed $name and its volumes"
  exit 0
fi

if [[ "$(docker inspect -f '{{.State.Running}}' "$name" 2>/dev/null || true)" != "true" ]]; then
  docker rm -f "$name" >/dev/null 2>&1 || true
  docker run -d --name "$name" \
    --volume "$repo:/work" \
    --volume cs2fow-deps:/work/.build-deps/linux \
    --volume cs2fow-build:/work/build-linux \
    --workdir /work "$image" sleep infinity >/dev/null
  docker exec "$name" git config --global --add safe.directory '*'
fi

if [[ "${1:-}" == "full" ]]; then
  docker exec "$name" python3 scripts/build.py --platform linux --skip-studio
  exit $?
fi

docker exec "$name" bash -euo pipefail -c '
  if [[ ! -d build-linux/.ambuild2 ]]; then
    python3 scripts/bootstrap.py --platform linux
    cd build-linux
    CC=gcc CXX=g++ PYTHONPATH=/work/.build-deps/linux/ambuild python3 /work/configure.py \
      --hl2sdk-root /work/.build-deps/linux \
      --hl2sdk-manifests /work/.build-deps/linux/hl2sdk-manifests \
      --mms-path /work/.build-deps/linux/metamod-source
    cd ..
  fi
  cd build-linux
  # AMBuild can deadlock on a dead worker after a compile error, so stop it as soon as it reports the failure.
  PYTHONPATH=/work/.build-deps/linux/ambuild python3 -c "from ambuild2.run import cli_run; cli_run()" 2>&1 |
    while IFS= read -r line; do
      printf "%s\n" "$line"
      if [[ "$line" == "Build failed:"* ]]; then pkill -f ambuild2.run || true; fi
    done
'
mkdir -p "$repo/build-dev"
docker cp "$name:/work/build-linux/cs2fow/linux-x86_64/cs2fow.so" "$repo/build-dev/cs2fow.so" >/dev/null
echo "built build-dev/cs2fow.so"
