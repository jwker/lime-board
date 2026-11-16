#!/usr/bin/env bash
# 不开 Xcode 也能构建、安装、启动。用法：scripts/run.sh
set -euo pipefail

cd "$(dirname "$0")/.."

PROJECT=LimeBoard.xcodeproj
DERIVED=build/DerivedData
# bundle id 从构建产物里读，避免和工程设置漂移后启动到旧版本
bundle_ios() {
  local config="${1:-Debug}"
  local product value
  for product in "$config-iphonesimulator" "$config-iphoneos"; do
    value=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" \
      "$DERIVED/Build/Products/$product/LimeBoard.app/Info.plist" 2>/dev/null) || continue
    echo "$value"
    return
  done
  echo "com.jiangweiku.limeboard"
}

usage() {
  cat <<'USAGE'
用法：scripts/run.sh <命令> [参数]

命令：
  mac                 构建并启动 macOS 版（增量 3~5 秒，调界面最快）
  mac-release         同上，但用 Release 配置：连生产容器的开发环境
  sim [设备名] [参数]  构建并装到模拟器启动。参数会传给应用，例如 -seedDemo
  device [名字片段]    构建并装到真机启动，例如 device iPad
  device-release [名字片段] [参数]
                      同上，但用 Release 配置：连生产容器的开发环境
  sim-open            打开模拟器窗口（sim 默认只无界面启动）
  test                跑核心单元测试与界面测试
  build               只构建，不运行
  list                列出可用模拟器与真机

示例：
  scripts/run.sh mac
  scripts/run.sh mac-release
  scripts/run.sh sim "iPad Pro 13-inch (M5)" -seedDemo -openFirstBoard
  scripts/run.sh device
  scripts/run.sh device-release iPhone -resetStore
USAGE
}

wait_booted() {
  local udid=$1
  for _ in $(seq 1 90); do
    xcrun simctl list devices booted 2>/dev/null | grep -q "$udid" && return 0
    sleep 1
  done
  return 1
}

# 取已连接真机的 UDID。devicectl 的 identifier 与 xcodebuild 需要的 UDID 不是同一个值，
# 所以这里从 -showdestinations 里解析真正能用来构建的那一台。
# 列出已连接的真机：每行 `id<TAB>name`
list_devices() {
  xcodebuild -project "$PROJECT" -scheme LimeBoard -showdestinations 2>/dev/null |
    grep -E 'platform:iOS,' |
    grep -v -e Simulator -e placeholder |
    sed -E 's/.*id:([^,]+), name:(.*) \}/\1\t\2/'
}

# 选中真机：可传名字片段，例如 "iPad"
pick_device() {
  local filter="${1:-}"
  list_devices | awk -F'\t' -v f="$filter" 'index($2, f) > 0 { print $1; exit }'
}

