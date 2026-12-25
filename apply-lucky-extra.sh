#!/bin/sh
# apply-lucky-extra.sh  ——  给 PonWRT-TYFZA1 加我自己的软件（全部跟随上游最新）
#
# 执行顺序：① 检查仓库 → ② 先加 feed 源地址 → ③ 再加包选择
#          → ④ 加 feeds 安装逻辑 → ⑤ 汇总
#
# 只在三个文件里加东西，不改上游任何已有行。tyfza1-extra 段落是"整段重写"，
# 所以想增删源/包，只改下面第 1 节的变量，再跑一遍就生效（重复跑不会叠加）。
#
# 用法：  sh apply-lucky-extra.sh /path/to/PonWRT-TYFZA1
#         SKIP_NET_CHECK=1 sh apply-lucky-extra.sh .      # 不联网校验源地址
set -eu

ROOT=${1:-$(pwd)}

# ============ 1. 要加的东西，全写在这里 ============

# feed 源：  名字|仓库地址        （跟默认分支最新，不锁 commit）
FEEDS='lucky|https://github.com/gdy666/luci-app-lucky.git
vantage|https://github.com/anothaDev/luci-theme-vantage.git'

# 从上面这些 feed 里要装进固件的包（会 feeds install）
FEED_PKGS='lucky luci-app-lucky luci-theme-vantage luci-app-vantage'

# 官方 feed 里没有、要从别的仓库取源码的 LuCI 应用：  名字|仓库|在仓库里的目录
EXT_APPS='luci-app-zerotier|https://github.com/immortalwrt/luci.git|applications/luci-app-zerotier'

# 全部要编进固件的包（写进 tyfza1-compat.config，=y）
PKGS='luci-app-lucky luci-theme-vantage luci-app-vantage openvpn-openssl zerotier mosquitto-client-ssl'

# 只编译成 apk、不装进固件的包（写 =m）：lucky 核心太大，单独上传
MOD_PKGS='lucky'

# 本地包/翻译包：不在 feeds 里，靠 sed 写进 .config，编不过不报错
SOFT_PKGS='luci-app-zerotier luci-i18n-zerotier-zh-cn luci-i18n-vantage-theme-zh-cn luci-i18n-vantage-zh-cn'

# ============ 2. 内部变量 ============

FEED_NAMES=$(echo "$FEEDS" | cut -d'|' -f1 | tr '\n' ' ' | sed 's/ *$//')

say() {
printf '\n== %s %s\n' "$1" "$2"
}

# 去掉文件里 tyfza1-extra BEGIN … END 整段，并去掉尾部多余空行
strip_section() {
awk '
{ line[NR] = $0 }
END {
for (i = 1; i <= NR; i++) {
if (line[i] ~ /tyfza1-extra BEGIN/) skip = 1
if (!skip) out[++n] = line[i]
if (line[i] ~ /tyfza1-extra END/) skip = 0
}
while (n > 0 && out[n] ~ /^[[:space:]]*$/) n--
for (i = 1; i <= n; i++) print out[i]
}' "$1"
}

# ============ 3. ① 检查 ============

cd "$ROOT"
for f in configs/feeds.conf port/configs/tyfza1-compat.config scripts/prepare_luci_feeds.sh; do
[ -f "$f" ] || {
echo "不是 PonWRT-TYFZA1 仓库根目录：$ROOT（缺少 $f）" >&2
exit 1
}
done
say '1/5' "仓库检查通过：$ROOT"
[ -d port/overlay/target/linux/rtl9617c/base-files ] \
|| echo '  提示：没有 port/overlay/target/linux/rtl9617c/base-files/，Lucky 页面会报错、openvpn-8894 不会进固件' >&2
BEFORE=$(cksum configs/feeds.conf port/configs/tyfza1-compat.config scripts/prepare_luci_feeds.sh)
echo "  要加的源：$(echo $FEED_NAMES)"
echo "  装进固件（=y）：$PKGS"
echo "  只编不装（=m）：$MOD_PKGS   ← lucky 核心太大，后期单独上传"

# ============ 4. ② 先加源地址 ============

