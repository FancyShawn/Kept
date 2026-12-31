# 参与在册 Kept

可以直接提交问题和建议。请用演示库或临时样例复现，注明 macOS 和应用版本、步骤、预期与实际结果。请勿公开真实照片、路径、共享地址、账号或日志原件。安全问题请按[安全反馈说明](SECURITY.md)处理。

## 找到对应代码

从 [Sources/Main.swift](../Sources/Main.swift) 进入应用。核心逻辑、界面和核心测试按同一组功能目录组织。例如，修改自动备份时，可以一起查看 [Sources/Core/Backup](../Sources/Core/Backup)、[Sources/UI/Backup](../Sources/UI/Backup) 和 [Tests/Core/Backup](../Tests/Core/Backup)。

| 功能目录 | 职责 |
| --- | --- |
| Library | 图库、工作区、相册和使用分析 |
| Gallery | 浏览、搜索、预览和导出 |
| Import | 导入计划、写入和续传 |
| Storage | 设备、受管目录、存储规则和回收站 |
| HotStorage | 空间分配与原件迁移 |
| Backup | 备份队列、NAS 重连和清单核对 |
| Integrations | Apple 照片和阿里云盘 |
| Analysis | 本机识别、相似照片与智能清理 |

通用控件放在 [Sources/UI/Shared](../Sources/UI/Shared)。新增 Swift 文件直接放入对应功能目录，构建脚本按这一层目录收集源码。界面测试入口和独立运行脚本放在 [Tests/UI](../Tests/UI)。

## 提交修改

1. 先阅读 [LICENSE](../LICENSE)、[商业授权说明](../Legal/COMMERCIAL.md)和 [CLA 1.0](../Legal/CLA.md)。你保留自己的著作权，同时允许项目方将贡献用于收费闭源版本和商业再许可。除另有书面约定，贡献不产生分成。
2. 遵循 [AGENTS.md](../AGENTS.md)。代码修改运行 `bash test.sh`，界面改动按对应项目补测。测试仅使用隔离数据。说明验证结果和未覆盖的场景。
3. 逐项说明新增代码、依赖和媒体的来源、许可及再分发限制，按需更新[第三方声明](../Legal/THIRD_PARTY_NOTICES.md)。不要提交无权分享的材料。
4. 最后一次变更后，请每位贡献者用本人账号在 PR 单独评论以下原文。新增贡献后重新确认。无法公开确认或代表组织的，请先与维护者约定私下签署方式。

> 我已阅读并同意《在册 Kept 贡献者许可协议》1.0 版，有权按该协议提交我在本 PR 中的贡献。

## 合并前由维护者核对

逐人核对贡献范围、确认时间、第三方条款及商业再许可权限。私下保存 PR 和确认链接、账号、确认时的提交哈希、协议版本及对应文本快照、必要的授权凭证。未确认的贡献暂缓合并。此步骤由维护者人工执行。
