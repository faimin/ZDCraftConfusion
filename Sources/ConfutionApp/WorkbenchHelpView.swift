import SwiftUI

struct WorkbenchHelpView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Confution 使用与安全边界").font(.title)
                Text("1. 选择项目 → 显式扫描").font(.headline)
                Text("扫描不写源码。可配置扩展名/排除目录并保存设置与项目书签；重新打开仍需点击扫描。依赖、构建目录默认排除，不跟随符号链接。⌘O 选择项目。")
                Text("2. 生成与验证").font(.headline)
                Text("云端生成前必须审阅端点、模型和文件范围；可能收费。GGUF 使用用户已有可信运行时，不自动下载或切云端；不使用 MLX。生成只产生候选。语法、单文件类型和范围类型检查是不同证据，均不证明整个工程行为。")
                Text("3. 专项工具").font(.headline)
                Text("Swift/OC 符号工具、注入和 Pod 重命名均有界且保守拒绝不支持的依赖、动态接口或配置。具体支持范围以各页面说明为准；不能将页面入口当作完整功能对齐。PNG 隐写是自有加密容器，不兼容原程序格式，不承诺不可检测。")
                Text("4. 审阅 → 明确确认 → 备份应用").font(.headline)
                Text("核对每个文件的原文、候选和哈希。批量提交可恢复但不是全目录原子操作；失败可能部分完成。不可把测试按钮视为对工程构建脚本或网络上传的授权。")
                Text("5. 恢复").font(.headline)
                Text("在任务与恢复中刷新事务、查看范围并确认。文件或目录身份冲突会阻断恢复，不强制覆盖。旧版缺少目录身份的日志保留备份但不自动恢复。手动移动/编辑备份前先保留副本。")
                Text("6. 隐私与发布状态").font(.headline)
                Text("Keychain 保存服务凭据；检查点仅在显式选择后以本地明文保存生成代码。映射/日志导出前请审阅。此 .app 为本地 ad-hoc 签名，未经公证；真实服务、模型和 GUI 验收不能用模拟测试代替。")
            }.padding(24).textSelection(.enabled)
        }.frame(minWidth: 560, minHeight: 460)
    }
}