say '2/5' '添加 feed 源地址 → configs/feeds.conf'
echo "$FEEDS" | while IFS='|' read -r name url; do
[ -n "$name" ] || continue
if grep -q "^src-git $name " configs/feeds.conf; then
sed -i "s#^src-git $name .*#src-git $name $url#" configs/feeds.conf
echo "  [更新] $name → $url"
else
printf 'src-git %s %s\n' "$name" "$url" >> configs/feeds.conf
echo "  [新增] $name → $url"
fi
done

# 顺手把遗留的 ^<commit> 固定版本去掉（只动我们自己加的 feed，官方 feed 的 pin 保持原样）
for name in $FEED_NAMES; do
if grep -Eq "^src-git $name [^ ]+\^[0-9a-fA-F]{6,}" configs/feeds.conf; then
sed -i -E "s#^(src-git $name [^ ]+)\^[0-9a-fA-F]{6,}.*#\1#" configs/feeds.conf
echo "  [清理] $name 的 ^commit 固定版本已去掉，改为跟随最新"
fi
done

# 源地址能不能拉到（只警告，不阻断）
if [ "${SKIP_NET_CHECK:-0}" != 1 ]; then
echo '  校验源地址（git ls-remote，每个最多 20 秒）：'
echo "$FEEDS" | while IFS='|' read -r name url; do
[ -n "$name" ] || continue
if timeout 20 git ls-remote "$url" HEAD >/dev/null 2>&1; then
echo "    $name 可访问 OK"
else
echo "    $name 拉不到（地址错/仓库改名/当前没网）——先确认这个源再编译" >&2
fi
done
fi

# ============ 5. ③ 再加包选择 ============

say '3/5' '添加包选择 → port/configs/tyfza1-compat.config'
TMP=$(mktemp)
strip_section port/configs/tyfza1-compat.config > "$TMP"
{
printf '\n'
printf '# --- tyfza1-extra BEGIN ---\n'
printf '# 由 apply-lucky-extra.sh 生成；改包列表请改脚本里的 PKGS / MOD_PKGS 后重跑本脚本。\n'
printf '# 上面的 feed 都不锁 commit，跟随各自默认分支最新。\n'
printf '# 编译加速：开 ccache，配合 Actions 缓存，第二次编译省一大半时间。\n'
printf '# 只是给编译器套一层缓存，不改代码也不改产物体积。\n'
printf 'CONFIG_CCACHE=y\n'
for p in $PKGS; do
printf 'CONFIG_PACKAGE_%s=y\n' "$p"
done
printf '# 注意：lucky 核心的 =m 绝对不能写在这个文件里！\n'
printf '# 上游 scripts/embed_kmods.sh 会把这个文件里所有 =m 的包用 apk fetch 预置进\n'
printf '# /usr/share/tyfza1/kmods/，等于又把 13.7MB 核心塞回固件，体积白改。\n'
printf '# lucky=m 只写进 .config（见 prepare_luci_feeds.sh 那一段）。\n'
printf '# --- tyfza1-extra END ---\n'
} >> "$TMP"
mv "$TMP" port/configs/tyfza1-compat.config
echo "  已写入 $(echo $PKGS | wc -w) 行 =y；lucky 的 =m 交给 prepare 脚本写 .config（写这里会被预置进固件）"

# ============ 6. ④ 加 feeds 安装逻辑 ============

