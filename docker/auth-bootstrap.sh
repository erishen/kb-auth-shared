#!/bin/sh
# auth-bootstrap.sh —— 消费方站点的「认证引导」公共实现（math / chinese /
# history / medical-stats 四站 entrypoint 共用，2026-12-09 收敛）。
#
# 只定义函数、不做任何副作用；entrypoint 按 `set -eu` source 本文件后自行编排
# 策略（谁公开、何时关闭认证这类业务口径仍留在各站，不在本文件里统一）。
#
# 容器内路径：math / medical-stats 把 knowledge/shared COPY 到 /shared，
# chinese / history 到 /app/shared；各 entrypoint 用 AUTH_LIB 变量依次探测。
#
# 收敛掉的四份差异（此前是各写一遍）：
#   1. 中央让位：注入了 HTPASSWD_FILE 却读不到 → 一律拒绝启动，绝不回落本地生成
#   2. 哈希：alpine 走 openssl passwd -6，scratch 走 busybox cryptpw -m sha512
#   3. 随机密码：首次生成后持久化 0600，重启复用，绝不回显值
#   4. realm：只在首次创建、之后沿用（旧实现在 math/history 每次启动重置为 0，
#      会把 /logout 轮换值清掉 → 退出登录后重启容器又自动登进去）
#   5. 弱口令告警文案：统一为「少于 12 字符」一条

# ── 1. 集中身份让位前置 ────────────────────────────────────────────────
# 结果：CENTRAL_AUTH=1/0。注入但读不到 → exit 1（调用方无需再判）。
auth_central_prelude() {
  CENTRAL_AUTH=0
  if [ -n "${HTPASSWD_FILE:-}" ]; then
    if [ ! -r "$HTPASSWD_FILE" ]; then
      echo "[auth] HTPASSWD_FILE=$HTPASSWD_FILE 已注入但读不到（卷没挂上？路径写错？）—— 拒绝启动，不回落到本地生成" >&2
      exit 1
    fi
    CENTRAL_AUTH=1
    echo "[auth] 使用中央认证文件 $HTPASSWD_FILE，跳过本地 htpasswd 生成" >&2
  fi
}

# ── 2. 单账号哈希行 ────────────────────────────────────────────────────
# 用法：auth_hash_line USER PASS  → stdout "user:$6$hash"
# agent-httpd 只认 $5$/$6$/bcrypt，故固定 SHA-512。
auth_hash_line() {
  _u="$1"; _p="$2"
  if command -v openssl >/dev/null 2>&1; then
    _h="$(openssl passwd -6 -salt "$(openssl rand -hex 8)" "$_p")"
  elif [ -x /bin/busybox ]; then
    _h="$(printf '%s' "$_p" | /bin/busybox cryptpw -m sha512)"
  else
    _h="$(printf '%s' "$_p" | busybox cryptpw -m sha512)"
  fi
  printf '%s:%s\n' "$_u" "$_h"
}

# ── 3. 随机密码（首次生成并持久化，重启复用）───────────────────────────
# 用法：PASS="$(auth_random_password FILE)"  → stdout 明文密码，日志只报路径
auth_random_password() {
  _file="$1"
  if [ -s "$_file" ]; then
    cat "$_file"
    return 0
  fi
  if command -v openssl >/dev/null 2>&1; then
    _pass="$(openssl rand -hex 18)"
  else
    _pass="$(/bin/busybox tr -dc 'a-f0-9' </dev/urandom | /bin/busybox head -c 36)"
  fi
  printf '%s' "$_pass" > "$_file"
  chmod 600 "$_file" 2>/dev/null || /bin/busybox chmod 600 "$_file" 2>/dev/null || true
  echo "[auth] 未配置认证凭据 → 已自动生成随机密码并持久化($_file，权限 600)。首启密码见 docker logs。" >&2
  printf '%s' "$_pass"
}

# ── 4. realm 轮换计数（首次创建后不再重置）──────────────────────────────
# 用法：auth_realm_init DIR  → DIR/realm，导出 AUTH_REALM_FILE。
# 服务端与 entrypoint 同 uid（10001 或 root），0600 足够，不再 world-writable。
auth_realm_init() {
  _dir="$1"
  _file="$_dir/realm"
  [ -f "$_file" ] || printf '0\n' > "$_file"
  chmod 600 "$_file" 2>/dev/null || /bin/busybox chmod 600 "$_file" 2>/dev/null || true
  export AUTH_REALM_FILE="$_file"
}

# ── 5. 弱口令告警（只报事实，不回显密码）──────────────────────────────
# 用法：auth_warn_weak_password "$PASS"
auth_warn_weak_password() {
  if [ "${#1}" -lt 12 ]; then
    echo "[auth] 警告: LUME_AUTH_PASSWORD 少于 12 字符，公网部署前请更换为高强度随机密码。" >&2
  fi
  return 0
}
