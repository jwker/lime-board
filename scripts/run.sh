#!/usr/bin/env bash
# 不开 Xcode 也能构建、安装、启动。用法：scripts/run.sh
set -euo pipefail

cd "$(dirname "$0")/.."

PROJECT=LimeBoard.xcodeproj
DERIVED=build/DerivedData
# bundle id 从构建产物里读，避免和工程设置漂移后启动到旧版本
bundle_ios() {
  /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" \
    "$DERIVED/Build/Products/Debug-iphonesimulator/LimeBoard.app/Info.plist" 2>/dev/null \
    || echo "com.jiangweiku.limeboard"
}

usage() {
  cat <<'USAGE'
用法：scripts/run.sh <命令> [参数]

命令：
  mac                 构建并启动 macOS 版（增量 3~5 秒，调界面最快）
  sim [设备名] [参数]  构建并装到模拟器启动。参数会传给应用，例如 -seedDemo
  device              构建并装到已连接的真机启动
  sim-open            打开模拟器窗口（sim 默认只无界面启动）
  test                跑核心单元测试与界面测试
  build               只构建，不运行
  list                列出可用模拟器与真机

示例：
  scripts/run.sh mac
  scripts/run.sh sim "iPad Pro 13-inch (M5)" -seedDemo -openFirstBoard
  scripts/run.sh device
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
pick_device() {
  xcodebuild -project "$PROJECT" -scheme LimeBoard -showdestinations 2>/dev/null |
    grep -E 'platform:iOS,' |
    grep -v -e Simulator -e placeholder |
    head -1 |
    sed -E 's/.*id:([^,]+),.*/\1/'
}

cmd_mac() {
  xcodebuild -project "$PROJECT" -scheme LimeBoardMac -configuration Debug \
    -destination "platform=macOS" -derivedDataPath "$DERIVED" -quiet build
  osascript -e 'tell application "LimeBoard" to quit' >/dev/null 2>&1 || true
  sleep 0.3
  open "$DERIVED/Build/Products/Debug/LimeBoard.app" --args "$@"
  echo "已启动 macOS 版"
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
  local udid; udid=$(pick_device)
  if [[ -z "$udid" ]]; then
    echo "没有已连接的真机。插上 USB、解锁并信任这台电脑后重试。"
    exit 1
  fi
  xcodebuild -project "$PROJECT" -scheme LimeBoard -configuration Debug \
    -destination "id=$udid" -derivedDataPath "$DERIVED" -allowProvisioningUpdates -quiet build
  xcrun devicectl device install app --device "$udid" \
    "$DERIVED/Build/Products/Debug-iphoneos/LimeBoard.app"
  xcrun devicectl device process launch --device "$udid" "$(bundle_ios)"
  echo "已装到真机 $udid"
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
    -destination "platform=macOS" -derivedDataPath "$DERIVED" -quiet build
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
  local udid; udid=$(pick_device)
  [[ -n "$udid" ]] && echo "${udid}（已连接）" || echo "无"
}

case "${1:-}" in
  mac) shift; cmd_mac "$@" ;;
  sim) shift; cmd_sim "$@" ;;
  device) cmd_device ;;
  sim-open) open -a Simulator ;;
  test) cmd_test ;;
  build) cmd_build ;;
  list) cmd_list ;;
  *) usage; exit 1 ;;
esac
