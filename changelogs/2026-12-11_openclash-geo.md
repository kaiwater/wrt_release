# 2026-12-11 OpenClash geo 数据发布规范落地

## 规范

固件只发布两个 geo 文件：

```text
/etc/openclash/geoip.metadb   408,339 B
  4d0b6ee09fd6ba41972dbd3cfb666ef0d5db511047a98d085b707cab7dee077d
/etc/openclash/geosite.dat  4,373,454 B
  95ff63fe192d2254a53bf7791af55cce7bece1008c4a3b236bbea4c4fed11275
```

不得打包 `Country.mmdb`、`country*.mmdb`、`GeoIP.dat`、`geosite-lite.dat`、
`geoip.dat`。`GeoSite.dat` 不打包实体，只保留指向 `geosite.dat` 的相对
符号链接（运行时仍按大写路径加载）。`geoip_auto_update` /
`geosite_auto_update` 必须为 0。

## 构建侧改动

`wrt_core/modules/openclash.sh`（BE12 三个 profile 共用）：

- 从 MetaCubeX/meta-rules-dat 的 `latest` 下载
  `geoip-lite.metadb` 与 `geosite.dat`，缓存到 `dl/`，按上表 sha256 校验；
  下载或校验失败直接终止构建，避免发布缺 geo 的镜像
- 清理包根目录里的 `Country.mmdb` / `GeoIP.dat` / `GeoSite.dat` /
  `geosite-lite.dat` / `geoip.dat`
- 放入 `geoip.metadb` 和 `geosite.dat`；另外建相对 symlink
  `GeoSite.dat -> geosite.dat`，因为 OpenClash 运行时仍按大写文件名加载
- 注入 `etc/uci-defaults/99-openclash-geo`，首次启动关闭
  `geo_auto_update` / `geoip_auto_update` / `geosite_auto_update` /
  `geoasn_auto_update`

RAX/WR30U 的 OpenClash 构建在
`immortalwrt-mt798x-build:scripts/prepare-openclash.sh`，逻辑相同。

## 状态

- 本次只准备仓库，**未编译、未刷机**
- 2026-12-11：P3（OpenClash 禁用）与两台 AX6600 已替换为 lite/full，
  清理 `Country.mmdb` / `GeoSite.dat` 实体，`auto_update=0`；
  运行时 4.4/4.5 待启用后补测
- live AP `.144/.146/.148` 仍是临时 full `geoip.metadb`；`.152` 已是 lite；
  `.156` OpenClash 处于禁用
- 下次有关键更新重编并刷入后，按规范第 4 节验收，再替换 live 文件
