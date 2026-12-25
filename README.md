# PonWRT-TYFZA1 我的构建套件（2026-12-25）

解压后按目录结构丢进仓库根目录：

```
仓库根/
├─ apply-lucky-extra.sh                      ← 补丁脚本（给上游加源 + 加包）
└─ .github/workflows/
   └─ build-firmware-self.yml                ← 一条流：验证 → 编译 → 发 Release
```

## 这一版的关键点：lucky 界面进固件，核心单独装

| 包 | 配置 | 结果 | 体积 |
|---|---|---|---|
| `luci-app-lucky`（LuCI 界面） | `=y` | **装进固件**，刷完机 LuCI 里就有 lucky 菜单 | 源码仅约 200KB，几乎不占 |
| `lucky`（核心，Go 二进制） | `=m` | **只编译成 apk**，不进固件 | arm64 官方包 13.65MB，压进固件约 14MB |
| Vantage 主题/应用、openvpn、zerotier、mosquitto | `=y` | 正常进固件 | — |

> 参考实测：上游 `v0.9.5-beta` 的 `sysupgrade.bin` 是 **28.9MB**；lucky 核心全塞进去变成 **43.7MB**，
> 差的 14.8MB 基本就是 lucky 核心。核心改成 `=m` 后应该回到 **29–30MB**。

**为什么必须动一下 Makefile**：`luci-app-lucky` 的 `LUCI_DEPENDS` 里带 `+lucky`，只要界面是 `=y`，
`make defconfig` 就会顺着依赖把核心也改成 `=y` 塞进固件。所以补丁脚本会在 `prepare_luci_feeds.sh` 里加一步：
把 `feeds/lucky/luci-app-lucky/Makefile` 的 `LUCI_DEPENDS` 中的 `+lucky` 去掉（其余依赖全保留）。实测：

```
原始：LUCI_DEPENDS:=+lucky +rpcd-mod-file +lua +libubus-lua +luci-lib-nixio +luci-lib-jsonc +luci-lib-ip
剥离：LUCI_DEPENDS:=+rpcd-mod-file +lua +libubus-lua +luci-lib-nixio +luci-lib-jsonc +luci-lib-ip
```

**`=m` 的包 `make world` 不会编**，所以工作流里单独加了一步
`make package/feeds/lucky/lucky/compile`，产出的 `lucky-*.apk` 收集到 `artifacts/extras/` 并挂到 Release。

### 界面装了却没菜单？因为上游菜单自带 uci 门控

`luci-app-lucky` 的菜单注册文件 `root/usr/share/luci/menu.d/luci-app-lucky.json` 里写着：

```json
"depends": {
  "acl": [ "luci-app-lucky" ],
  "uci": { "lucky": true }
}
```

`uci: { "lucky": true }` 的意思是：**`/etc/config/lucky` 存在，才显示菜单**。这个配置文件由 lucky
核心包提供，核心不进固件就没有它，于是 LuCI 直接把 Lucky 菜单藏起来——表现就是
「包在、界面好好的，但左侧没有 Lucky」。

所以补丁脚本还会把这条 uci 门控去掉（只留 acl），菜单就恒显示：

```
原始：{"admin/services/lucky":{...,"depends":{"acl":["luci-app-lucky"],"uci":{"lucky":true}}}}
剥离：{"admin/services/lucky":{...,"depends":{"acl":["luci-app-lucky"]}}}
```

点进去时界面会自己检测核心状态（它的 acl 里本来就有 `lucky-backup core-status` / `core-install`
这些权限，说明上游就是按「界面与核心可分离」设计的），显示"未安装/未运行"，装完核心刷新即可。

注意：这个界面版本（3.0.0-31）会把视图文件重命名成 `config-3_0_0-31.js` 并同步改菜单里的
`"path"`，所以 `check` 会顺手验证这一步没被打乱。

刷完机装核心：

```
apk add --allow-untrusted /tmp/lucky-*.apk
```

装完刷新 LuCI 即可用；以后升级只换 apk，不用重编固件。

## 触发：先验证补丁，再决定编不编

Actions → **Build firmware (self-contained)** → Run workflow，`mode` 下拉框：

| mode | 做什么 | 耗时 |
|---|---|---|
| **check**（默认） | 只验证：静态检查 + 幂等检查 + 真拉 lucky/vantage feeds 试安装 + 验证 `+lucky` 能剥掉 + 打印核心包体积，不编译不发布 | 约 5 分钟 |
| **full** | 先跑同一套验证，**验证通过才**编译并发布 Release | 约 80 分钟 |

