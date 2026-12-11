#!/bin/sh
# 统一的 lume 静态二进制取包脚本（各站点 Dockerfile 的 lume-fetch 阶段共用）。
#
# 为什么抽出来：七个 Dockerfile 原来各自写了一段 curl GitHub Release 的 RUN，
# 于是「本地包优先 + sha256 校验 + 版本护栏」只能在 medical-stats 一处实现，
# 弱网/离线构建能力没法复用。现在所有站点都执行同一份逻辑，改一处即全站生效。
#
# 输入（环境变量）：
#   LUME_VERSION   必填，`v0.15.3` 或 `0.15.3` 都接受
#   TARGETARCH     必填，buildx 注入；amd64→x64、arm64→arm64
#   LUME_LOCAL_DIR 可选，默认 /local，目录里放 lume-static.tar.gz（及可选 .sha256）
#   LUME_OUT       可选，默认 /out/lume
#
# 本地包优先：目录里有 lume-static.tar.gz 就不再连 GitHub；有 .sha256 时逐字节校验。
# 最后一定用 `--version` 和 LUME_VERSION 对一遍——这不是形式主义：仓库里
# work/lume/*/vendor 的静态包实际是 0.12.2，没有这道护栏就会静默把旧引擎打进镜像。
#
# 包内布局须与 Release 一致：lume-linux-<carch>-static/bin/lume
set -eu

ver=${LUME_VERSION:?LUME_VERSION 未设置}
out=${LUME_OUT:-/out/lume}
local_dir=${LUME_LOCAL_DIR:-/local}

case "${TARGETARCH:-}" in
    amd64) carch=x64 ;;
    arm64) carch=arm64 ;;
    "") echo "[lume] TARGETARCH 为空（请在 Dockerfile 里 ARG TARGETARCH 并传给本阶段）" >&2; exit 1 ;;
    *) carch=$TARGETARCH ;;
esac

asset="lume-linux-${carch}-static"
mkdir -p "$(dirname "$out")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

pkg=""
for cand in "$local_dir/lume-static.tar.gz" "$local_dir/${asset}.tar.gz"; do
    if [ -f "$cand" ]; then pkg=$cand; break; fi
done

if [ -n "$pkg" ]; then
    echo "[lume] 使用本地包：$pkg"
    if [ -f "$pkg.sha256" ]; then
        want_sum=$(cut -d' ' -f1 "$pkg.sha256")
        got_sum=$(sha256sum "$pkg" | cut -d' ' -f1)
        [ "$want_sum" = "$got_sum" ] || {
            echo "[lume] 本地包 sha256 不符：期望 $want_sum，实际 $got_sum" >&2
            exit 1
        }
        echo "[lume] sha256 校验通过"
    else
        echo "[lume] 未提供 .sha256，跳过完整性校验（生产环境建议补上）"
    fi
    tar -xzf "$pkg" -C "$work"
else
    echo "[lume] 本地无包，从 GitHub Release 取 $ver（$carch）"
    base="https://github.com/erishen/lume/releases/download/${ver}"
    curl -fsSL --retry 3 --retry-delay 2 -o "$work/l.tgz" "${base}/${asset}.tar.gz"
    curl -fsSL --retry 3 -o "$work/l.sha" "${base}/${asset}.sha256"
    (cd "$work" && sed "s|${asset}.tar.gz|l.tgz|" l.sha | sha256sum -c -)
    tar -xzf "$work/l.tgz" -C "$work"
fi

src="$work/${asset}/bin/lume"
if [ ! -f "$src" ]; then
    echo "[lume] 包里找不到 $asset/bin/lume —— 本地包架构与 TARGETARCH=$TARGETARCH 不匹配" >&2
    echo "[lume] 包内顶层目录：$(ls "$work" | tr '\n' ' ')" >&2
    exit 1
fi
install -m 0755 "$src" "$out"

got=$("$out" --version | sed 's/.*lume //')
want=${ver#v}
if [ "$got" != "$want" ]; then
    echo "[lume] 版本不符：包内 $got，期望 $want" >&2
    exit 1
fi
echo "[lume] 就绪：$got → $out"
