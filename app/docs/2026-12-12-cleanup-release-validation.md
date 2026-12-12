# 本次验证与剩余限制

- 新清理回归先失败，再实现；完整 Swift Testing 218 项通过（6.532秒）。覆盖真实生成→构建拒绝→重试→应用→切换，跨会话多份历史、外部/手动修改/符号链接保护，以及应用失败保留历史。
- Cargo 包装构建成功；它只调用和承载 Swift 原生应用，并非 Rust 重写。
- ARM64 和 x86_64 的 release Swift 应用分别构建成功，打包、资源复制和严格签名检查通过。Mach-O 的 LC_BUILD_VERSION 均为最低 macOS 15.0。当前机器没有验证 Intel 实际运行。
- `bash -n` 检查打包脚本，Ruby YAML 解析工作流成功，README 的8个本地链接全部存在；忽略规则排除了构建、截图、日志、调查、模型与恢复文件，保留 tokenizer 资源和许可。
- 独立只读审查没有发现关键问题；发现的普通 `.bak` 忽略遗漏已修复。
- rebuild_check：构建成功、真实窗口截图1024×820通过；已打开新图与基础配置/设置/代码切换参考对照，布局风格保持。规则表226项可读、8项估计；检查器明确不能在后续构建轮次解决完整机制运行测量，本次不重试此项。

## 未完成项

ARM64 release 初次被 dsymutil 权限阻止，发行配置改为不生成独立调试符号后完成。DMG 的 hdiutil 操作仍因沙盒无法访问映像设备失败；提权执行请求返回 `approval request failed`。未生成或声称验证真实 DMG，待在允许的 macOS/CI 环境运行现有脚本。

Git origin 写入失败：`.git/config` 为只读，`Operation not permitted`；关联与暂存的提权请求同样未获执行。没有提交、推送或创建远端 Release。期望远端为 `https://github.com/faimin/ZDCraftConfusion.git`，期望提交身份为 `faimin <fuxianchao@gmail.com>`，环境允许后才可完成；不得把文档中的目标地址当作 Git 已关联。

远端查询网络不可用且提权请求未获执行，第一次 Actions、Assets 上传、安装和真机验收仍未验证。已有真实模型服务、原版完整机制等未知边界保留，不把隔离回归测试当成原版运行证明。
