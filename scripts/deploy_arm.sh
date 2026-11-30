#!/bin/bash
# =============================================================================
# LandPPT ARM64 离线部署脚本 (在 ARM 服务器上执行)
# 仅使用 docker 命令，无需 docker-compose
# =============================================================================
#
# 前提:
#   - ARM64 服务器已安装 docker
#   - GBase 8c 已在宿主机运行 (端口 5432)
#   - 已通过 scp/U盘 将以下文件传到服务器同一目录:
#       landppt_arm64.tar       (镜像包)
#       deploy_arm.sh           (本脚本)
#       deploy.env              (配置文件，从 deploy.env.example 复制修改)
#
# 用法:
#   sudo bash deploy_arm.sh              # 首次部署
#   sudo bash deploy_arm.sh --upgrade    # 升级镜像(保留数据卷)
#   sudo bash deploy_arm.sh --stop       # 停止服务
#   sudo bash deploy_arm.sh --logs       # 查看日志
#   sudo bash deploy_arm.sh --restart    # 重启服务
# =============================================================================

set -e

# 颜色
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log()  { echo -e "${GREEN}[$(date '+%H:%M:%S')] $1${NC}"; }
warn() { echo -e "${YELLOW}[$(date '+%H:%M:%S')] WARNING: $1${NC}"; }
error(){ echo -e "${RED}[$(date '+%H:%M:%S')] ERROR: $1${NC}"; }
info() { echo -e "${BLUE}[$(date '+%H:%M:%S')] $1${NC}"; }

# 常量
CONTAINER_NAME="landppt"
NETWORK_NAME="landppt_net"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
IMAGE_TAR="${SCRIPT_DIR}/landppt_arm64.tar"
IMAGE_TAG="landppt:arm64"
ENV_FILE="${SCRIPT_DIR}/deploy.env"
DATA_DIR="${SCRIPT_DIR}/data"

# =============================================================================
# 参数解析
# =============================================================================
ACTION="deploy"
for arg in "$@"; do
    case "$arg" in
        --upgrade)  ACTION="upgrade" ;;
        --stop)     ACTION="stop" ;;
        --logs)     ACTION="logs" ;;
        --restart)  ACTION="restart" ;;
        --status)   ACTION="status" ;;
        *)          ACTION="deploy" ;;
    esac
done

# =============================================================================
# 停止服务
# =============================================================================
do_stop() {
    log "停止 LandPPT..."
    docker stop "$CONTAINER_NAME" 2>/dev/null && log "已停止" || warn "容器未运行"
    docker rm "$CONTAINER_NAME" 2>/dev/null || true
}

# =============================================================================
# 查看日志
# =============================================================================
do_logs() {
    docker logs -f --tail 100 "$CONTAINER_NAME"
}

# =============================================================================
# 重启
# =============================================================================
do_restart() {
    log "重启 LandPPT..."
    docker restart "$CONTAINER_NAME" && log "已重启" || error "容器不存在，请先执行部署"
}

do_status() {
    docker ps --filter "name=${CONTAINER_NAME}" --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
}

