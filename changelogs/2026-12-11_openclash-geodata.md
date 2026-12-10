# 2026-12-11 OpenClash geo 数据发布规范接入

## 背景

按 `OpenClash-geodata-发布规范-20261211.md`，固件只发布两个 geo 文件：

| 路径 | 来源 | 字节数 | sha256 |
| --- | --- | --- | --- |
| `/etc/openclash/geoip.metadb` | meta-rules-dat → `geoip-lite.metadb` | 408339 | `4d0b6ee0…077d` |
| `/etc/openclash/geosite.dat` | meta-rules-dat → `geosite.dat`（全量） | 4373454 | `95ff63fe…1275` |

禁止再打包 `Country.mmdb` / `country*.mmdb` / `geoip.dat` / `geosite-lite.dat`，
并关闭 `geoip_auto_update` / `geosite_auto_update`。原因是 lite 版
`Country.mmdb` 只有中国 IP 段，会覆盖 `geoip.metadb`，使 `GEOIP,<服务>`
规则整类失效。

## 仓库改动

- 新增 `wrt_core/geo-data/openclash/geoip.metadb`、`geosite.dat`
  - 已按规范校验大小与 sha256
- 新增 `wrt_core/geo-data/openclash/98-openclash-geo`
  - 首启 uci-defaults：关闭 geoip/geosite 自动更新
- `wrt_core/modules/openclash.sh`
  - 新增 `install_openclash_geo_data()`
  - 只保留上述两个 geo 文件，删除 `Country.mmdb`、`country*.mmdb`、
    `geoip.dat`、`geosite-lite.dat`、`GeoSite.dat`
  - 安装 uci-defaults 脚本
- `wrt_core/update.sh`
  - 在 `update_openclash_core` 之后调用 `install_openclash_geo_data`

未编译；留给下一次有上游关键更新时一起构建。

## 设备侧处理

已处理三台带 OpenClash 的 AP（P3、AX6600 ×2）：

- 替换为 lite `geoip.metadb`（408339）与 full `geosite.dat`（4373454）
- 清理 `Country.mmdb` / `GeoSite.dat` 等旧文件
- `geoip_auto_update=0`、`geosite_auto_update=0`
- 配置文件内无 `geodata-mode: true`

三台 OpenClash 当前均为 disabled，未启用；规范 4.4/4.5 的运行时加载与
分类命中测试需在启用后补做。
