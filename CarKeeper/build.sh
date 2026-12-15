#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$SCRIPT_DIR"
cd "$PROJECT_ROOT"
SCHEME="CarKeeper"
XCODE_PROJ="$PROJECT_ROOT/$SCHEME.xcodeproj"

FAST_MODE=false
CLEAN_BUILD=false
SKIP_LINT=false
SWIFTLINT_OPTS=""

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() { echo -e "${BLUE}[INFO]${NC} $*"; }
log_success() { echo -e "${GREEN}[OK]${NC} $*"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*"; }

for arg in "$@"; do
    case $arg in
        --fast)
            FAST_MODE=true
            SWIFTLINT_OPTS="--quiet"
            ;;
        --clean)
            CLEAN_BUILD=true
            ;;
        --no-lint)
            SKIP_LINT=true
            ;;
        *)
            log_error "Unknown argument: $arg"
            echo "Usage: ./build.sh [--fast] [--clean] [--no-lint]"
            exit 1
            ;;
    esac
done

echo "╔══════════════════════════════════════════════════════════════╗"
echo "║              长安车管家 — CarKeeper Build System            ║"
echo "╚══════════════════════════════════════════════════════════════╝"
echo ""
log_info "Project: $PROJECT_ROOT"
log_info "Scheme:  $SCHEME"
log_info "Fast:    $FAST_MODE | Clean: $CLEAN_BUILD | Lint: $([ "$SKIP_LINT" = true ] && echo "SKIPPED" || echo "ENABLED")"
echo ""

run_swiftlint() {
    log_info "Step 1/3: SwiftLint 检查..."

    if [ "$SKIP_LINT" = true ]; then
        log_warn "SwiftLint 检查已跳过（--no-lint）"
        return 0
    fi

    if ! command -v swiftlint &> /dev/null; then
        log_warn "本机没装 swiftlint —— 这一步**没有跑**"
        log_warn "CI 里它是硬墙（scan/swiftlintgate.py + 钉死版本），本地跳过不影响合并"
        log_warn "想本地也验：brew install swiftlint && swiftlint --version"
        return 0
    fi

    local gate="$SCRIPT_DIR/../scan/swiftlintgate.py"
    if [ ! -f "$gate" ]; then
        log_error "找不到门禁脚本：$gate"
        return 1
    fi

    local python_bin
    if command -v python3 &> /dev/null; then
        python_bin=python3
    else
        python_bin=python
    fi

    # 与 CI 同一把尺子：基线棘轮（只许收缩）。
    # 以前这里是 `swiftlint lint --strict`：历史欠债会把整个构建挡住，
    # 而没装 swiftlint 时又静默跳过 —— 两头都错（ADR-0014）。
    if ! "$python_bin" "$gate" $SWIFTLINT_OPTS; then
        log_error "SwiftLint 基线门禁没过（详见上面的输出）"
        log_error "新增违规要改代码；违规少了要跑：$python_bin $gate --update"
        return 1
    fi

    log_success "SwiftLint 基线门禁通过"
}

run_typecheck() {
    log_info "Step 2/3: Swift 类型检查..."
    
    if ! command -v xcodebuild &> /dev/null; then
        log_error "未安装 Xcode 命令行工具"
        log_error "请安装: xcode-select --install"
        return 1
    fi
    
    if command -v xcodegen &> /dev/null; then
        log_info "生成 Xcode 工程..."
        xcodegen generate
    else
        log_warn "未安装 xcodegen，使用现有工程（可能已过期）"
    fi

    local build_args=(
        -project "$XCODE_PROJ"
        -scheme "$SCHEME"
        -destination 'generic/platform=iOS Simulator'
        -quiet
        build-for-testing
    )

    if [ "$CLEAN_BUILD" = true ]; then
        log_info "执行 Clean..."
        xcodebuild clean -project "$XCODE_PROJ" -scheme "$SCHEME" > /dev/null 2>&1 || true
    fi
    
    local build_output
    build_output=$(xcodebuild "${build_args[@]}" 2>&1) || true
    
    local errors
    errors=$(echo "$build_output" | grep -E "^.*\.swift:[0-9]+:[0-9]+: error:" || true)
    
    if [ -n "$errors" ]; then
        echo "$errors" | head -30
        local error_count=$(echo "$errors" | wc -l | tr -d ' ')
        log_error "编译失败: 发现 $error_count 个错误"
        return 1
    fi
    
    local warnings
    warnings=$(echo "$build_output" | grep -E "warning:" || true)
    if [ -n "$warnings" ]; then
        local warning_count=$(echo "$warnings" | wc -l | tr -d ' ')
        log_warn "编译完成，发现 $warning_count 个警告"
    else
        log_success "Swift 类型检查通过"
    fi
    
    return 0
}

validate_xcassets() {
    log_info "Step 3/3: xcassets 图片尺寸校验..."
    
    local assets_dir="$PROJECT_ROOT/$SCHEME/Resources/Assets.xcassets"
    
    if [ ! -d "$assets_dir" ]; then
        log_warn "未找到 Assets.xcassets 目录"
        return 0
    fi
    
    local pass=true
    
    local icon_set="$assets_dir/AppIcon.appiconset"
    if [ -f "$icon_set/Contents.json" ]; then
        log_info "检查 AppIcon..."
        
        while IFS= read -r line; do
            if [[ "$line" =~ \"filename\" ]]; then
                local filename=$(echo "$line" | grep -o '"[^"]*\.png"' | tr -d '"' | tr -d '"')
                if [ -n "$filename" ]; then
                    local filepath="$icon_set/$filename"
                    if [ -f "$filepath" ]; then
                        local size
                        size=$(sips -g pixelWidth -g pixelHeight "$filepath" 2>/dev/null | grep -E "pixel(Width|Height)" | awk '{print $2}')
                        local width=$(echo "$size" | head -1)
                        local height=$(echo "$size" | sed -n '2p')
                        
                        if [ "$width" = "$height" ] && [ "$width" -gt 0 ]; then
                            log_success "  ✓ $filename ($width×$height)"
                        else
                            log_error "  ✗ $filename (尺寸不匹配: ${width}×${height})"
                            pass=false
                        fi
                    else
                        log_error "  ✗ $filename (文件不存在)"
                        pass=false
                    fi
                fi
            fi
        done < <(grep -E '"filename"|"size"' "$icon_set/Contents.json" | head -24)
    else
        log_warn "未找到 AppIcon.appiconset/Contents.json"
    fi
    
    if [ "$pass" = true ]; then
        log_success "xcassets 图片校验通过"
    else
        log_error "xcassets 图片校验失败"
        return 1
    fi
}

main() {
    local start_time=$(date +%s)
    
    run_swiftlint
    run_typecheck
    validate_xcassets
    
    local end_time=$(date +%s)
    local duration=$((end_time - start_time))
    
    echo ""
    echo "══════════════════════════════════════════════════════════════"
    log_success "构建完成! (耗时 ${duration}s)"
    echo ""
    log_info "下次运行: ./build.sh --clean (完整构建)"
    log_info "快速模式: ./build.sh --fast (跳过详细输出)"
}

main "$@"