`build_only` 只在 `mode=full` 时生效：勾上只编译不发 Release，产物在 Actions 的 Artifacts。

## 怎么确认补丁真的生效了

仓库里 `apply-lucky-extra.sh` 必须是 **8723 字节**那一版（旧的 5047 字节版本里 lucky 还是 `=y`，跑出来就是 43.7MB）。
`check` 跑完在 Summary 里能看到「装进固件 / 只编不装」两行清单；静态检查里如果 `lucky` 不是 `=m` 会直接报错：

```
缺少 CONFIG_PACKAGE_lucky=m（核心必须只编不装，否则固件会大 14MB）
```

## 补丁脚本做了什么（apply-lucky-extra.sh）

开头集中 5 个变量，改配置只改这里：

| 变量 | 含义 |
|---|---|
| `FEEDS` | feed 源，格式 `名字|地址`（默认分支最新，不锁 commit） |
| `FEED_PKGS` | 从这些 feed 里要 `feeds install` 的包 |
| `EXT_APPS` | 官方 feed 里没有、要从别的仓库取源码的 LuCI 应用，`名字|仓库|目录` |
| `PKGS` | 要 `=y` 装进固件的包 |
| `MOD_PKGS` | 要 `=m` 只编译、不进固件的包（当前只有 `lucky`） |

执行顺序固定为 **先源后包**：

1. **①检查仓库**（三个文件是否齐全）
2. **②先加源地址** `configs/feeds.conf`：缺就追加，有就更新成最新；清掉自己 feed 上的 `^<commit>`
   （**官方 packages/luci 两行的 pin 不动**）；`git ls-remote` 校验每个源能否拉到
3. **③再加包选择** `port/configs/tyfza1-compat.config`：`PKGS` 写 `=y`，`MOD_PKGS` 写 `=m`
4. **④加 feeds 逻辑** `scripts/prepare_luci_feeds.sh` 末尾追加一段：
   `feeds update 源` → 剥掉 `luci-app-lucky` 的 `+lucky` 依赖 → 取外部 app 源码到 `package/`
   → `feeds install 包` → 本地包/翻译包写进 `.config`
5. **⑤汇总**：三个文件有无变化、各组件跟随哪个仓库

第 ③④ 步段落带 `# --- tyfza1-extra BEGIN/END ---` 标记，**每次运行整段重写**，改完变量再跑一遍就生效、
不会越叠越长（实测第二遍跑完三个文件字节完全一致）。

## 版本策略：全部跟随最新（不锁版本）

| 组件 | 来源 | 版本 |
|---|---|---|
| lucky（核心 + 界面） | `github.com/gdy666/luci-app-lucky` | 默认分支 HEAD |
| Vantage 主题/应用 | `github.com/anothaDev/luci-theme-vantage` | 默认分支 HEAD |
| luci-app-zerotier | `github.com/immortalwrt/luci` → `applications/` | 默认分支 HEAD |

代价：同一份配置不同天编出来的固件可能不一样。要临时锁版本，改 `apply-lucky-extra.sh` 里 `FEEDS` 行加
`^<commit>`，zerotier 那段换回 `git init` + `fetch --depth=1 origin <sha>` + `checkout --detach FETCH_HEAD`。

## 已知前提

- 仓库 secret `TYFZA1_FIT_SIGNING_KEY` 已配好（签名用）
- 依赖上游三个入口脚本不变：`port/scripts/prepare.sh`、`port/scripts/build.sh`、`scripts/package_release.sh`
- 固件用 apk 包管理，核心包后缀 `.apk`

## 403 Resource not accessible by integration

`Settings → Actions → General → Workflow permissions → 选 "Read and write permissions" → 点该区块的 Save`

别用 `gh api repos/... .permissions.push` 判断权限——对 Actions 自带 token 永远返回 `push=false`，
会误报。本工作流是真写一次临时标签再删掉，且**警告不阻断**。

备用：建 PAT（classic，勾 `repo`）存成 secret `RELEASE_TOKEN`，把发布步骤的
`GH_TOKEN: ${{ github.token }}` 换成 `${{ secrets.RELEASE_TOKEN }}`。

## 编译成功但发布失败时，别急着重跑

`上传 Actions 产物` 是 `if: always()`，固件和 lucky 核心包都已存下来：
运行页面底部 Artifacts → `firmware-and-build-log` → `artifacts/release/` 是 6 个固件文件，
`artifacts/extras/` 是 `lucky-*.apk`，可手动拖进 Releases。

## 硬件参考

512MB 内存 / 4×Cortex-A55@1.2GHz / UBI ≈251MB。
