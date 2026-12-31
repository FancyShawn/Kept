![在册 Kept · macOS 照片与视频管理](Brand/README/cover.jpg)

<p align="center">
  <a href="#快速开始">快速开始</a> &nbsp;·&nbsp;
  <a href="Design/在册-使用手册.md">使用手册</a> &nbsp;·&nbsp;
  <a href="Legal/PRIVACY.md">隐私政策</a> &nbsp;·&nbsp;
  <a href="#商业授权">商业授权</a> &nbsp;·&nbsp;
  <a href="https://github.com/FancyShawn/Kept/releases">版本下载</a>
</p>

# 在册 Kept

在册把 Mac 和多块硬盘上的照片、视频放在同一个图库里。硬盘离线时，仍能浏览本机保存的预览，查到原片在哪块盘上。

无需注册账号。选择「原地建库」即可保留现有文件夹结构。符合[非商业许可](LICENSE)的用途免费，商业合作可[单独洽谈](Legal/COMMERCIAL.md)。

![在册的演示库。左侧是年份和相册，中间按拍摄日期排列照片，右侧列出所选照片的文件和备份记录。](Brand/README/details.jpg)

<p align="center">
  <a href="Brand/README/library.jpg">大图预览</a> &nbsp;·&nbsp;
  <a href="Brand/README/discover.jpg">发现</a> &nbsp;·&nbsp;
  <a href="Brand/README/selection.jpg">相似照片</a>
</p>

导入时按文件内容查重。同一张照片改名后再导入会自动跳过，压缩版和原图则会分别保留，方便对照选片。

