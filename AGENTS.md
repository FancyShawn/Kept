## Git 提交与推送

- 本项目约定的 `git-helper` 指 `git push-helper`（`git-push-helper`）。
- 用 `git commit` 创建本地提交。推送前核对当前分支和上游，所有推送必须使用 `git push-helper`，禁止直接运行 `git push`。
- 如果 helper 不可用或推送失败，先排查并修复，再用 helper 重试。推送后核对远端分支与本地 HEAD 的提交哈希。
