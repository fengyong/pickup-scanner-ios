#!/bin/bash
# 一键构建 + 签名 + 安装到真机。
#
# 背景：xcodebuild 自动签名要求 Xcode 登录 Apple ID（命令行报 No Accounts）。
# 这里绕开它：构建时关掉签名，再用钥匙串里的 Apple Development 证书手工签名，
# 并内嵌 Xcode 自动签名生成的通配描述文件（YC9UFHH73D.*，含本机注册的真机）。
# 与手机上已有的 ord.enlightenme 等 App 的签名方式一致。
#
# 用法: bash scripts/install-device.sh [设备UDID]
#       缺省设备为 Ordi's iPhone15
set -euo pipefail

UDID="${1:-00008130-0002358002F3803A}"
IDENTITY="Apple Development: fengyong@ustc.edu (DFVF2R4K8Y)"
TEAM="YC9UFHH73D"
BUNDLE_ID="ord.pickup-scanner"
PROFILE="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles/e454e5ef-5327-49aa-9dbc-84d36f628787.mobileprovision"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if [[ ! -f "$PROFILE" ]]; then
  echo "缺少通配描述文件: $PROFILE" >&2
  exit 1
fi

echo "==> 1/4 构建（不签名；关掉 debug dylib 拆分）"
xcodebuild \
  -project "$ROOT/MiPickupScanner.xcodeproj" \
  -scheme MiPickupScanner \
  -configuration Debug \
  -destination "id=$UDID" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  ENABLE_DEBUG_DYLIB=NO \
  build | tail -1

APP="$ROOT/build/Debug-iphoneos/MiPickupScanner.app"
DERIVED="$HOME/Library/Developer/Xcode/DerivedData/MiPickupScanner-*/Build/Products/Debug-iphoneos/MiPickupScanner.app"
ACTUAL_APP=$(ls -d $DERIVED 2>/dev/null | head -1)

echo "==> 2/4 内嵌描述文件 + 写 Entitlements"
ENT=$(mktemp /tmp/ent.XXXXXX)
cat > "$ENT" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>application-identifier</key>
  <string>$TEAM.$BUNDLE_ID</string>
  <key>com.apple.developer.team-identifier</key>
  <string>$TEAM</string>
  <key>get-task-allow</key>
  <true/>
  <key>keychain-access-groups</key>
  <array>
    <string>$TEAM.*</string>
    <string>com.apple.token</string>
  </array>
</dict>
</plist>
EOF
cp "$PROFILE" "$ACTUAL_APP/embedded.mobileprovision"

echo "==> 3/4 codesign（先签内嵌代码，再签外层）"
# Debug 构建会把代码拆进 *.debug.dylib（更快的增量链接），dyld 要求它必须有签名，
# 只签外层 .app 会在启动时崩：Library not loaded: @rpath/MiPickupScanner.debug.dylib
NESTED=$(find "$ACTUAL_APP" -maxdepth 2 \( -name "*.dylib" -o -path "*/Frameworks/*" \) -type f 2>/dev/null || true)
for f in $NESTED; do
  if file "$f" | grep -q "Mach-O"; then
    codesign --force --sign "$IDENTITY" --timestamp=none "$f"
    echo "   signed: ${f#"$ACTUAL_APP"/}"
  fi
done
codesign --force --sign "$IDENTITY" --entitlements "$ENT" --timestamp=none "$ACTUAL_APP"
codesign -dv "$ACTUAL_APP" 2>&1 | grep -E "Authority|Identifier" | head -3

echo "==> 4/4 安装到设备 $UDID"
xcrun devicectl device install app --device "$UDID" "$ACTUAL_APP"
echo "完成。App: 找快递 ($BUNDLE_ID)"