# =============================================================================
# 部署/升级
# =============================================================================
do_deploy() {
    echo ""
    info "╔══════════════════════════════════════════╗"
    info "║       LandPPT ARM64 离线部署             ║"
    info "╚══════════════════════════════════════════╝"
    echo ""

    # 检查 docker
    if ! command -v docker &>/dev/null; then
        error "docker 未安装"
        exit 1
    fi
    log "Docker: $(docker --version)"

    # 检查配置文件
    if [ ! -f "$ENV_FILE" ]; then
        error "配置文件不存在: $ENV_FILE"
        error "请复制 deploy.env.example 为 deploy.env 并修改配置"
        exit 1
    fi
    log "配置文件: $ENV_FILE"

    # 加载镜像
    if [ -f "$IMAGE_TAR" ]; then
        log "加载镜像: $IMAGE_TAR ..."
        docker load -i "$IMAGE_TAR"
        log "镜像加载完成"
    else
        # 检查镜像是否已存在本地
        if ! docker image inspect "$IMAGE_TAG" &>/dev/null; then
            error "镜像文件不存在: $IMAGE_TAR"
            error "且本地无 $IMAGE_TAG 镜像"
            exit 1
        fi
        log "使用已有本地镜像: $IMAGE_TAG"
    fi

    # 停止旧容器
    if docker ps -a --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        log "停止并移除旧容器..."
        docker stop "$CONTAINER_NAME" 2>/dev/null || true
        docker rm "$CONTAINER_NAME" 2>/dev/null || true
    fi

    # 创建网络 (幂等)
    if ! docker network inspect "$NETWORK_NAME" &>/dev/null; then
        log "创建网络: $NETWORK_NAME"
        docker network create "$NETWORK_NAME"
    fi

    # 加载环境变量
    set -a
    source "$ENV_FILE"
    set +a

    # 创建数据目录
    mkdir -p "${DATA_DIR}/artifacts" \
             "${DATA_DIR}/uploads" \
             "${DATA_DIR}/cache" \
             "${DATA_DIR}/reports"

    # 启动容器
    log "启动 LandPPT 容器..."
    docker run -d \
        --name "$CONTAINER_NAME" \
        --restart unless-stopped \
        --network "$NETWORK_NAME" \
        --add-host=host.docker.internal:host-gateway \
        --shm-size "${LANDPPT_SHM_SIZE:-2gb}" \
        -p "${LANDPPT_PORT:-8000}:8000" \
        -v "${ENV_FILE}:/app/.env" \
        -v "${DATA_DIR}/artifacts:/app/data" \
        -v "${DATA_DIR}/uploads:/app/uploads" \
        -v "${DATA_DIR}/cache:/app/temp" \
        -v "${DATA_DIR}/reports:/app/research_reports" \
        -e "HOST=0.0.0.0" \
        -e "PORT=8000" \
        -e "WORKERS=${WORKERS:-2}" \
        -e "RELOAD=false" \
        -e "LOG_LEVEL=${LOG_LEVEL:-info}" \
        -e "SECRET_KEY=${SECRET_KEY:-change-me-in-production}" \
        -e "DATABASE_URL=${DATABASE_URL}" \
        -e "TASK_EXECUTION_MODE=${TASK_EXECUTION_MODE:-inline}" \
        -e "STORAGE_BACKEND=${STORAGE_BACKEND:-local}" \
        -e "LOCAL_STORAGE_ROOT=${LOCAL_STORAGE_ROOT:-/app/data/artifacts}" \
        -e "CACHE_BACKEND=${CACHE_BACKEND:-memory}" \
        -e "LANDPPT_BOOTSTRAP_ADMIN_ENABLED=${LANDPPT_BOOTSTRAP_ADMIN_ENABLED:-true}" \
        -e "LANDPPT_BOOTSTRAP_ADMIN_USERNAME=${LANDPPT_BOOTSTRAP_ADMIN_USERNAME:-admin}" \
        -e "LANDPPT_BOOTSTRAP_ADMIN_PASSWORD=${LANDPPT_BOOTSTRAP_ADMIN_PASSWORD:-admin123}" \
        -e "LANDPPT_AUTO_MIGRATE_ON_STARTUP=${LANDPPT_AUTO_MIGRATE_ON_STARTUP:-true}" \
        -e "DEFAULT_AI_PROVIDER=${DEFAULT_AI_PROVIDER:-}" \
        -e "OPENAI_API_KEY=${OPENAI_API_KEY:-}" \
        -e "OPENAI_BASE_URL=${OPENAI_BASE_URL:-}" \
        -e "OPENAI_MODEL=${OPENAI_MODEL:-}" \
        -e "ANTHROPIC_API_KEY=${ANTHROPIC_API_KEY:-}" \
        -e "GOOGLE_API_KEY=${GOOGLE_API_KEY:-}" \
        -e "OLLAMA_BASE_URL=${OLLAMA_BASE_URL:-}" \
        -e "ENABLE_LOCAL_MODELS=${ENABLE_LOCAL_MODELS:-false}" \
        "$IMAGE_TAG"

    # 等待启动
    log "等待服务启动..."
    local max_wait=60
    local waited=0
    while [ $waited -lt $max_wait ]; do
        if curl -sf "http://localhost:${LANDPPT_PORT:-8000}/health" >/dev/null 2>&1; then
            echo ""
            log "========================================"
            log " 部署成功!"
            log "========================================"
            log " 访问地址: http://$(hostname -I | awk '{print $1}'):${LANDPPT_PORT:-8000}/web"
            log " API 文档: http://$(hostname -I | awk '{print $1}'):${LANDPPT_PORT:-8000}/docs"
            log ""
            log " 管理命令:"
            log "   查看日志: bash deploy_arm.sh --logs"
            log "   重启服务: bash deploy_arm.sh --restart"
            log "   停止服务: bash deploy_arm.sh --stop"
            log "   升级镜像: bash deploy_arm.sh --upgrade"
            log "========================================"
            return 0
        fi
        sleep 2
        waited=$((waited + 2))
        printf "  %ds / %ds\r" "$waited" "$max_wait"
    done

    echo ""
    warn "启动超时 (${max_wait}s)，请检查日志: docker logs $CONTAINER_NAME"
    warn "常见问题: GBase 8c 连接失败 (密码认证/网络)"
    return 1
}

# =============================================================================
# 主流程
# =============================================================================
case "$ACTION" in
    stop)    do_stop ;;
    logs)    do_logs ;;
    restart) do_restart ;;
    status)  do_status ;;
    deploy|upgrade)
        do_deploy
        ;;
    *)
        error "未知参数: $ACTION"
        echo "用法: bash deploy_arm.sh [--upgrade|--stop|--logs|--restart|--status]"
        exit 1
        ;;
esac
