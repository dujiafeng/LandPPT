#!/bin/bash
# =============================================================================
# LandPPT ARM64 镜像构建脚本 (在 x86_64 Ubuntu 开发机上执行)
# 使用 docker buildx 交叉编译 linux/arm64 平台镜像并导出为 tar
# =============================================================================
#
# 前提条件:
#   1. 已安装 Docker 和 buildx 插件
#   2. QEMU 模拟支持: sudo apt install qemu-user-static binfmt-support
#   3. 项目源码在本目录下
#
# 用法:
#   bash scripts/build_for_arm.sh
#   bash scripts/build_for_arm.sh -t v1.0.0
#   bash scripts/build_for_arm.sh -n myregistry/landppt -t v1
#
# 国内网络加速 (可选):
#   bash scripts/build_for_arm.sh \
#     --apt-url http://mirrors.aliyun.com/debian \
#     --apt-security-url http://mirrors.aliyun.com/debian-security
# =============================================================================

set -e

# 默认参数
IMAGE_NAME="landppt"
TAG="arm64"
OUTPUT_DIR="./dist"
APT_DEBIAN_URL=""
APT_SECURITY_URL=""

# 解析参数
while [[ $# -gt 0 ]]; do
    case $1 in
        -n|--name)     IMAGE_NAME="$2"; shift 2 ;;
        -t|--tag)      TAG="$2"; shift 2 ;;
        -o|--output)   OUTPUT_DIR="$2"; shift 2 ;;
        --apt-url)     APT_DEBIAN_URL="$2"; shift 2 ;;
        --apt-security-url) APT_SECURITY_URL="$2"; shift 2 ;;
        -h|--help)
            echo "用法: $0 [-n NAME] [-t TAG] [-o DIR] [--apt-url URL] [--apt-security-url URL]"
            echo "  -n     镜像名称 (默认: landppt)"
            echo "  -t     镜像标签 (默认: arm64)"
            echo "  -o     输出目录 (默认: ./dist)"
            echo "  --apt-url          Debian 镜像源"
            echo "  --apt-security-url Debian 安全源"
            exit 0 ;;
        *) echo "未知参数: $1"; exit 1 ;;
    esac
done

# 定位项目根目录
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_ROOT"

FULL_IMAGE="${IMAGE_NAME}:${TAG}"
TAR_FILE="${OUTPUT_DIR}/${IMAGE_NAME//\//_}_${TAG}_arm64.tar"

echo "============================================"
echo " LandPPT ARM64 镜像构建"
echo "============================================"
echo ""
echo "  项目目录: $PROJECT_ROOT"
echo "  镜像:     $FULL_IMAGE"
echo "  输出:     $TAR_FILE"
echo ""

# 检查前置条件
if ! command -v docker &>/dev/null; then
    echo "错误: docker 未安装"
    exit 1
fi

if ! docker buildx version &>/dev/null; then
    echo "错误: docker buildx 不可用"
    echo "安装: sudo apt install docker-buildx-plugin"
    exit 1
fi

# 检查 QEMU 多架构支持
if ! ls /proc/sys/fs/binfmt_misc/qemu-aarch64 &>/dev/null 2>&1; then
    echo "警告: 未检测到 aarch64 QEMU 支持"
    echo "安装: sudo apt install qemu-user-static binfmt-support"
    echo "或执行: docker run --privileged --rm tonistiigi/binfmt --install arm64"
    echo ""
    read -p "是否继续? [y/N] " confirm
    [[ "$confirm" != "y" && "$confirm" != "Y" ]] && exit 1
fi

# 1. 确保输出目录存在
mkdir -p "$OUTPUT_DIR"

# 2. 创建/使用 buildx builder
BUILDER_NAME="landppt-arm-builder"
echo "[1/4] 准备 buildx builder..."

if docker buildx inspect "$BUILDER_NAME" &>/dev/null 2>&1; then
    echo "  使用已有 builder: $BUILDER_NAME"
    docker buildx use "$BUILDER_NAME"
else
    echo "  创建新 builder: $BUILDER_NAME"
    docker buildx create --name "$BUILDER_NAME" --driver docker-container --use
    docker buildx inspect --bootstrap
fi

# 3. 构建参数
BUILD_ARGS=(
    buildx build
    --platform linux/arm64
    --tag "$FULL_IMAGE"
    --builder "$BUILDER_NAME"
    --load
    --progress plain
)

# 添加镜像源
if [ -n "$APT_DEBIAN_URL" ]; then
    BUILD_ARGS+=(--build-arg "APT_DEBIAN_URL=$APT_DEBIAN_URL")
fi
if [ -n "$APT_SECURITY_URL" ]; then
    BUILD_ARGS+=(--build-arg "APT_SECURITY_URL=$APT_SECURITY_URL")
fi

BUILD_ARGS+=(.)

# 4. 执行构建
echo ""
echo "[2/4] 构建 ARM64 镜像 (预计 15-40 分钟)..."
echo "  docker ${BUILD_ARGS[*]}"
echo ""

docker "${BUILD_ARGS[@]}"

# 5. 导出镜像为 tar
echo ""
echo "[3/4] 导出镜像为 tar..."
docker save "$FULL_IMAGE" -o "$TAR_FILE"

# 6. 同时导出部署文件
DEPLOY_FILES=(
    "$SCRIPT_DIR/deploy_arm.sh"
    "$SCRIPT_DIR/deploy.env.example"
)

PACKAGE_DIR="${OUTPUT_DIR}/landppt_deploy"
mkdir -p "$PACKAGE_DIR"
cp "$TAR_FILE" "$PACKAGE_DIR/"
cp "${DEPLOY_FILES[@]}" "$PACKAGE_DIR/" 2>/dev/null || true
# 生成部署用 .env 初始文件
cp "$SCRIPT_DIR/deploy.env.example" "$PACKAGE_DIR/deploy.env" 2>/dev/null || true

# 打包成 tar.gz
ARCHIVE="${OUTPUT_DIR}/landppt_arm64_deploy.tar.gz"
tar -czf "$ARCHIVE" -C "$OUTPUT_DIR" "landppt_deploy"

# 统计
FILE_SIZE=$(du -sh "$TAR_FILE" | cut -f1)
ARCHIVE_SIZE=$(du -sh "$ARCHIVE" | cut -f1)

echo ""
echo "[4/4] 构建完成!"
echo ""
echo "  镜像 tar:   $TAR_FILE ($FILE_SIZE)"
echo "  部署包:     $ARCHIVE ($ARCHIVE_SIZE)"
echo ""
echo "============================================"
echo " 部署包内容:"
echo "============================================"
ls -lh "$PACKAGE_DIR/"
echo ""
echo "下一步: 将部署包传输到 ARM 服务器"
echo ""
echo "  scp $ARCHIVE user@arm-server:/opt/"
echo ""
echo "在 ARM 服务器上:"
echo "  cd /opt && tar xzf landppt_arm64_deploy.tar.gz && cd landppt_deploy"
echo "  vim deploy.env        # 修改配置"
echo "  sudo bash deploy_arm.sh"
echo ""
