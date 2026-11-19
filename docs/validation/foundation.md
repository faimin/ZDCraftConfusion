# 基础阶段验证记录

环境：2026-11-19，macOS ARM64，Apple Swift 6.4.2，Xcode 工具链；最低目标 macOS 15。

- `rtk proxy swift test`：最终 24 项 Swift Testing 测试通过（红绿记录保留在 `.superpowers/sdd/2026-11-19-confution-foundation/`）。
- 扫描：依赖排除、外链跳过、中文/空格路径、大小/数量上限、取消。
- 变更：精确字节恢复、应用和恢复冲突检测、非法/重复路径、只读预览。
- 恢复：首文件后中断、恢复中断、损坏 journal、幂等恢复。
- 状态：旧扫描不覆盖新结果、取消后忽略旧结果、未实现工具标记。

- `rtk proxy bash scripts/build-app.sh`：release 构建、Info.plist 校验及 codesign verify 通过。
- `rtk proxy open dist/Confution.app`：实际启动原生窗口，Craft UI 证据 `ev_a82364c684c8f01a46180e7508a66b762fbce1f4f20ae3ec5f91ffa652c272d3`。
- 用 ⌘O 系统目录选择器选取本项目专用 Tests 目录，界面显示 6 个源码文件、跳过 0 项。截图 `foundation-window.png`，证据 `ev_ac48448a23c8c6e7210b715d4a14dcc1ce2785bb049e06d1138309059564ef15`。

独立审阅完成：发现并修复坏事务阻断正常恢复、备份权限、并发扫描历史终态串用三个重要问题；最终全套 24 测试通过并重新打包。私有事务目录 0700，备份与 journal 0600；坏记录单独显示诊断并保留原内容。

待验收：窗口缩放与完整键盘导航；取消和错误路径由自动测试验证，不冒充 UI 人工通过。运行中的早期 GUI 不自动替换，需重启使用重新打包后的修复版本。

待补测试：JobStore.save 对损坏/未来版本记录的拒绝覆盖；外链目录；磁盘不足、权限失败等细粒度故障注入。现有 save 有拒绝覆盖实现，但专门测试不足。

未验证：其他 macOS 版本、Intel、分发公证、恶意进程竞态路径替换；尚无真实模型/API/业务变换验证。