cmd_mac() {
  local config="$1"; shift
  xcodebuild -project "$PROJECT" -scheme LimeBoardMac -configuration "$config" \
    -destination "platform=macOS" -derivedDataPath "$DERIVED" -allowProvisioningUpdates -quiet build
  osascript -e 'tell application "LimeBoard" to quit' >/dev/null 2>&1 || true
  sleep 0.3
  # 没有参数时不要传 --args：open 会把空字符串当成一个参数传进应用。
  if [[ $# -gt 0 ]]; then
    open "$DERIVED/Build/Products/$config/LimeBoard.app" --args "$@"
  else
    open "$DERIVED/Build/Products/$config/LimeBoard.app"
  fi
  echo "已启动 macOS 版（${config}）"
}

cmd_sim() {
  # 第一个非选项参数是设备名，之后的所有参数原样传给应用
  # （像 -boardColumnsMode expanded 这种带值的参数，值不能被当成设备名）。
  local device="" args=() seen_flag=0
  for arg in "$@"; do
    if [[ "$arg" == -* ]]; then
      seen_flag=1
      args+=("$arg")
    elif [[ $seen_flag -eq 0 ]]; then
      device="$arg"
    else
      args+=("$arg")
    fi
  done

  local candidates
  if [[ -n "$device" ]]; then candidates=$(python3 scripts/pick_sim.py --name "$device")
  else candidates=$(python3 scripts/pick_sim.py); fi

  # 逐个尝试：同名设备里有些指向没装好的运行时，启动会直接失败。
  local udid=""
  while read -r candidate; do
    [[ -z "$candidate" ]] && continue
    xcrun simctl boot "$candidate" >/dev/null 2>&1 || true
    if wait_booted "$candidate"; then udid=$candidate; break; fi
  done <<< "$candidates"

  if [[ -z "$udid" ]]; then echo "没有可启动的模拟器"; exit 1; fi

  xcodebuild -project "$PROJECT" -scheme LimeBoard -configuration Debug \
    -destination "id=$udid" -derivedDataPath "$DERIVED" -quiet build

  local app="$DERIVED/Build/Products/Debug-iphonesimulator/LimeBoard.app"
  local bundle; bundle=$(bundle_ios)
  xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1 || true
  xcrun simctl install "$udid" "$app"
  xcrun simctl launch "$udid" "$bundle" ${args+"${args[@]}"} >/dev/null
  echo "已启动到模拟器 $udid"
  echo "看画面：scripts/run.sh sim-open"
  echo "截图：xcrun simctl io $udid screenshot --display=1 /tmp/shot.png"
}

cmd_device() {
  local config="$1"; shift
  # 第一个非选项参数是设备名片段，之后的参数原样传给应用（例如 -resetStore）。
  local filter="" args=() seen_flag=0
  for arg in "$@"; do
    if [[ "$arg" == -* ]]; then
      seen_flag=1
      args+=("$arg")
    elif [[ $seen_flag -eq 0 ]]; then
      filter="$arg"
    else
      args+=("$arg")
    fi
  done

  local udid; udid=$(pick_device "$filter")
  if [[ -z "$udid" ]]; then
    echo "没有匹配的真机。当前连接："
    list_devices | awk -F'\t' '{ print "  " $2 }'
    exit 1
  fi
  echo "目标设备：$(list_devices | awk -F'\t' -v id="$udid" '$1 == id { print $2 }')"

  xcodebuild -project "$PROJECT" -scheme LimeBoard -configuration "$config" \
    -destination "id=$udid" -derivedDataPath "$DERIVED" -allowProvisioningUpdates -quiet build
  xcrun devicectl device install app --device "$udid" \
    "$DERIVED/Build/Products/$config-iphoneos/LimeBoard.app"
  # 启动参数要跟在 `--` 后面：devicectl 会把自己的选项先吃掉，
  # 没有 `--` 时 `-resetStore` 会被当成 devicectl 的选项。
  # --terminate-existing 保证应用是重新起的，否则已在运行的实例收不到参数。
  xcrun devicectl device process launch --device "$udid" --terminate-existing \
    "$(bundle_ios "$config")" -- ${args+"${args[@]}"}
  echo "已装到真机 ${udid}（${config}）"
}

cmd_test() {
  local udid; udid=$(python3 scripts/pick_sim.py | head -1)
  [[ -n "$udid" ]] && xcrun simctl boot "$udid" >/dev/null 2>&1 || true
  [[ -n "$udid" ]] && wait_booted "$udid" || true
  swift test --package-path Packages/LimeBoardCore
  xcodebuild -project "$PROJECT" -scheme LimeBoard -destination "id=$udid" \
    -derivedDataPath "$DERIVED" -quiet test
}

cmd_build() {
  xcodebuild -project "$PROJECT" -scheme LimeBoardMac -configuration Debug \
    -destination "platform=macOS" -derivedDataPath "$DERIVED" -allowProvisioningUpdates -quiet build
  local udid; udid=$(python3 scripts/pick_sim.py | head -1)
  xcodebuild -project "$PROJECT" -scheme LimeBoard -destination "id=$udid" \
    -derivedDataPath "$DERIVED" -quiet build
  echo "两端构建完成"
}

cmd_list() {
  echo "== 模拟器（按可用性排序）=="
  while read -r udid; do
    [[ -z "$udid" ]] && continue
    xcrun simctl list devices | grep "$udid" | sed 's/^ *//'
  done < <(python3 scripts/pick_sim.py | head -6)
  echo "== 真机 =="
  local lines; lines=$(list_devices)
  if [[ -n "$lines" ]]; then echo "$lines" | awk -F'\t' '{ print "  " $2 "  " $1 }'; else echo "  无"; fi
}

case "${1:-}" in
  mac) shift; cmd_mac Debug "$@" ;;
  mac-release) shift; cmd_mac Release "$@" ;;
  sim) shift; cmd_sim "$@" ;;
  device) shift; cmd_device Debug "$@" ;;
  device-release) shift; cmd_device Release "$@" ;;
  sim-open) open -a Simulator ;;
  test) cmd_test ;;
  build) cmd_build ;;
  list) cmd_list ;;
  *) usage; exit 1 ;;
esac