say '4/5' '添加 feeds 安装逻辑 → scripts/prepare_luci_feeds.sh'
TMP=$(mktemp)
strip_section scripts/prepare_luci_feeds.sh > "$TMP"
{
printf '\n'
printf '# --- tyfza1-extra BEGIN: lucky / vantage / luci-app-zerotier ---\n'
printf '# 由 apply-lucky-extra.sh 生成，每次运行整段重写，别手改这里。\n'
printf '# 单测 fixture 只拷了 scripts/ 和 configs/，有 port/configs 才算真仓库。\n'
printf 'if [ -f "$P/port/configs/tyfza1-compat.config" ]; then\n'
printf '# ① 先更新第三方 feed（源地址已在 configs/feeds.conf 里）\n'
printf './scripts/feeds update %s\n' "$FEED_NAMES"
printf '# lucky 界面进固件、核心后期单独装：去掉 luci-app-lucky 的 LUCI_DEPENDS 里的 +lucky，\n'
printf '# 否则 defconfig 会顺着依赖把核心也塞进固件，固件体积就大了。\n'
cat <<'LUCKY_DEPS'
LUCKY_APP_MK="$TREE/feeds/lucky/luci-app-lucky/Makefile"
if [ -f "$LUCKY_APP_MK" ]; then
sed -i -E '/LUCI_DEPENDS/ s/\+lucky[[:space:]]*//' "$LUCKY_APP_MK"
if grep -q '^LUCI_DEPENDS:=.*+lucky' "$LUCKY_APP_MK"; then
echo "warning: luci-app-lucky 的 +lucky 依赖没去掉，lucky 核心会被拉进固件" >&2
fi
else
echo "warning: 找不到 $LUCKY_APP_MK，lucky 核心可能仍会被拉进固件" >&2
fi
# 菜单默认 depends.uci: lucky —— 固件里没有 /etc/config/lucky（核心是后期装的）时，
# LuCI 会把 Lucky 菜单项藏起来，表现就是"包装了、界面没入口"。
LUCKY_MENU="$TREE/feeds/lucky/luci-app-lucky/root/usr/share/luci/menu.d/luci-app-lucky.json"
if [ -f "$LUCKY_MENU" ]; then
if command -v python3 >/dev/null 2>&1; then
python3 - "$LUCKY_MENU" <<'LUCKY_MENU_FIX'
import io, json, sys
p = sys.argv[1]
with io.open(p, encoding='utf-8') as fh:
    d = json.load(fh)
for v in d.values():
    if isinstance(v, dict) and isinstance(v.get('depends'), dict):
        v['depends'].pop('uci', None)
        if not v['depends']:
            v.pop('depends')
with io.open(p, 'w', encoding='utf-8') as fh:
    fh.write(json.dumps(d, indent='\t', ensure_ascii=False) + '\n')
LUCKY_MENU_FIX
else
sed -i -e '/"uci": { "lucky": true }/d' \
-e 's/\("acl": \[ "luci-app-lucky" \]\),/\1/' "$LUCKY_MENU"
fi
if grep -q '"uci"' "$LUCKY_MENU"; then
echo "warning: 菜单的 uci 门控没去掉，LuCI 里可能看不到 Lucky（核心没装时）" >&2
fi
else
echo "warning: 找不到 $LUCKY_MENU，菜单可能因缺 /etc/config/lucky 而隐藏" >&2
fi
LUCKY_DEPS
printf '# ② 官方 LuCI feed 里没有的应用：取别的仓库最新源码放到 package/\n'
echo "$EXT_APPS" | while IFS='|' read -r app repo path; do
[ -n "$app" ] || continue
printf 'APP="%s"\n' "$app"
printf 'SRC="$TREE/.$APP-src"\n'
printf 'if [ ! -d "$TREE/package/$APP" ]; then\n'
printf 'rm -rf "$SRC"\n'
printf 'git clone --depth=1 %s "$SRC"\n' "$repo"
printf 'cp -a "$SRC/%s" "$TREE/package/$APP"\n' "$path"
printf 'rm -rf "$SRC"\n'
printf 'fi\n'
printf 'test -f "$TREE/package/$APP/Makefile" || { echo "missing package/$APP/Makefile" >&2; exit 1; }\n'
printf 'sed -i "s#^include \\.\\./\\.\\./luci\\.mk#include $(TOPDIR)/feeds/luci/luci.mk#" "$TREE/package/$APP/Makefile"\n'
printf 'grep -q "feeds/luci/luci.mk" "$TREE/package/$APP/Makefile" || echo "warning: $APP 的 Makefile 没有 include feeds/luci/luci.mk" >&2\n'
done
printf '# ③ 再装包（.config 里那套 install 列表在这些 feed 出现前就算过了）\n'
printf './scripts/feeds install %s\n' "$FEED_PKGS"
printf '# ④ 本地包/翻译包直接写进 .config（去重，避免 is not set 冲突）\n'
printf 'for pkg in %s; do\n' "$SOFT_PKGS"
printf 'sed -i "/^CONFIG_PACKAGE_$pkg=/d" .config\n'
printf 'sed -i "/^# CONFIG_PACKAGE_$pkg is not set$/d" .config\n'
printf 'echo "CONFIG_PACKAGE_$pkg=y" >> .config\n'
printf 'done\n'
printf '# ⑥ lucky 核心只编不装：=m 只写 .config，绝不写 compat.config\n'
printf '# （embed_kmods.sh 会把 compat.config 里所有 =m 的 apk 预置进固件，体积就白省了）\n'
printf 'for pkg in %s; do\n' "$MOD_PKGS"
printf 'sed -i "/^CONFIG_PACKAGE_$pkg=/d" .config\n'
printf 'sed -i "/^# CONFIG_PACKAGE_$pkg is not set$/d" .config\n'
printf 'echo "CONFIG_PACKAGE_$pkg=m" >> .config\n'
printf 'done\n'
printf 'fi\n'
printf '# ⑦ 预置核心包的脚本骨架（不含 13.7MB 二进制）：页面上传核心后才能直接跑起来\n'
printf '# 从 feed 里的 lucky 包 files/ 复制，跟随上游最新；只搬脚本，不搬二进制。\n'
printf '# 缺 /etc/init.d/lucky 时，页面 core-install 最后一步启动会报"找不到文件"。\n'
printf 'LUCKY_FILES="$TREE/feeds/lucky/lucky/files"\n'
printf 'BF="$TREE/target/linux/rtl9617c/base-files"\n'
printf 'if [ -d "$LUCKY_FILES" ]; then\n'
printf 'mkdir -p "$BF/etc/init.d" "$BF/usr/libexec" "$BF/usr/share/lucky" "$BF/etc/uci-defaults"\n'
printf 'cp -f "$LUCKY_FILES/lucky.init"     "$BF/etc/init.d/lucky"\n'
printf 'cp -f "$LUCKY_FILES/lucky-call"     "$BF/usr/libexec/lucky-call"\n'
printf 'cp -f "$LUCKY_FILES/lucky-watchdog" "$BF/usr/libexec/lucky-watchdog"\n'
printf 'chmod 0755 "$BF/etc/init.d/lucky" "$BF/usr/libexec/lucky-call" "$BF/usr/libexec/lucky-watchdog"\n'
printf 'printf "arm64\\\\n" > "$BF/usr/share/lucky/arch"\n'
printf 'cat > "$BF/etc/uci-defaults/98-lucky-init" <<"LUCKY_INIT_EOF"\n'
printf '#!/bin/sh\n'
printf '# 预置的 init 脚本没走 apk 安装，不会自动生成 rc.d 软链，首次开机补上\n'
printf 'chmod 0755 /etc/init.d/lucky /usr/libexec/lucky-call /usr/libexec/lucky-watchdog 2>/dev/null\n'
printf '[ -x /etc/init.d/lucky ] && /etc/init.d/lucky enable\n'
printf 'exit 0\n'
printf 'LUCKY_INIT_EOF\n'
printf 'chmod 0755 "$BF/etc/uci-defaults/98-lucky-init"\n'
printf 'echo "  预置核心脚本骨架：$(ls "$BF/etc/init.d/lucky" "$BF/usr/libexec/lucky-call" "$BF/usr/libexec/lucky-watchdog" "$BF/usr/share/lucky/arch" 2>/dev/null | wc -l)/4"\n'
printf 'else\n'
printf 'echo "warning: 找不到 $LUCKY_FILES，页面上传核心后起动会失败" >&2\n'
printf 'fi\n'
printf '# --- tyfza1-extra END ---\n'
} >> "$TMP"
mv "$TMP" scripts/prepare_luci_feeds.sh
echo "  已追加 feeds update → 取外部 app → feeds install → 写入 .config"

# ============ 7. ⑤ 汇总 ============

say '5/5' '汇总'
AFTER=$(cksum configs/feeds.conf port/configs/tyfza1-compat.config scripts/prepare_luci_feeds.sh)
if [ "$BEFORE" = "$AFTER" ]; then
echo "  三个文件内容与运行前一致（补丁已经全部就位，无需改动）"
else
echo "  已更新：configs/feeds.conf、port/configs/tyfza1-compat.config、scripts/prepare_luci_feeds.sh"
fi
echo ''
echo "版本策略：以下全部跟随各自默认分支最新，不锁 commit"
echo "  lucky           https://github.com/gdy666/luci-app-lucky.git"
echo "  Vantage 主题/应用 https://github.com/anothaDev/luci-theme-vantage.git"
echo "  luci-app-zerotier https://github.com/immortalwrt/luci.git"
echo ''
echo "注意：不锁版本，同一份配置不同时间可能编出不同固件。"
echo "上游更新后：git pull，再执行本脚本即可。"
