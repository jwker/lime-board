#!/usr/bin/env bash
# 只读检查：SYNC配置是否按构建档位分成两套环境，以及已构建的产物带了哪些 iCloud 能力。
# 用法：scripts/check-sync.sh
# 不改任何文件，也不触发构建。没有构建产物时大部分项会显示「尚未配置」，这是预期。
set -uo pipefail

cd "$(dirname "$0")/.."

PROJECT=LimeBoard.xcodeproj
DERIVED=build/DerivedData
CONTAINER_KEY=com.apple.developer.icloud-container-identifiers
ENV_KEY=com.apple.developer.icloud-container-environment

section() { printf '\n== %s\n' "$1"; }

print_array() {
  # 用 PlistBuddy 打数组；键不存在时给一句可读的说明。
  local plist=$1
  local prefix="${2:-}"
  local out
  if out=$(/usr/libexec/PlistBuddy -c "Print :${prefix}${CONTAINER_KEY}" "$plist" 2>/dev/null); then
    printf '%s\n' "$out" | sed -e 's/^ *//' -e 's/^/   /'
  else
    echo "   （没有 ${CONTAINER_KEY}）"
  fi
}

print_environment() {
  # 环境键是字符串，数组写法也能读出来（PlistBuddy 对两种都认）。
  local plist=$1
  local out
  if out=$(/usr/libexec/PlistBuddy -c "Print :$ENV_KEY" "$plist" 2>/dev/null); then
    echo "   $ENV_KEY = $(echo "$out" | tr -d '\n' | tr -s ' ')"
  else
    echo "   （没有 ${ENV_KEY}）"
  fi
}

section "1. entitlements 文件：容器与环境"
found=0
for f in Apps/iOS/*.entitlements Apps/macOS/*.entitlements; do
  [ -e "$f" ] || continue
  found=1
  echo "   $f"
  print_array "$f"
  print_environment "$f"
done
[ "$found" -eq 1 ] || echo "   尚未配置：Apps/ 下没有 entitlements 文件"

section "2. 每个构建配置用的 entitlements 与团队"
for target in LimeBoard LimeBoardMac; do
  for config in Debug Release; do
    line=$(xcodebuild -project "$PROJECT" -target "$target" -configuration "$config" \
      -showBuildSettings 2>/dev/null \
      | grep -E "^ *(CODE_SIGN_ENTITLEMENTS|DEVELOPMENT_TEAM) " \
      | sed 's/^ *//' | paste -sd' ' -)
    printf '   %-14s %-8s %s\n' "$target" "$config" "${line:-（未设置）}"
  done
done

section "3. 已构建产物的 entitlements 与内嵌描述文件"
shopt -s nullglob
apps=(
  "$DERIVED/Build/Products/Debug-iphoneos/LimeBoard.app"
  "$DERIVED/Build/Products/Debug-iphonesimulator/LimeBoard.app"
  "$DERIVED/Build/Products/Debug/LimeBoard.app"
)
any=0
for app in "${apps[@]}"; do
  [ -d "$app" ] || continue
  any=1
  echo "   $app"
  if codesign -d --entitlements - --xml "$app" 2>/dev/null | plutil -convert xml1 -o - - >/tmp/lb-ent.plist 2>/dev/null; then
    services=$(/usr/libexec/PlistBuddy -c "Print :com.apple.developer.icloud-services" /tmp/lb-ent.plist 2>/dev/null \
      | tr -d '\n' | tr -s ' ')
    [ -n "$services" ] && echo "     icloud-services: $services"
    print_array /tmp/lb-ent.plist
    print_environment /tmp/lb-ent.plist
  else
    echo "     （读不到 entitlements）"
  fi
  # 模拟器构建把 entitlements 注入二进制，签名里是空的；真正生效的是这个中间产物。
  simulated=""
  case "$app" in
    *iphonesimulator*) simulated=$(find "$DERIVED/Build/Intermediates.noindex" -name "*-Simulated.xcent" -path "*iphonesimulator*" -print -quit 2>/dev/null) ;;
  esac
  if [ -n "$simulated" ] && [ -s "$simulated" ]; then
    echo "     模拟器构建的生效 entitlements："
    print_array "$simulated"
    print_environment "$simulated"
  fi
  profile="$app/embedded.mobileprovision"
  if [ -f "$profile" ]; then
    security cms -D -i "$profile" >/tmp/lb-profile.plist 2>/dev/null || true
    if [ -s /tmp/lb-profile.plist ]; then
      # 描述文件里的 entitlement 嵌在 Entitlements 下。
      echo "     描述文件里的容器："
      print_array /tmp/lb-profile.plist "Entitlements:"
      env=$(/usr/libexec/PlistBuddy -c "Print :Entitlements:$ENV_KEY" /tmp/lb-profile.plist 2>/dev/null)
      [ -n "$env" ] && echo "     描述文件里的环境键：$(echo "$env" | tr '\n' ' ')"
    fi
  fi
done
[ "$any" -eq 1 ] || echo "   没有构建产物：先跑 scripts/run.sh build 或 scripts/run.sh device"

printf '\n判读：两份 entitlements 列的容器必须相同；开发档的环境键是 Development，\n'
printf '      生产档是 Production；产物的容器必须出现在描述文件的数组里，否则运行时\n'
printf '      是 missingEntitlement。\n'
rm -f /tmp/lb-ent.plist /tmp/lb-profile.plist
