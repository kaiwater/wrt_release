# 2026-12-06 重建与发布（AP8220 1G / 2G、AX6600）

## 背景

上游 LibWrt 25.12-nss 从 `7c3dc56aa4` 前进到 `4923bfe4d1`，主要合入
dnsmasq 的一批安全补丁，以及 PPP、ipq40xx、airoha 等修复。本轮同时调整三个
profile：

- AP8220 1G：改用 512 内核内存档（`nss_ipq_512`）。
- AP8220 2G：按 2 GiB RAM / 512 MiB NAND 使用 1G 内存档（`nss_mem_1g`），
  并增加 OpenClash；pstore/ramoops 确认无法跨复位保留，已从 profile 移除。
- AX6600：在 PassWall 基础上增加 OpenClash（`openclash_extra`），两者共存但
  只应同时运行一个。

## 上游变更（13 个提交）

- 仓库：`LiBwrt/LibWrt` 分支 `25.12-nss`，`4923bfe4d1a6`
- dnsmasq 2.93：补齐 15 个上游安全补丁（见下节）
- ppp：修正默认配置与 PPTP 的 MPPE 选项
- ipq40xx：修正 Netgear Orbi 的 sysupgrade 镜像
- airoha：watchdog 零频与 MDIO regmap 错误处理（CVE-2026-68356、
  CVE-2025-68187，仅 airoha 目标，本轮 ipq807x/ipq60xx 不受影响）
- build：写 files-sha256sum 前先创建 CONTROL
- 合并 immortalwrt/openwrt-25.12 与官方源

## dnsmasq 安全修复

CVE 编号与影响（“可能适用”按上游补丁说明）：

| 编号 | 补丁 | 影响 |
| --- | --- | --- |
| CVE-2026-93006 | 010 TFTP 缓存逻辑错误 | TFTP 缓存命中错误内容，可能造成越界/错误响应 |
| CVE-2026-93007 | 009 大量并发 TCP 连接 | 连接资源耗尽，DNS 服务拒绝服务 |
| CVE-2026-93008 | 008 find_soa 子域判断 | SOA/子域判断错误，影响解析与 DNSSEC 行为 |
| CVE-2026-93009 | 011 DHCPv6 FQDN 越界检查 | 差一错误导致越界读写，可能崩溃 |
| CVE-2026-93011 | 012 DNS 名称缓冲区溢出 | DNSSEC 路径缓冲区溢出，可能崩溃或内存破坏 |
| CNVD-C-2026-590208 | 007 zone_status 堆越界读 | 堆越界读取，可能崩溃或泄露内存内容 |

同批还包含未分配 CVE 的修复：

- 001 `blockdata_expand()` 双重释放：内存破坏/崩溃
- 002/003 DNS 转发信息泄露：可能把响应暴露给错误客户端
- 004 DHCP 主机名任意字符进入 hotplug 环境：依赖脚本时可被利用
- 005/006 `store_name()` 二次方查找导致 SIGHUP 重载严重变慢：配置重载型 DoS
- 013 `blockdata_read()` 堆越界写：堆破坏，存在进一步利用风险
- 014 TFTP 文件名目录逃逸：可读取预期目录之外的文件
- 015 零长度 block 返回空块：修复 013 引入的缓存回归

## 产品变更

### AP8220 1G（P1/P2）

- 新增 `nss_ipq_512`：`IPQ_MEM_PROFILE_512`，适配 1 GiB 机型
- 继续使用 PassWall + xray/sing-box，不含 OpenClash

### AP8220 2G（P3，2 GiB RAM / 512 MiB NAND）

- 新增 2G profile：`IPQ_MEM_PROFILE_1024`、`ATH11K_MEM_PROFILE_1G`、
  `NSS_MEM_PROFILE_HIGH`
- 增加 OpenClash（`openclash_extra`，保留 PassWall 包）
- 移除 pstore/ramoops：每次复位都会重新跑 SBL1/DDR 训练并清掉
  `0x51100000`，该方案无法开箱保留崩溃现场

### AX6600（JDCloud RE-CS-02）

- 新增 `openclash_extra`：PassWall 与 OpenClash 同镜像提供
- 其余保持 ksmbd、haproxy、docker 依赖、USB 存储等

## 验证

- AP8220 1G（P1）：启动、PassWall、DNS、无线接口正常
- AP8220 2G（P3）：2 GiB 内存档生效、pstore/ramoops 未加载、DNS/无线正常
- AX6600（两台）：启动、PassWall、DNS、3 个 radio 正常
- 全部设备配置保留，升级前后配置文件无意外丢失

## 产物

| profile | build id | 镜像 |
| --- | --- | --- |
| aliyun_ap8220_libwrt | `26.12.06_19.43.53_aliyun_ap8220_libwrt` | 58 MiB sysupgrade |
| aliyun_ap8220_2g_libwrt | `26.12.06_20.49.26_aliyun_ap8220_2g_libwrt` | 79 MiB sysupgrade |
| jdcloud_ipq60xx_libwrt | `26.12.06_21.02.03_jdcloud_ipq60xx_libwrt` | 97 MiB sysupgrade |

## 后续

- AP8220-P2 使用 1G 镜像，按计划在凌晨单独升级
- 上游发布 dnsmasq 2.94 后可移除这批 001–015 补丁
- pstore 崩溃捕获如需保留，只能走 QSDK/bootloader 方案，本轮不做
