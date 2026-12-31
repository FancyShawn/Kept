![在册 Kept · macOS 照片与视频管理](Brand/README/cover.jpg)

<p align="center">
  <a href="#快速开始">快速开始</a> &nbsp;·&nbsp;
  <a href="Design/在册-使用手册.md">使用手册</a> &nbsp;·&nbsp;
  <a href="Design/在册-个人素材管理方案.md">存储与备份设计</a>
</p>

在册把 Mac 和多块硬盘上的照片、视频放在同一个图库里。硬盘离线时，仍能浏览本机保存的预览，查到原片在哪块盘上。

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

在「存储管理」里点「待补齐」查看缺少的文件。用访达或网盘客户端补传后，点「重新校验」。在册不会自动上传。

## 快速开始

当前版本 **0.10.0 (40)**。首次打开可选择「开始使用」「体验演示库」或「从备份恢复…」。在「帮助」菜单可重看使用引导、离线搜索手册和查看[更新日志](CHANGELOG.md)。

需要 macOS 14 或更高版本及 Xcode 命令行工具。在仓库根目录构建并打开应用。

```bash
bash build.sh
open 在册.app
```

本地构建可离线运行，不连接更新服务器。正式渠道的签名、更新源和公证步骤见[版本发布说明](Design/版本发布.md)。

首次打开选「体验演示库」，搜索 `8464` 查看上图中的实况照片。示例图库已配好模拟硬盘和备份位置，无需接入自己的设备。

在「全部素材」点照片左下角的数字展开相似照片。试着搜索 `没有备份的截图`，或点搜索框右侧的图片图标，选「用压缩图找原图」。[查看搜索与折叠用法](Design/在册-使用手册.md#在图库里找照片)

在「[智能清理](Design/在册-使用手册.md#智能清理)」里可对照连拍和压缩副本，试用推荐勾选、指定保留、忽略和恢复。移入回收站会保留原件，彻底删除前会再核对文件。

切到「个人库」后，点「导入」选择文件夹。在册会复制选中的文件，保留来源。也可以[接入 Apple 照片](Design/在册-使用手册.md#接入和同步-apple-照片)，原件仍由「照片」管理。

<details>
<summary>搜索、备份与恢复</summary>

搜索支持年份和场景组合，例如 `2026 湖泊`。开启[深入分析](Design/在册-使用手册.md#深入分析)后，还能搜索截图里的文字。识别在 Mac 上完成，深入分析的结果在切换图库或退出时清除。

一份备份可以按年份分放在两个网盘上，同一张实况照片的文件要放在一起。导入网盘清单可以查缺件，只有文件内容核对一致的副本才计入完整校验覆盖率。

[模拟导入](Design/在册-使用手册.md#先用演示库试一次) · [回收站与恢复](Design/在册-使用手册.md#从回收站释放空间) · [彻底删除后如何处理其他副本](Design/在册-使用手册.md#核对其他位置与重新导入)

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

[示例图片来源](Samples.txt) · 界面截图来自在册演示库。