照片按拍摄日期排列，受管原件默认按年月存放，导入时选择带文件夹图标的相册会将新原片存入同名文件夹。同一张照片可以加入多本相册，原件仍留在原来的盘上。可以[导出整本相册或多选的原片](Design/在册-使用手册.md#批量导出原片)，实况视频和配套文件会一起复制。

## 日常存储与备份

「日常存储」管理平时使用的原件，「备份」核对额外保存的文件。每张照片有几份完整文件，可以在素材详情的「存储位置」里查看。

在册逐个核对照片和配套文件。以演示库里的 `IMG_8464` 为例，NAS 上已有照片和说明文件，还缺一段实况视频。

![演示库中的 IMG_8464。Mac 上有 HEIC 照片、MOV 视频和 XMP 说明文件。NAS 上缺少 MOV 视频。](Brand/README/IMG_8464.png)

在「存储管理」里点「待补齐」查看缺少的文件。移动硬盘和 SMB 共享可在「设置 → 备份与自动化」开启自动备份。按位置启用 NAS 自动重连后，在册运行且图库打开时会尝试重新挂载并补齐缺件。云盘仍需用客户端手动补传，再回到在册重新校验。[了解存储与备份设计](Design/在册-个人素材管理方案.md)

## 快速开始

当前版本 **0.10.0 (40)**。首次打开可选择「开始使用」「体验演示库」或「从备份恢复…」。在「帮助」菜单可重看使用引导、离线搜索手册和查看[更新日志](CHANGELOG.md)。

需要 macOS 14 或更高版本。使用 [GitHub Releases](https://github.com/FancyShawn/Kept/releases) 中的安装包前，请核对适用芯片、签名和公证状态及 SHA-256 校验值。也可以安装 Xcode 命令行工具，在仓库根目录构建并打开应用。

```bash
bash build.sh
open 在册.app
```

本地构建可离线运行，不连接更新服务器。正式渠道的签名、更新源和公证步骤见[版本发布说明](Design/版本发布.md)。

首次打开选「体验演示库」，搜索 `8464` 查看上图中的实况照片。示例图库已配好模拟硬盘和备份位置，无需接入自己的设备。演示照片来自 [Pexels](https://www.pexels.com/zh-cn/)，照片和无声幻灯片均可离线浏览。详见[素材来源及使用说明](Legal/THIRD_PARTY_NOTICES.md#演示媒体)。

在「全部素材」点照片左下角的数字展开相似照片。试着搜索 `没有备份的截图`，或点搜索框右侧的图片图标，选「用压缩图找原图」。[查看搜索与折叠用法](Design/在册-使用手册.md#在图库里找照片)

在「[智能清理](Design/在册-使用手册.md#智能清理)」里可对照连拍和压缩副本，试用推荐勾选、指定保留、忽略和恢复。移入回收站会保留原件，彻底删除前会再核对文件。

切到「个人库」后，点「导入」选择文件夹。在册会复制选中的文件，保留来源。也可以[接入 Apple 照片](Design/在册-使用手册.md#接入和同步-apple-照片)，原件仍由「照片」管理。

<details>
<summary>搜索、备份与恢复</summary>

搜索支持年份和场景组合，例如 `2026 湖泊`。开启[深入分析](Design/在册-使用手册.md#深入分析)后，还能搜索截图里的文字。识别在 Mac 上完成，深入分析的结果在切换图库或退出时清除。

一份备份可以按年份分放在两个网盘上，同一张实况照片的文件要放在一起。导入网盘清单可以查缺件，只有文件内容核对一致的副本才计入完整校验覆盖率。

[模拟导入](Design/在册-使用手册.md#先用演示库试一次) · [回收站与恢复](Design/在册-使用手册.md#从回收站释放空间) · [彻底删除后如何处理其他副本](Design/在册-使用手册.md#核对其他位置与重新导入)

</details>

## 隐私与数据控制

照片识别、相似度比较和以图搜图在 Mac 上完成。断开硬盘后，本机仍保留预览和整理记录。共享图库目录前，请检查其中的隐藏元数据文件。

- **使用分析默认开启**，按库在本机汇总每天的操作次数和结果，不上传，不记录搜索词、文件名或路径。在「设置 → 使用分析」可停止记录、导出 CSV 或清空历史。关闭开关会保留已有统计。
- **网络和凭据**　使用 SMB、阿里云盘在线盘点或已配置的在线更新时会访问相应服务。NAS 自动重连默认关闭。单独填写的重连密码保存在本机钥匙串。
- **移除数据**　管理目录可能包含唯一原件。清理前请先确认原件位置并验证备份。详见[隐私政策](Legal/PRIVACY.md)和[安全反馈](.github/SECURITY.md)。

## 商业授权

在册按 [PolyForm Noncommercial 1.0.0](LICENSE) 提供源码。个人整理家庭照片、非商业学习等符合许可的用途可免费使用。分发许可范围内的副本时，请一并传递许可全文或网址以及 [NOTICE](NOTICE) 中的必要声明。

将代码集成进商业产品、预装在出售的设备上、收费发行修改版或运营付费托管服务，通常需要事先获得书面商业授权。可以洽谈一次性许可、年费、按设备计费或收入分成。具体范围、费用和支持以双方签署的协议为准。

请先阅读[商业授权说明](Legal/COMMERCIAL.md)，通过 [GitHub Issue](https://github.com/FancyShawn/Kept/issues/new) 简述用途、平台和大致规模。客户资料、报价和合同请留到私下沟通。另见[品牌使用](Legal/TRADEMARK.md)和[第三方与演示素材](Legal/THIRD_PARTY_NOTICES.md)。

Kept is source-available under [PolyForm Noncommercial 1.0.0](LICENSE). For commercial uses outside that license, obtain a [separate written license](Legal/COMMERCIAL.md).

## 参与开发

提交修改前请阅读[贡献指南](.github/CONTRIBUTING.md)和[贡献者协议](Legal/CLA.md)。贡献者保留著作权，并授权项目方对贡献进行商业再许可。

<details>
<summary>仓库目录</summary>

| 目录 | 内容 |
| --- | --- |
| [Sources](Sources) | 应用入口 `Main.swift`、[核心逻辑](Sources/Core)和[界面](Sources/UI)，按功能分组 |
| [Tests](Tests) | [核心测试](Tests/Core)、[界面回归](Tests/UI)、离线清单和更新验证 |
| [Resources](Resources) | 应用配置、离线年度清单、演示库及素材来源 |
| [Scripts](Scripts) | 构建、图标生成、版本管理和发布脚本 |
| [Design](Design) | 使用手册、设计规范、交互原型和发布指南 |
| [Brand](Brand) | 品牌标识和产品截图 |
| [Legal](Legal) | 隐私政策、商业授权、贡献者协议和第三方声明 |

</details>

<details>
<summary>运行测试</summary>

界面改动前核对[功能对照表](Design/在册-改版功能对照.md)和[设计规范](Design/在册-界面设计规范.md)。

```bash
bash test.sh                  # 核心功能
bash Tests/UI/run-gallery.sh --suite --snapshots  # 全套图库与存储交互、主题和滚动条
bash Tests/UI/run-gallery.sh  # 图库框选与缩放
bash Tests/UI/run-gallery.sh --photo-storage  # 日常存储、备份合存与 Apple 照片迁移
bash Tests/UI/run-gallery.sh --navigation  # 发现、待核对与各备份位置的筛选
bash Tests/UI/run-gallery.sh --appearance  # 日间、夜间、跟随系统
bash Tests/UI/run-import-grid.sh --light   # 日间导入、去重与撤回
bash Tests/UI/run-gallery.sh --projects --snapshots  # 多相册归属、整本相册及多选导出
bash Tests/UI/run-gallery.sh --workbench  # 键盘、详情、切库和浏览历史
bash Tests/UI/run-gallery.sh --preview  # 大图翻页、缩放、收藏、删除与恢复
bash Tests/UI/run-smart.sh    # 验证本机分类、选片、标签搜索，生成独立体验版
node Tests/AnnualInventory.js # 离线清单工具
```

</details>

---

[示例图片来源](Resources/Samples.txt) · 界面截图来自在册演示库。
