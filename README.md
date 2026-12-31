![在册 Kept · macOS 照片与视频管理](Brand/README/cover.jpg)

<p align="center">
  <a href="#快速开始">快速开始</a> &nbsp;·&nbsp;
  <a href="Design/在册-使用手册.md">使用手册</a> &nbsp;·&nbsp;
  <a href="Design/在册-个人素材管理方案.md">存储与备份设计</a>
</p>

在册把 Mac 和多块硬盘上的照片、视频放在同一个图库里。硬盘离线时，仍能浏览本机保存的预览，查到原片在哪块盘上。

![在册的演示库。左侧是年份和项目，中间按拍摄日期排列照片，右侧列出所选照片的文件和备份记录。](Brand/README/details.jpg)

<p align="center">
  <a href="Brand/README/library.jpg">大图预览</a> &nbsp;·&nbsp;
  <a href="Brand/README/discover.jpg">发现</a> &nbsp;·&nbsp;
  <a href="Brand/README/selection.jpg">相似照片</a>
</p>

导入时按文件内容查重。同一张照片改名后再导入会自动跳过，压缩版和原图则会分别保留，方便对照选片。

照片按拍摄日期排列，也可以按项目整理。把几年的视频放进同一个项目，原片仍留在各自的硬盘上。

## 备份核对

在册逐个核对照片和配套文件。以演示库里的 `IMG_8464` 为例，NAS 上已有照片和说明文件，还缺一段实况视频。

![演示库中的 IMG_8464。Mac 上有 HEIC 照片、MOV 视频和 XMP 说明文件。NAS 上缺少 MOV 视频。](Brand/README/IMG_8464.png)

在「存储管理」里点「待备份」查看缺少的文件。用访达或网盘客户端补传后，点「重新校验」。在册不会自动上传。

## 快速开始

需要 macOS 14 或更高版本及 Xcode 命令行工具。在仓库根目录构建并打开应用。

```bash
bash build.sh
open 在册.app
```

首次打开可选「体验演示库」，搜索 `8464` 查看上图中的实况照片。演示库只模拟导入和删除。

切到「个人图库」后，点「导入」选择文件夹。在册会复制选中的文件，保留来源。也可以[接入 Apple 照片](Design/在册-使用手册.md#接入和同步-apple-照片)，原件仍由「照片」管理。

<details>
<summary>搜索、备份与恢复</summary>

搜索支持年份和场景组合，例如 `2026 湖泊`。开启[深入分析](Design/在册-使用手册.md#深入分析)后，还能搜索截图里的文字。识别在 Mac 上完成，深入分析的结果在切换图库或退出时清除。

一份备份可以按年份分放在两个网盘上，同一张实况照片的文件要放在一起。导入网盘清单可以查缺件，只有文件内容核对一致的副本才计入完整校验覆盖率。

[模拟导入](Design/在册-使用手册.md#先用演示库试一次) · [回收站与恢复](Design/在册-使用手册.md#从回收站释放空间) · [彻底删除后如何处理其他副本](Design/在册-使用手册.md#核对其他位置与重新导入)

</details>

<details>
<summary>运行测试</summary>

```bash
bash test.sh                  # 核心功能
bash Tests/UI/run-gallery.sh  # 图库框选与缩放
bash Tests/UI/run-gallery.sh --photo-storage  # 原件、备份合存与 Apple 照片迁移
bash Tests/UI/run-gallery.sh --navigation  # 智能整理与各备份位置的筛选
bash Tests/UI/run-gallery.sh --appearance  # 日间、夜间、跟随系统
bash Tests/UI/run-import-grid.sh --light   # 日间导入、去重与撤回
bash Tests/UI/run-gallery.sh --preview  # 大图翻页、缩放、收藏、删除与恢复
bash Tests/UI/run-smart.sh    # 验证本机分类、选片、标签搜索，生成独立体验版
node Tests/AnnualInventory.js # 离线清单工具
```

</details>

---

[示例图片来源](Samples.txt) · 界面截图来自在册演示库。
