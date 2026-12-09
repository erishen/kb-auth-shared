#!/bin/sh
# llm-gateway.sh —— LLM 上游地址的「宿主视角 → 容器视角」改写（四站共用）。
#
# 背景：宿主的 .env 里 LLM_API_URL 写 http://localhost:19070/...（给 make dev 用），
# 但容器里的 localhost 是容器自己。此前四个站点各写一遍，手法两样：
#   - math / chinese / history 在 compose 里硬编码 host.docker.internal，代价是
#     「换网关要改 compose」，且 .env 里的配置对容器完全无效（改了不生效）；
#   - medical-stats 在 entrypoint 里 case 改写（正确姿势，但只此一份）。
# 现在统一为：compose 只透传 ${LLM_API_URL:-<默认>}，entrypoint 调本函数把
# loopback 主机换成 host.docker.internal（compose 已配 extra_hosts）。
#
# 只定义函数、无副作用；entrypoint 先探测 source：
#   /app/shared/docker/llm-gateway.sh（chinese/history）或
#   /shared/docker/llm-gateway.sh（math/medical-stats）
# 注意 scratch 版 busybox 无 sed，故用 case + 参数展开。

# ── 改写 LLM_API_URL 的 loopback 主机 ────────────────────────────────────
# 支持 http/https + localhost/127.0.0.1；其余地址（已写 host.docker.internal、
# 局域网 IP、远程域名）原样保留。未设置时直接返回，交给上层决定默认值。
llm_gateway_normalize() {
  if [ -z "${LLM_API_URL:-}" ]; then
    return 0
  fi
  case "$LLM_API_URL" in
    http://localhost*)  LLM_API_URL="http://host.docker.internal${LLM_API_URL#http://localhost}" ;;
    https://localhost*) LLM_API_URL="https://host.docker.internal${LLM_API_URL#https://localhost}" ;;
    http://127.0.0.1*)  LLM_API_URL="http://host.docker.internal${LLM_API_URL#http://127.0.0.1}" ;;
    https://127.0.0.1*) LLM_API_URL="https://host.docker.internal${LLM_API_URL#https://127.0.0.1}" ;;
  esac
  export LLM_API_URL
}
