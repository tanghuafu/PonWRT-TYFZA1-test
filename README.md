# PonWRT-TYFZA1 我的构建套件（2026-12-24）

压缩包里就是需要的全部东西，解压后按目录结构丢进仓库根目录即可：

```
仓库根/
├─ apply-lucky-extra.sh                      ← 补丁脚本（给上游加我的软件）
└─ .github/workflows/
   ├─ build-firmware-self.yml                ← 新：一条流自己编译 + 发 Release
   └─ lucky-build.yml                        ← 旧：打补丁后叫上游编译（现在也能用）
```

## 两条流怎么选

| | build-firmware-self.yml（推荐） | lucky-build.yml（现有） |
|---|---|---|
| 谁编译 | 自己编 | 叫上游 build-release.yml 编 |
| 中间步骤 | 无，不推分支不打标签 | 推 ci-build + 打 v* 标签 + dispatch |
| 依赖坑 | 无 | dispatch 权限 + 上游 RELEASE_NOTES 段落规则 |
| 产物 | Release（可勾 build_only 只留 Artifacts） | Release |
| 耗时 | 约 1.5 小时 | 约 1.5 小时 |

两个可以同时存在，互不影响。想省心就用新的那条。

## 部署（网页 30 秒）

1. Code → Add file → Upload files
2. 把 `.github/workflows/build-firmware-self.yml` 和 `apply-lucky-extra.sh` 拖进去
   （`apply-lucky-extra.sh` 如果仓库里已有、且没改过，可以跳过）
3. Commit changes

## 触发

Actions → **Build firmware (self-contained)** → Run workflow

- 不勾 `build_only`：编译完自动发 Release `v<版本>-lucky-r<运行号>`
- 勾上：只编译，产物在 Actions 的 Artifacts（`firmware-and-build-log`）

## 补丁脚本做了什么（apply-lucky-extra.sh）

只在三个文件**末尾追加**，不改上游任何已有行，幂等，重复跑显示“已存在，跳过”：

1. `configs/feeds.conf` → 追加 lucky、vantage 两个 feed（都带 commit pin）
2. `port/configs/tyfza1-compat.config` → 追加 7 行 `=y`：
   `lucky`、`luci-app-lucky`、`luci-theme-vantage`、`luci-app-vantage`、
   `openvpn-openssl`、`zerotier`、`mosquitto-client-ssl`
3. `scripts/prepare_luci_feeds.sh` → 末尾追加一段：
   - `feeds update lucky vantage`
   - 从 ImmortalWrt 的 LuCI 树取 `luci-app-zerotier`（pin `f510ed8f`）放到 `package/`，
     并把 Makefile 里的 `include ../../luci.mk` 改成 `include $(TOPDIR)/feeds/luci/luci.mk`
   - `feeds install` 四个包
   - 把 4 个“软”包（含中文语言包）去重后写进 `.config`

## 想加/换自己的包

只改 `apply-lucky-extra.sh` 里 `tyfza1-compat.config` 那几行 `=y`（以及需要的话在
`prepare_luci_feeds.sh` 追加段里加 feeds/install），工作流一行都不用动。

## 版本策略：全部跟随最新（不锁版本）

| 组件 | 来源 | 版本 |
|---|---|---|
| lucky | `github.com/gdy666/luci-app-lucky` | 默认分支 HEAD |
| Vantage 主题/应用 | `github.com/anothaDev/luci-theme-vantage` | 默认分支 HEAD |
| luci-app-zerotier | `github.com/immortalwrt/luci` → `applications/` | 默认分支 HEAD（`git clone --depth=1`） |

代价（要清楚）：同一份配置不同天编出来的固件可能不一样；对方改名/改依赖/发坏版本时会突然编不过。
真想临时锁回某个版本，只改 `apply-lucky-extra.sh` 里两行就好：

```sh
src-git lucky https://github.com/gdy666/luci-app-lucky.git^<commit>
src-git vantage https://github.com/anothaDev/luci-theme-vantage.git^<commit>
```

zerotier 那边想锁版本，把 `git clone --depth=1 ...` 换成
`git init` + `fetch --depth=1 origin <sha>` + `checkout --detach FETCH_HEAD`。

注意：脚本第二次跑会把 feeds 里带的 `^<commit>` 重新改成“跟随最新”，所以锁版本要锁在脚本里，别手改生成结果。

## 已知前提

- 仓库 secret `TYFZA1_FIT_SIGNING_KEY` 已配好（签名用）
- 新流依赖上游三个入口脚本不变：`port/scripts/prepare.sh`、`port/scripts/build.sh`、
  `scripts/package_release.sh`

## 硬件参考

512MB 内存 / 4×Cortex-A55@1.2GHz / UBI ≈251MB，lucky + Vantage + zerotier 这套加进去实测能编能跑。
