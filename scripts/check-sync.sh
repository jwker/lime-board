#!/usr/bin/env bash
# 只读检查：SYNC配置是否按构建档位切成两份，以及已构建的产物带了哪些 iCloud 能力。
# 用法：scripts/check-sync.sh
# 不改任何文件，也不触发构建。P0 之前大部分项会显示「尚未配置」，这是预期。
set -uo pipefail

cd "$(dirname "$0")/.."

PROJECT=LimeBoard.xcodeproj
DERIVED=build/DerivedData
CONTAINER_KEY=com.apple.developer.icloud-container-identifiers

section() { printf '\n== %s\n' "$1"; }

print_array() {
  # 用 PlistBuddy 打数组；键不存在时给一句可读的说明。
  local plist=$1
  local out
  if out=$(/usr/libexec/PlistBuddy -c "Print :$CONTAINER_KEY" "$plist" 2>/dev/null); then
    printf '%s\n' "$out" | sed -e 's/^ *//' -e 's/^/   /'
  else
    echo "   （没有 ${CONTAINER_KEY}）"
  fi
}

section "1. entitlements 文件与容器"
found=0
for f in Apps/iOS/*.entitlements Apps/macOS/*.entitlements; do
  [ -e "$f" ] || continue
  found=1
  echo "   $f"
  print_array "$f"
done
[ "$found" -eq 1 ] || echo "   尚未配置：Apps/ 下没有 entitlements 文件（03 号XX的产物）"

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
  else
    echo "     （读不到 entitlements）"
  fi
  # 模拟器构建把 entitlements 注入二进制，签名里是空的；真正生效的是这个中间产物。
  simulated=""
  case "$app" in
    *iphonesimulator*) simulated=$(find "$DERIVED/Build/Intermediates.noindex" -name "*-Simulated.xcent" -path "*Debug-iphonesimulator*" -print -quit 2>/dev/null) ;;
  esac
  if [ -n "$simulated" ] && [ -s "$simulated" ]; then
    echo "     模拟器构建的生效 entitlements："
    print_array "$simulated"
  fi
  profile="$app/embedded.mobileprovision"
  if [ -f "$profile" ]; then
    security cms -D -i "$profile" >/tmp/lb-profile.plist 2>/dev/null || true
    if [ -s /tmp/lb-profile.plist ]; then
      echo "     描述文件里的容器："
      print_array /tmp/lb-profile.plist
      env=$(/usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.developer.icloud-container-environment" /tmp/lb-profile.plist 2>/dev/null)
      [ -n "$env" ] && echo "     环境键：$(echo "$env" | tr '\n' ' ')"
    fi
  fi
done
[ "$any" -eq 1 ] || echo "   没有构建产物：先跑 scripts/run.sh build 或 scripts/run.sh device"

printf '\n判读：Debug 与 Release 的 entitlements 路径必须不同；各文件只列一个容器；\n'
printf '      产物的容器必须出现在描述文件的数组里，否则运行时是 missingEntitlement。\n'
rm -f /tmp/lb-ent.plist /tmp/lb-profile.plist
