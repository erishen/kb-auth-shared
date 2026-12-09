#!/bin/sh
# verify-sync.sh —— 回答「我改了 shared/，线上（镜像里）生效了吗」
#
# 用法（在 knowledge/ 或任意目录）：
#   sh shared/docker/verify-sync.sh
#   sh shared/docker/verify-sync.sh math:latest=/shared chinese:latest=/app/shared
#
# 逐个比对「宿主 knowledge/shared/abac.lume 的 sha256」与「镜像内该文件的 sha256」。
# 不一致 = 镜像里的引擎是旧快照，必须 `make docker-build` / `docker compose build`
# 重建后才会生效（compose 绑挂不在设计里：ECS 部署只带镜像 + compose + .env）。
set -eu

HERE="$(cd "$(dirname "$0")" && pwd)"
KNOW="$(cd "$HERE/../.." && pwd)"   # knowledge/shared/docker → knowledge/

sha_of_file() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

if [ "$#" -eq 0 ]; then
  set -- math:latest=/shared chinese:latest=/app/shared history:latest=/app/shared \
         medical-stats:latest=/shared kb-admin:latest=/app/shared kb-abac:latest=/app/shared
fi

HOST_SHA="$(sha_of_file "$KNOW/shared/abac.lume")"
echo "host  $KNOW/shared/abac.lume  $HOST_SHA"

fail=0
for spec in "$@"; do
  img="${spec%%=*}"
  base="${spec#*=}"
  if [ "$img" = "$spec" ]; then
    echo "用法: IMAGE=/容器内shared目录（例如 math:latest=/shared）" >&2
    exit 2
  fi
  img_sha="$(docker run --rm --entrypoint /bin/busybox "$img" sha256sum "$base/abac.lume" 2>/dev/null | cut -d' ' -f1)"
  if [ -z "$img_sha" ]; then
    img_sha="$(docker run --rm --entrypoint /bin/sh "$img" -c "sha256sum $base/abac.lume" 2>/dev/null | cut -d' ' -f1)"
  fi
  if [ -z "$img_sha" ]; then
    # kb-abac / kb-admin 是纯 scratch（无 busybox/sh），用 docker cp 取文件到宿主再算。
    tmpd="$(mktemp -d)"; cid="$(docker create "$img")"
    if docker cp "$cid:$base/abac.lume" "$tmpd/abac.lume" >/dev/null 2>&1; then
      img_sha="$(sha_of_file "$tmpd/abac.lume")"
    fi
    docker rm -f "$cid" >/dev/null 2>&1 || true
    rm -rf "$tmpd"
  fi
  if [ "$img_sha" = "$HOST_SHA" ]; then
    echo "OK    $img  $base/abac.lume"
  else
    echo "DIFF  $img  $base/abac.lume  ${img_sha:-<读不到>}  → 需要重建镜像" >&2
    fail=1
  fi
done

exit "$fail"
