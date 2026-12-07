# [MT7981/mtwifi] 刷机后无线页不显示信道/beacon，Chrome 停在“加载视图中…”

> 状态：已定位、已修复
> 设备：RAX3000M 128M / 256M / RAX3000Me 256M / WR30U（MT7981 + mtwifi）
> 版本：ImmortalWrt 25.12-SNAPSHOT r1-573c5cd287，内核 6.12.118
> 关联：`2026-12-07-rax3000m-bssid-clone-storm.md`、`docs/firmware-update-workflow.md`

## 现象

刷机后打开 `luci/admin/network/wireless`：

- “工作频率”位置只显示监管提示“根据所在地区的监管规定，某些信道可能被限制为仅限室内使用…”，没有信道下拉框；
- `beacon_int` 等高级字段不可见；
- Chrome 里页面有时停在“加载视图中…”，接口配置的加密等字段空白；
- 同一页面在 Safari 打开正常，能看到信道/beacon/加密设置。

用户提供的“问题现象”截图（SSID/BSSID 已打码）：

```text
工作频率：仅监管提示，无信道选择
接口配置：常规设置/无线安全，加密等字段空白
```

## 环境

| 项 | 值 |
|---|---|
| 设备 | RAX3000M 128M / 256M / RAX3000Me 256M / WR30U |
| 无线 | MT7981 + mtwifi |
| 固件 | ImmortalWrt 25.12-SNAPSHOT r1-573c5cd287 |
| 内核 | 6.12.118 |
| LuCI | ucode 模板，`26.322.27569~476b525` |
| 相关包 | `luci-app-mtwifi-cfg 1-r1`、`mtwifi-cfg-ucode 3-r1` |

## 证据

### 页面文件

```text
标准页 /www/luci-static/resources/view/network/wireless.js   86,705 B
mtwifi 页 /usr/share/luci-app-mtwifi-cfg/wireless-mtk.js     94,908 B
```

`luci-app-mtwifi-cfg` 的 `/etc/uci-defaults/luci-app-mtwifi-cfg.default` 会把 `wireless-mtk.js` 移到 `/www/.../wireless.js`，并 patch `/www/luci-static/resources/network.js` 的 `ra*/rax*` 接口正则。

`.148` 上这个 uci-defaults 没有执行：服务器仍是 86,705 B 标准页，`/usr/share/luci-app-mtwifi-cfg/wireless-mtk.js` 仍在。手动执行后服务器变成 94,902 B 的 `mtwifi` 页。

### 浏览器缓存

Chrome 的 `performance` 里：

```text
wireless.js?v=26.322.27569~476b525-1796391324  encodedBodySize = 86705
fetch(wireless.js, {cache:'reload'})            len = 94902, mtwifi = true
```

即 Chrome 在同一个 `?v=` 下缓存了旧的标准页；服务器已经是 `mtwifi` 页。Safari 没有缓存，所以正常。

### `?v=` 的来源

`/usr/share/ucode/luci/template/header.ut` 第 10 行：

```html
<script src="{{ resource }}/luci.js?v=26.322.27569~476b525-{{ pkgs_update_time }}"></script>
```

`?v=` 是 LuCI 版本 + 构建时间，不是文件哈希；替换 `wireless.js` 不会改变 URL。

### 修复后

在 `header.ut` 和 Argon 的 `head.ut` 的 `luci.js?v=` 后追加 `-573c5cd`，重启 `uhttpd` 后：

```text
wireless.js?v=26.322.27569~476b525-1796391324-573c5cd  encodedBodySize = 94908
#view = <div id="cbi-wireless" ...><h3>无线概况</h3>... MT7981_1...
```

Chrome 加载 94,908 B 的 `mtwifi` 页，`#view` 渲染出 `cbi-wireless`，信道/beacon/加密字段可见。页面没有 Dark Reader/translated 标记，排除扩展/翻译为主因。

## 假设

- H1：`luci-app-mtwifi-cfg` 的 uci-defaults 没执行，服务器仍是标准页。**已确认**（`.148`）。
- H2：Chrome 缓存了同一 `?v=` 下的旧标准页。**已确认**（`encodedBodySize=86705` vs 服务器 94,902）。
- H3：Chrome 扩展/翻译破坏 DOM。**排除**（无 darkreader/translated 标记；缓存失效后页面正常渲染）。

## 结论

- 标准 LuCI 无线页通过 `iwinfo` 拿不到 `mtwifi` 的信道列表，只显示监管提示并隐藏信道/beacon；必须使用 `luci-app-mtwifi-cfg` 的 `mtwifi` 页。
- uci-defaults 必须执行；首次启动/配置恢复可能跳过，手动执行：
  ```sh
  sh /etc/uci-defaults/luci-app-mtwifi-cfg.default
  rm -rf /tmp/luci-modulecache /tmp/luci-indexcache*
  ```
- `?v=` 不带文件哈希，浏览器会缓存旧页；把构建 commit 追加到 `header.ut`/Argon `head.ut` 的 `luci.js?v=`，让 URL 随构建变化。
- 同一构建内手动替换页面时，仍需硬刷新或手动追加版本；硬刷新是兜底。

## 恢复

- `.148` / `.146` / `.144` / `.149` 的 `header.ut` / Argon `head.ut` 已追加 `-573c5cd`，`uhttpd` 已重启。
- Chrome 加载 94,908 B 的 `mtwifi` 页，`#view` 渲染 `cbi-wireless`，信道/beacon/加密字段可见。
- Safari 同样正常。

## 截图

![问题现象](assets/2026-12-07-mtwifi-wireless-page-before.png)

问题现象：工作频率只有监管提示，没有信道/beacon；接口配置的加密等字段空白。修复后为 `cbi-wireless` 表格 + 信道/beacon/加密字段。

## 交接

- `wrt-build/scripts/stamp-version.sh` 增加 `99-luci-version-commit` uci-defaults：从 `/etc/wrt_release` 的 `SOURCE_REV` 追加到 `header.ut` / Argon `head.ut` 的 `luci.js?v=`，首次启动生效。
- 刷机验收增加检查：`wireless.js` 应为 94.9KB（`mtwifi` 页），不是 86.7KB；`luci.js?v=` 应带构建 commit。
